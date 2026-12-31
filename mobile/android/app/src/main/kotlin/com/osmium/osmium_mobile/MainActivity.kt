package com.osmium.osmium_mobile

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.hardware.input.InputManager
import android.media.ExifInterface
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.util.Base64
import android.util.DisplayMetrics
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterSurfaceView
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors
import kotlin.math.min
import kotlin.math.roundToInt

class SessionDebugLogProvider : FileProvider()

class MainActivity : FlutterActivity() {
    private val sessionClipboard = SessionClipboard(this)
    private var crashDiagnostics: NativeCrashDiagnostics? = null
    private val messageNotifications = MessageNotifications(this)
    private val deviceKey = DeviceKey(this)
    private val googleLogin = GoogleLogin(this)

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        messageNotifications.onPermissionResult(requestCode)
    }
    private var surfaceBridge: VideoSurfaceBridge? = null
    private var floatingWindow: FloatingSessionWindow? = null
    private var overlayPermission: MethodChannel.Result? = null
    private val inputBridge = InputCaptureBridge()
    private val sessionRefreshRate by lazy { SessionRefreshRate(window, inputBridge::emitDisplayRate) }
    private var keyboardCaptureResumed = false
    private val backgroundExecutor = Executors.newSingleThreadExecutor()
    private var pointerCaptureActive = false
    private var pointerCaptureDesired = false
    private var captureTargetView: View? = null
    private var initialDeepLink: String? = null
    private var deepLinkSink: EventChannel.EventSink? = null
    private var vpnStatus: VpnStatusStream? = null
    private var lanNetworks: LanNetworks? = null
    private var lowLatencyWifiLock: WifiManager.WifiLock? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        getSystemService(InputManager::class.java)?.registerInputDeviceListener(inputBridge, null)
        extractDeepLink(intent)?.let { initialDeepLink = it }
        WindowCompat.setDecorFitsSystemWindows(window, false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes.layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
    }

    override fun onResume() {
        super.onResume()
        keyboardCaptureResumed = true
        floatingWindow?.takeIf { it.active }?.close()
        overlayPermission?.let {
            overlayPermission = null
            it.success(Settings.canDrawOverlays(this))
        }
        inputBridge.setPhysicalKeyboardFocused(hasWindowFocus())
        sessionClipboard.clearWhenForeground()
        sessionRefreshRate.setForeground(true)
    }

    override fun onPause() {
        sessionRefreshRate.setForeground(false)
        keyboardCaptureResumed = false
        inputBridge.setPhysicalKeyboardFocused(false)
        super.onPause()
    }

    fun canAccessSessionClipboard(): Boolean = keyboardCaptureResumed && hasWindowFocus()

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        floatingWindow?.position()
        sessionRefreshRate.refresh()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val link = extractDeepLink(intent) ?: return
        val sink = deepLinkSink
        if (sink != null) {
            runOnUiThread { sink.success(link) }
        } else {
            initialDeepLink = link
        }
    }

    private fun extractDeepLink(intent: Intent?): String? {
        if (intent == null || intent.action != Intent.ACTION_VIEW) return null
        val uri = intent.data ?: return null
        if (!uri.scheme.equals("osmium", ignoreCase = true)) return null
        return uri.toString()
    }

    private fun resolveDeviceBrandModel(): String {
        fun cleanField(raw: String?): String {
            val trimmed = raw?.trim().orEmpty()
            return if (trimmed.isEmpty() || trimmed.equals("unknown", ignoreCase = true)) "" else trimmed
        }

        val rawBrand = cleanField(Build.BRAND).ifEmpty { cleanField(Build.MANUFACTURER) }
        val rawModel = cleanField(Build.MODEL)

        val formattedBrand = when (rawBrand.lowercase()) {
            "" -> ""
            "xiaomi" -> "Xiaomi"
            "redmi" -> "Redmi"
            "poco" -> "POCO"
            "huawei" -> "HUAWEI"
            "honor" -> "HONOR"
            "oppo" -> "OPPO"
            "oneplus" -> "OnePlus"
            "realme" -> "realme"
            "vivo" -> "vivo"
            "iqoo" -> "iQOO"
            "samsung" -> "Samsung"
            "google" -> "Google"
            "meizu" -> "Meizu"
            "nubia" -> "nubia"
            "zte" -> "ZTE"
            "asus" -> "ASUS"
            "sony" -> "Sony"
            "motorola" -> "Motorola"
            "lenovo" -> "Lenovo"
            "nothing" -> "Nothing"
            "blackshark" -> "BlackShark"
            else -> if (rawBrand == rawBrand.lowercase()) {
                rawBrand.replaceFirstChar { it.uppercaseChar() }
            } else {
                rawBrand
            }
        }

        val modelHasBrandPrefix = rawBrand.isNotEmpty() &&
            rawModel.startsWith(rawBrand, ignoreCase = true) &&
            (rawModel.length == rawBrand.length ||
                rawModel[rawBrand.length].isWhitespace() ||
                rawModel[rawBrand.length] == '-' ||
                rawModel[rawBrand.length] == '_')

        val combined = when {
            formattedBrand.isEmpty() && rawModel.isEmpty() -> "Android Phone"
            formattedBrand.isEmpty() -> rawModel
            rawModel.isEmpty() -> formattedBrand
            modelHasBrandPrefix -> {
                val suffix = rawModel.substring(rawBrand.length).trimStart(' ', '-', '_')
                if (suffix.isEmpty()) formattedBrand else "$formattedBrand $suffix"
            }
            else -> "$formattedBrand $rawModel"
        }
        return combined.replace(Regex("\\s+"), " ").trim().take(48)
    }

    private fun resolveDisplayMetrics(): Map<String, Any> {
        val dm = resources.displayMetrics
        val widthPx: Int
        val heightPx: Int
        val refreshRate: Double
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val bounds = windowManager.currentWindowMetrics.bounds
            widthPx = bounds.width()
            heightPx = bounds.height()
            refreshRate = (display?.refreshRate ?: 60f).toDouble()
        } else {
            @Suppress("DEPRECATION")
            val realDm = DisplayMetrics()
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay.getRealMetrics(realDm)
            widthPx = realDm.widthPixels
            heightPx = realDm.heightPixels
            @Suppress("DEPRECATION")
            refreshRate = windowManager.defaultDisplay.refreshRate.toDouble()
        }
        val xdpi = dm.xdpi
        val ydpi = dm.ydpi
        val physicalWidthMm = if (xdpi in 40f..1200f && widthPx > 0) {
            ((widthPx / xdpi) * 25.4f).roundToInt().coerceIn(40, 1500)
        } else {
            0
        }
        val physicalHeightMm = if (ydpi in 40f..1200f && heightPx > 0) {
            ((heightPx / ydpi) * 25.4f).roundToInt().coerceIn(40, 1000)
        } else {
            0
        }
        return mapOf(
            "widthPx" to widthPx,
            "heightPx" to heightPx,
            "xdpi" to xdpi.toDouble(),
            "ydpi" to ydpi.toDouble(),
            "density" to dm.density.toDouble(),
            "refreshRate" to refreshRate,
            "physicalWidthMm" to physicalWidthMm,
            "physicalHeightMm" to physicalHeightMm,
            "isPortrait" to (heightPx > widthPx)
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        crashDiagnostics = NativeCrashDiagnostics(applicationContext, flutterEngine.dartExecutor.binaryMessenger)

        vpnStatus = VpnStatusStream(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        surfaceBridge = VideoSurfaceBridge(
            flutterEngine.renderer,
            onFrameRateChanged = sessionRefreshRate::setFrameRate
        ) { handleId ->
            runOnUiThread {
                inputBridge.emitSurfaceChanged(handleId)
            }
        }
        lanNetworks = LanNetworks(applicationContext)

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.osmium.mobile/input_events"
        ).setStreamHandler(inputBridge)

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.osmium.mobile/deep_links"
        ).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                deepLinkSink = events
            }

            override fun onCancel(arguments: Any?) {
                deepLinkSink = null
            }
        })

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.osmium.mobile/native"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "deviceKeyCreate", "deviceKeySign", "deviceKeyRemove" -> deviceKey.handle(call, result)
                "googleSignIn" -> googleLogin.start(call, result)
                "googleSignInCancel" -> {
                    googleLogin.cancel(call.argument<String>("nonce"))
                    result.success(null)
                }
                "clipboardRevision" -> result.success(sessionClipboard.revision())
                "readLocalClipboardContent" -> sessionClipboard.read(call, result)
                "writeRemoteClipboardContent" -> sessionClipboard.write(call, result)
                "clearSessionClipboard" -> result.success(sessionClipboard.clearSource(call))
                "clipboardSourceConnected" -> result.success(sessionClipboard.sourceConnected(call))
                "cancelPendingClipboardWrite" -> {
                    sessionClipboard.cancelPendingWrite()
                    result.success(null)
                }
                "shareSessionDebugLog" -> {
                    result.success(shareSessionDebugLog(call.argument<String>("name")))
                }
                "dismissMessageNotification" -> {
                    call.argument<Number>("id")?.let { messageNotifications.dismiss(it.toLong()) }
                    result.success(null)
                }
                "postMessageNotification" -> {
                    val id = call.argument<Number>("id")?.toLong()
                    val title = call.argument<String>("title")
                    val preview = call.argument<String>("preview")
                    val channelName = call.argument<String>("channelName")
                    if (id != null && title != null && preview != null && channelName != null) {
                        messageNotifications.post(id, title, preview, channelName)
                    }
                    result.success(null)
                }
                "getAppVersionCode" -> {
                    @Suppress("DEPRECATION")
                    val info = packageManager.getPackageInfo(packageName, 0)
                    result.success(PackageInfoCompat.getLongVersionCode(info))
                }
                "getAppBuildInfo" -> {
                    result.success(mapOf(
                        "version" to BuildConfig.VERSION_NAME,
                        "gitCommitHash" to BuildConfig.GIT_COMMIT_HASH
                    ))
                }
                "getAndroidSdkInt" -> {
                    result.success(Build.VERSION.SDK_INT)
                }
                "getDisplayPixelSize" -> {
                    val mode = window.decorView.display?.mode
                    result.success(mode?.let {
                        mapOf("width" to it.physicalWidth, "height" to it.physicalHeight)
                    })
                }
                "getDeviceBrandModel" -> {
                    result.success(resolveDeviceBrandModel())
                }
                "getNoBackupFilesDirectory" -> {
                    backgroundExecutor.execute {
                        val path = runCatching { noBackupFilesDir.absolutePath }.getOrNull()
                        runOnUiThread { result.success(path) }
                    }
                }
                "getDisplayMetrics" -> {
                    result.success(resolveDisplayMetrics())
                }
                "setConnectionPresence" -> {
                    val enabled = call.argument<Boolean>("enabled") == true
                    val sessionActive = call.argument<Boolean>("sessionActive") == true
                    result.success(ConnectionService.update(this, enabled, sessionActive))
                }
                "setRemotePlayback" -> {
                    val sessionId = call.argument<String>("sessionId")
                    if (!sessionId.isNullOrEmpty()) {
                        ConnectionService.setRemotePlayback(
                            sessionId,
                            call.argument<Boolean>("active") == true,
                            inputBridge::emitRemoteDisconnectRequested
                        )
                    }
                    result.success(null)
                }
                "getInitialDeepLink" -> {
                    val link = initialDeepLink
                    initialDeepLink = null
                    result.success(link)
                }
                "openExternalUrl" -> {
                    val rawUrl = call.argument<String>("url")?.trim() ?: ""
                    val parsed = if (rawUrl.isNotEmpty()) Uri.parse(rawUrl) else null
                    val scheme = parsed?.scheme?.lowercase()
                    if (parsed != null && (scheme == "https" || scheme == "http")) {
                        try {
                            val intent = Intent(Intent.ACTION_VIEW, parsed).apply {
                                addCategory(Intent.CATEGORY_BROWSABLE)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    } else {
                        result.success(false)
                    }
                }
                "hasFloatingPermission" -> result.success(Settings.canDrawOverlays(this))
                "requestFloatingPermission" -> requestFloatingPermission(result)
                "showFloatingSession" -> {
                    val textureId = call.argument<Number>("textureId")?.toLong()
                    val width = call.argument<Int>("width") ?: 0
                    val height = call.argument<Int>("height") ?: 0
                    val bridge = surfaceBridge
                    if (bridge == null || textureId == null || !bridge.ownsTexture(textureId) ||
                        !keyboardCaptureResumed || isFinishing || isDestroyed || floatingWindow != null ||
                        !Settings.canDrawOverlays(this) || width <= 0 || height <= 0) {
                        result.success(false)
                    } else {
                        val overlay = try {
                            FloatingSessionWindow(this, bridge, inputBridge, textureId, width, height) { closed ->
                                if (floatingWindow === closed) floatingWindow = null
                            }
                        } catch (_: RuntimeException) { null }
                        floatingWindow = overlay
                        if (overlay == null) result.success(false) else overlay.show { result.success(it) }
                    }
                }
                "createSurface" -> {
                    floatingWindow?.close()
                    val width = call.argument<Int>("width") ?: 1920
                    val height = call.argument<Int>("height") ?: 1080
                    val info = surfaceBridge?.createSurface(width, height)
                    result.success(info)
                }
                "resizeSurface" -> {
                    val width = call.argument<Int>("width") ?: 1920
                    val height = call.argument<Int>("height") ?: 1080
                    surfaceBridge?.resizeSurface(width, height)
                    floatingWindow?.resize(width, height)
                    result.success(true)
                }
                "rebindSurface" -> {
                    val handleId = surfaceBridge?.rebindCurrentSurface() ?: 0L
                    result.success(handleId)
                }
                "setVideoFrameRate" -> {
                    val textureId = call.argument<Number>("textureId")?.toLong()
                    val fps = call.argument<Int>("fps")
                    if (textureId != null && fps != null) {
                        surfaceBridge?.setFrameRate(textureId, fps)
                    }
                    result.success(null)
                }
                "destroySurface" -> {
                    val textureId = call.argument<Number>("textureId")?.toLong()
                    floatingWindow?.takeIf { textureId == null || it.textureId == textureId }?.close()
                    surfaceBridge?.destroySurface(textureId)
                    result.success(true)
                }
                "setPointerCapture" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    setPointerCaptureEnabled(enabled)
                    result.success(pointerCaptureActive)
                }
                "setPhysicalKeyboardCapture" -> {
                    val scanCodes = call.argument<List<Int>>("scanCodes").orEmpty().toSet()
                    val keyCodes = call.argument<List<Int>>("keyCodes").orEmpty().toSet()
                    inputBridge.setPhysicalKeyboardKeys(scanCodes, keyCodes)
                    result.success(null)
                }
                "isPhysicalKeyboardAccessibilityEnabled" -> {
                    result.success(RemoteKeyboardAccessibilityService.isEnabled(this))
                }
                "openPhysicalKeyboardAccessibilitySettings" -> {
                    val opened = try {
                        startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                        true
                    } catch (_: ActivityNotFoundException) {
                        false
                    } catch (_: SecurityException) {
                        false
                    }
                    result.success(opened)
                }
                "setGamepadRumble" -> {
                    val left = (call.argument<Int>("left") ?: 0).coerceIn(0, 255)
                    val right = (call.argument<Int>("right") ?: 0).coerceIn(0, 255)
                    if (hasWindowFocus() || (left == 0 && right == 0)) {
                        inputBridge.setGamepadRumble(left, right)
                    }
                    result.success(null)
                }
                "setFeedbackVisible" -> {
                    sessionRefreshRate.setFeedbackVisible(call.argument<Boolean>("visible") == true)
                    result.success(null)
                }
                "setImmersiveMode" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    setImmersiveSystemBars(enabled)
                    result.success(true)
                }
                "setOrientationLock" -> {
                    // 0 = system rotation setting, 1 = portrait, 2 = landscape
                    val mode = call.argument<Int>("mode") ?: 0
                    requestedOrientation = when (mode) {
                        1 -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
                        2 -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                        else -> ActivityInfo.SCREEN_ORIENTATION_USER
                    }
                    result.success(true)
                }
                "compressAvatar" -> {
                    val rawBytes = call.argument<ByteArray>("bytes")
                    if (rawBytes == null || rawBytes.isEmpty()) {
                        result.success(null)
                    } else {
                        backgroundExecutor.execute {
                            val dataUri = compressAvatarToDataUri(rawBytes)
                            runOnUiThread { result.success(dataUri) }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun shareSessionDebugLog(name: String?): Boolean {
        if (name == null || !Regex("""osmium-session-[0-9]{1,18}\.log""").matches(name)) return false
        return try {
            val directory = File(filesDir, "session-logs").canonicalFile
            val file = File(directory, name).canonicalFile
            if (file.parentFile != directory || !file.isFile) return false

            val uri = FileProvider.getUriForFile(this, "$packageName.session-logs", file)
            val send = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_STREAM, uri)
                clipData = ClipData.newRawUri(name, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(send, null))
            true
        } catch (_: Exception) {
            false
        }
    }

    override fun onFlutterSurfaceViewCreated(flutterSurfaceView: FlutterSurfaceView) {
        super.onFlutterSurfaceViewCreated(flutterSurfaceView)
        sessionRefreshRate.attachSurface(flutterSurfaceView)
    }

    private fun findPointerCaptureTarget(): View {
        val root = findViewById<ViewGroup>(android.R.id.content)
        fun findFlutterView(view: View?): FlutterView? {
            if (view is FlutterView) return view
            if (view is ViewGroup) {
                for (i in 0 until view.childCount) {
                    val found = findFlutterView(view.getChildAt(i))
                    if (found != null) return found
                }
            }
            return null
        }
        return findFlutterView(root) ?: window.currentFocus ?: window.decorView
    }

    private fun applyPointerCaptureOnTarget() {
        if (!pointerCaptureDesired || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val target = findPointerCaptureTarget()
        if (captureTargetView != null && captureTargetView !== target) {
            captureTargetView?.releasePointerCapture()
            captureTargetView?.setOnCapturedPointerListener(null)
        }
        captureTargetView = target
        target.isFocusable = true
        target.isFocusableInTouchMode = true
        target.setOnCapturedPointerListener { _, event ->
            pointerCaptureActive && inputBridge.handleCapturedPointerEvent(event)
        }
        target.requestFocus()
        target.post {
            if (pointerCaptureDesired && captureTargetView === target && hasWindowFocus()) {
                if (!target.hasFocus()) target.requestFocus()
                target.requestPointerCapture()
            }
        }
    }

    private fun setPointerCaptureEnabled(enabled: Boolean) {
        pointerCaptureDesired = enabled
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            pointerCaptureActive = false
            return
        }
        if (enabled) {
            applyPointerCaptureOnTarget()
        } else {
            val target = captureTargetView ?: window.decorView
            target.releasePointerCapture()
            target.setOnCapturedPointerListener(null)
            captureTargetView = null
            updatePointerCapture(false)
        }
    }

    private fun updatePointerCapture(active: Boolean) {
        if (pointerCaptureActive == active) return
        pointerCaptureActive = active
        inputBridge.emitPointerCapture(active)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) sessionRefreshRate.refresh()
        if (hasFocus) messageNotifications.requestWhenVisible()
        inputBridge.setPhysicalKeyboardFocused(hasFocus && keyboardCaptureResumed)
        if (hasFocus) sessionClipboard.clearWhenForeground()
        if (!hasFocus) inputBridge.neutralizeGamepad()
        if (hasFocus && pointerCaptureDesired) {
            applyPointerCaptureOnTarget()
        } else if (!hasFocus) {
            updatePointerCapture(false)
        }
    }

    override fun onPointerCaptureChanged(hasCapture: Boolean) {
        super.onPointerCaptureChanged(hasCapture)
        if (hasCapture && (!pointerCaptureDesired || !hasWindowFocus())) {
            window.decorView.releasePointerCapture()
            return
        }
        if (!hasCapture && pointerCaptureActive && hasWindowFocus()) {
            pointerCaptureDesired = false
        }
        updatePointerCapture(hasCapture)
    }

    private fun setImmersiveSystemBars(enabled: Boolean) {
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        if (enabled) {
            controller.systemBarsBehavior =
                WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            controller.hide(WindowInsetsCompat.Type.systemBars())
            setLowLatencyWifiLock(true)
        } else {
            controller.show(WindowInsetsCompat.Type.systemBars())
            setLowLatencyWifiLock(false)
        }
    }

    @Suppress("DEPRECATION")
    private fun setLowLatencyWifiLock(enabled: Boolean) {
        try {
            if (enabled) {
                if (lowLatencyWifiLock == null) {
                    val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                    if (wm != null) {
                        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                        } else {
                            WifiManager.WIFI_MODE_FULL_HIGH_PERF
                        }
                        lowLatencyWifiLock = wm.createWifiLock(mode, "Osmium:LowLatencyStream").apply {
                            setReferenceCounted(false)
                        }
                    }
                }
                if (lowLatencyWifiLock?.isHeld == false) {
                    lowLatencyWifiLock?.acquire()
                }
            } else {
                if (lowLatencyWifiLock?.isHeld == true) {
                    lowLatencyWifiLock?.release()
                }
            }
        } catch (_: Exception) {
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (inputBridge.handleGamepadKeyEvent(event)) {
            return true
        }
        return super.dispatchKeyEvent(event)
    }

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
        if (inputBridge.handleGamepadMotionEvent(event)) {
            return true
        }
        return super.dispatchGenericMotionEvent(event)
    }

    private fun compressAvatarToDataUri(rawBytes: ByteArray): String? {
        return try {
            val orientation = try {
                ExifInterface(ByteArrayInputStream(rawBytes)).getAttributeInt(
                    ExifInterface.TAG_ORIENTATION,
                    ExifInterface.ORIENTATION_NORMAL
                )
            } catch (_: Exception) {
                ExifInterface.ORIENTATION_NORMAL
            }

            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, bounds)
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null

            var sampleSize = 1
            val minSide = min(bounds.outWidth, bounds.outHeight)
            while (minSide / (sampleSize * 2) >= 256) {
                sampleSize *= 2
            }

            val decodeOpts = BitmapFactory.Options().apply { inSampleSize = sampleSize }
            var decoded = BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, decodeOpts)
                ?: return null

            val matrix = Matrix()
            when (orientation) {
                ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
                ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
                ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
                ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.preScale(-1f, 1f)
                ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.preScale(1f, -1f)
                ExifInterface.ORIENTATION_TRANSPOSE -> {
                    matrix.postRotate(90f)
                    matrix.preScale(-1f, 1f)
                }
                ExifInterface.ORIENTATION_TRANSVERSE -> {
                    matrix.postRotate(270f)
                    matrix.preScale(-1f, 1f)
                }
            }
            if (!matrix.isIdentity) {
                val oriented = Bitmap.createBitmap(
                    decoded,
                    0,
                    0,
                    decoded.width,
                    decoded.height,
                    matrix,
                    true
                )
                if (oriented != decoded) {
                    decoded.recycle()
                    decoded = oriented
                }
            }

            val side = min(decoded.width, decoded.height)
            val cropX = (decoded.width - side) / 2
            val cropY = (decoded.height - side) / 2
            val cropped = Bitmap.createBitmap(decoded, cropX, cropY, side, side)
            if (cropped != decoded) decoded.recycle()

            var scaled = Bitmap.createScaledBitmap(cropped, 128, 128, true)
            if (scaled != cropped) cropped.recycle()

            val targetMaxBytes = 48 * 1024
            val hardMaxBytes = 64 * 1024
            val out = ByteArrayOutputStream()
            var quality = 90
            while (quality >= 30) {
                out.reset()
                scaled.compress(Bitmap.CompressFormat.JPEG, quality, out)
                if (out.size() <= targetMaxBytes) break
                quality -= 8
            }

            if (out.size() > hardMaxBytes) {
                val smaller = Bitmap.createScaledBitmap(scaled, 96, 96, true)
                if (smaller != scaled) {
                    scaled.recycle()
                    scaled = smaller
                }
                out.reset()
                scaled.compress(Bitmap.CompressFormat.JPEG, 70, out)
            }

            scaled.recycle()
            val bytes = out.toByteArray()
            if (bytes.isEmpty() || bytes.size > hardMaxBytes) return null
            "data:image/jpeg;base64," + Base64.encodeToString(bytes, Base64.NO_WRAP)
        } catch (_: Exception) {
            null
        }
    }

    private fun requestFloatingPermission(result: MethodChannel.Result) {
        if (Settings.canDrawOverlays(this)) {
            result.success(true)
            return
        }
        if (overlayPermission != null || !keyboardCaptureResumed || isFinishing || isDestroyed) {
            result.success(false)
            return
        }
        overlayPermission = result
        val launched = runCatching {
            startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")))
        }.recoverCatching {
            startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION))
        }
        if (launched.isFailure) {
            overlayPermission = null
            result.success(false)
        }
    }

    override fun onStart() {
        super.onStart()
        ConnectionService.setActivityVisible(true)
        surfaceBridge?.setRendering(true)
    }

    override fun onStop() {
        surfaceBridge?.setRendering(false)
        ConnectionService.setActivityVisible(false)
        super.onStop()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        floatingWindow?.close()
        overlayPermission?.success(false)
        overlayPermission = null
        crashDiagnostics?.close()
        crashDiagnostics = null
        lanNetworks?.close()
        lanNetworks = null
        vpnStatus?.close()
        vpnStatus = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        floatingWindow?.close()
        googleLogin.cancel()
        deviceKey.close()
        getSystemService(InputManager::class.java)?.unregisterInputDeviceListener(inputBridge)
        inputBridge.setPhysicalKeyboardFocused(false)
        ConnectionService.update(this, false, false)
        setLowLatencyWifiLock(false)
        lowLatencyWifiLock = null
        backgroundExecutor.shutdownNow()
        sessionClipboard.close()
        surfaceBridge?.destroySurface()
        sessionRefreshRate.attachSurface(null)
        super.onDestroy()
    }

}
