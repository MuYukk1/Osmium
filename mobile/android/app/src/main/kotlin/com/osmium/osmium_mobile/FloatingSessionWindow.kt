package com.osmium.osmium_mobile

import android.annotation.SuppressLint
import android.app.Activity
import android.app.AppOpsManager
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.PixelFormat
import android.graphics.Point
import android.graphics.SurfaceTexture
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.MotionEvent
import android.view.Surface
import android.view.TextureView
import android.view.View
import android.view.WindowInsets
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import androidx.core.content.ContextCompat
import kotlin.math.min
import kotlin.math.roundToInt

internal class FloatingSessionWindow(
    private val activity: Activity,
    private val surfaces: VideoSurfaceBridge,
    private val events: InputCaptureBridge,
    val textureId: Long,
    width: Int,
    height: Int,
    private val onClosed: (FloatingSessionWindow) -> Unit
) : TextureView.SurfaceTextureListener {
    private val context = if (Build.VERSION.SDK_INT >= 30) {
        activity.createWindowContext(WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY, null)
    } else activity.applicationContext
    private val windows = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private val ops = context.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
    private val main = Handler(Looper.getMainLooper())
    private val root = LinearLayout(context)
    private val video = TextureView(context)
    private val headerHeight = dp(40)
    private val layout = WindowManager.LayoutParams(
        1, 1, WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
            WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
            WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED or
            WindowManager.LayoutParams.FLAG_SECURE,
        PixelFormat.TRANSLUCENT
    ).apply { gravity = Gravity.TOP or Gravity.LEFT }
    private val touch = FloatingSessionTouch(context) { action, x, y, wheel ->
        if (active && !closed && surfaces.ownsTexture(textureId)) {
            events.emitFloatingInput(textureId, action, x, y, wheel)
        }
    }
    private var bufferWidth = width.coerceIn(16, 16384)
    private var bufferHeight = height.coerceIn(16, 16384)
    private var expanded = false
    private var bounds = Point()
    private var surface: Surface? = null
    private var completion: ((Boolean) -> Unit)? = null
    private var closed = false
    var active = false
        private set

    private val deadline = Runnable { if (!active) close() }
    private val appOpsListener = AppOpsManager.OnOpChangedListener { _, _ ->
        main.post { if (!closed && !Settings.canDrawOverlays(activity)) close() }
    }
    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == Intent.ACTION_SCREEN_OFF) close()
        }
    }

    private fun dp(value: Int) = (value * context.resources.displayMetrics.density).roundToInt()

    private fun shape(color: Int, radius: Int) = GradientDrawable().apply {
        setColor(color)
        cornerRadius = dp(radius).toFloat()
    }

    private fun button(icon: Int, label: Int, action: () -> Unit) = ImageButton(context).apply {
        setImageResource(icon)
        contentDescription = context.getString(label)
        tooltipText = contentDescription
        background = shape(0xff323845.toInt(), 10)
        setPadding(dp(7), dp(7), dp(7), dp(7))
        scaleType = ImageView.ScaleType.FIT_CENTER
        filterTouchesWhenObscured = true
        setOnClickListener { if (active && !closed) action() }
        layoutParams = LinearLayout.LayoutParams(dp(32), dp(32)).apply { marginEnd = dp(6) }
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun configureViews() {
        root.orientation = LinearLayout.VERTICAL
        root.background = shape(0xff171a22.toInt(), 15)
        root.clipToOutline = true
        root.elevation = dp(8).toFloat()
        root.alpha = 0.94f
        val bar = LinearLayout(context).apply {
            gravity = Gravity.CENTER_VERTICAL
            orientation = LinearLayout.HORIZONTAL
        }
        val handle = FrameLayout(context).apply {
            contentDescription = context.getString(R.string.remote_float_move)
            addView(ImageView(context).apply { setImageResource(R.mipmap.ic_launcher) },
                FrameLayout.LayoutParams(dp(22), dp(22), Gravity.START or Gravity.CENTER_VERTICAL).apply {
                    marginStart = dp(10)
                })
            addView(View(context).apply { background = shape(0xff818896.toInt(), 3) },
                FrameLayout.LayoutParams(dp(32), dp(4), Gravity.CENTER))
        }
        var originX = 0
        var originY = 0
        var startX = 0f
        var startY = 0f
        handle.setOnTouchListener { _, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    originX = layout.x
                    originY = layout.y
                    startX = event.rawX
                    startY = event.rawY
                }
                MotionEvent.ACTION_MOVE -> {
                    layout.x = originX + (event.rawX - startX).roundToInt()
                    layout.y = originY + (event.rawY - startY).roundToInt()
                    move()
                }
            }
            true
        }
        bar.addView(handle, LinearLayout.LayoutParams(0, headerHeight, 1f))
        bar.addView(button(R.drawable.remote_float_size, R.string.remote_float_size) {
            expanded = !expanded
            position()
        })
        bar.addView(button(R.drawable.remote_float_restore, R.string.remote_float_restore) {
            val intent = Intent(activity, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            runCatching { activity.startActivity(intent) }
        })
        root.addView(bar, LinearLayout.LayoutParams(-1, headerHeight))
        video.surfaceTextureListener = this
        video.filterTouchesWhenObscured = true
        video.setOnTouchListener(touch)
        root.addView(video, LinearLayout.LayoutParams(-1, 0, 1f))
    }

    @Suppress("DEPRECATION")
    private fun availableSize(): Point {
        if (Build.VERSION.SDK_INT < 30) return Point().also { windows.defaultDisplay.getSize(it) }
        val metrics = windows.currentWindowMetrics
        val insets = metrics.windowInsets.getInsetsIgnoringVisibility(
            WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout()
        )
        return Point(metrics.bounds.width() - insets.left - insets.right,
            metrics.bounds.height() - insets.top - insets.bottom)
    }

    fun position(initial: Boolean = false) {
        if (closed) return
        val area = try { availableSize() } catch (_: RuntimeException) { close(); return }
        bounds = area
        val gap = dp(8)
        val maxWidth = min(area.x - 2 * gap, dp(if (expanded) 540 else 344))
        val maxHeight = (area.y * if (expanded) 0.72 else 0.5).roundToInt() - headerHeight
        val scale = min(maxWidth.toDouble() / bufferWidth, maxHeight.toDouble() / bufferHeight)
        val width = (bufferWidth * scale).roundToInt().coerceAtLeast(1)
        val height = (bufferHeight * scale).roundToInt().coerceAtLeast(1)
        layout.width = maxOf(width, dp(180)).coerceAtMost(maxWidth.coerceAtLeast(1))
        layout.height = height + headerHeight
        if (video.layoutParams.width != width || video.layoutParams.height != height) {
            video.layoutParams = LinearLayout.LayoutParams(width, height).apply { gravity = Gravity.CENTER_HORIZONTAL }
        }
        if (initial) {
            layout.x = area.x - layout.width - gap
            layout.y = gap
        }
        move()
    }

    private fun move() {
        if (closed) return
        layout.x = layout.x.coerceIn(0, (bounds.x - layout.width).coerceAtLeast(0))
        layout.y = layout.y.coerceIn(0, (bounds.y - layout.height).coerceAtLeast(0))
        if (root.isAttachedToWindow) {
            try { windows.updateViewLayout(root, layout) } catch (_: RuntimeException) { close() }
        }
    }

    fun resize(width: Int, height: Int) {
        if (closed || width <= 0 || height <= 0) return
        bufferWidth = width.coerceIn(16, 16384)
        bufferHeight = height.coerceIn(16, 16384)
        try {
            video.surfaceTexture?.setDefaultBufferSize(bufferWidth, bufferHeight)
        } catch (_: RuntimeException) {
            close()
            return
        }
        position()
    }

    fun show(callback: (Boolean) -> Unit) {
        completion = callback
        try {
            configureViews()
            position(initial = true)
            if (closed) return
            ContextCompat.registerReceiver(context, screenReceiver, IntentFilter(Intent.ACTION_SCREEN_OFF),
                ContextCompat.RECEIVER_NOT_EXPORTED)
            ops.startWatchingMode(AppOpsManager.OPSTR_SYSTEM_ALERT_WINDOW, activity.packageName, appOpsListener)
            windows.addView(root, layout)
            main.postDelayed(deadline, 5500)
        } catch (_: RuntimeException) { close() }
    }

    override fun onSurfaceTextureAvailable(texture: SurfaceTexture, width: Int, height: Int) {
        if (closed) return
        try {
            texture.setDefaultBufferSize(bufferWidth, bufferHeight)
            val output = Surface(texture)
            surface = output
            if (!surfaces.showFloatingSurface(textureId, output)) main.post { close() }
        } catch (_: RuntimeException) { main.post { close() } }
    }

    override fun onSurfaceTextureUpdated(texture: SurfaceTexture) {
        if (closed || active || surface == null) return
        main.removeCallbacks(deadline)
        val keyguard = context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        if (!surfaces.ownsTexture(textureId) || activity.isFinishing || activity.isDestroyed ||
            keyguard.isKeyguardLocked || !Settings.canDrawOverlays(activity)) {
            main.post { close() }
            return
        }
        active = true
        events.emitFloatingInput(textureId, "opened")
        if (!runCatching { activity.moveTaskToBack(true) }.getOrDefault(false)) {
            main.post { close() }
            return
        }
        root.animate().alpha(1f).setDuration(150).start()
        finish(true)
    }

    override fun onSurfaceTextureSizeChanged(texture: SurfaceTexture, width: Int, height: Int) = Unit

    override fun onSurfaceTextureDestroyed(texture: SurfaceTexture): Boolean {
        if (!closed) main.post { close() }
        return true
    }

    private fun finish(ok: Boolean) {
        val callback = completion
        completion = null
        callback?.invoke(ok)
    }

    fun close() {
        if (closed) return
        closed = true
        main.removeCallbacks(deadline)
        touch.cancel()
        if (active) events.emitFloatingInput(textureId, "closed")
        active = false
        runCatching { ops.stopWatchingMode(appOpsListener) }
        runCatching { context.unregisterReceiver(screenReceiver) }
        video.surfaceTextureListener = null
        surface?.let {
            runCatching { surfaces.hideFloatingSurface(it) }
            it.release()
        }
        surface = null
        runCatching { windows.removeViewImmediate(root) }
        onClosed(this)
        finish(false)
    }
}
