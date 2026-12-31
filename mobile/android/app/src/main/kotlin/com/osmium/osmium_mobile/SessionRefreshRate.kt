package com.osmium.osmium_mobile

import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Choreographer
import android.view.Display
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.Window
import kotlin.math.abs
import kotlin.math.roundToInt

internal class SessionRefreshRate(
    private val window: Window,
    private val report: (Map<String, Number>) -> Unit
) : SurfaceHolder.Callback, DisplayManager.DisplayListener, Choreographer.FrameCallback {
    private data class Target(val displayId: Int, val rate: Float, val modeId: Int)
    private data class WindowPreference(val rate: Float, val modeId: Int, val balanced: Boolean)

    private val manager = window.context.getSystemService(DisplayManager::class.java)
    private val handler = Handler(Looper.getMainLooper())
    private val choreographer by lazy { Choreographer.getInstance() }
    private var output: SurfaceView? = null
    private var surface: Surface? = null
    private var foreground = false
    private var streamRate = 0f
    private var feedbackVisible = false
    private val frameRate: Float
        get() = if (streamRate > 0f) streamRate else if (feedbackVisible) 120f else 0f
    private var target: Target? = null
    private var originalWindow: WindowPreference? = null
    private val originalViewRates = mutableMapOf<View, Float>()
    private var preferMode = false
    private var observedRate = 0f
    private var observedMode = 0
    private var displayUpdatePending = false
    private val displayUpdate = Runnable {
        displayUpdatePending = false
        if (target != null) refresh()
    }
    private var probeStart = 0L
    private var probeFrames = 0
    private var probing = false

    fun attachSurface(view: SurfaceView?) {
        if (view === output) return
        release()
        output?.holder?.removeCallback(this)
        output = view
        surface = view?.holder?.surface?.takeIf { it.isValid }
        view?.holder?.addCallback(this)
        refresh()
    }

    fun setForeground(visible: Boolean) {
        foreground = visible
        refresh()
    }

    fun setFrameRate(fps: Float) {
        if (streamRate == fps) return
        streamRate = fps
        updateTarget()
    }

    fun setFeedbackVisible(visible: Boolean) {
        if (feedbackVisible == visible) return
        feedbackVisible = visible
        if (streamRate <= 0f) updateTarget()
    }

    private fun updateTarget() {
        stopProbe()
        preferMode = false
        refresh()
    }

    override fun surfaceCreated(holder: SurfaceHolder) {
        if (holder !== output?.holder) return
        surface = holder.surface
        refresh()
    }

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
        surfaceCreated(holder)
    }

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        if (holder !== output?.holder) return
        release()
        surface = null
    }

    override fun onDisplayAdded(displayId: Int) = Unit

    override fun onDisplayRemoved(displayId: Int) {
        if (displayId == target?.displayId) {
            release()
            refresh()
        }
    }

    override fun onDisplayChanged(displayId: Int) {
        val request = target ?: return
        if (displayUpdatePending) return
        val display = output?.display ?: return
        if (display.displayId != displayId) return
        val minimum = minOf(frameRate, request.rate) * 0.9f
        val rate = display.refreshRate
        val dropped = observedRate >= minimum && rate < minimum
        observedRate = rate
        if (displayId != request.displayId || display.mode.modeId != observedMode || dropped) {
            displayUpdatePending = handler.postDelayed(displayUpdate, 200L)
        }
    }

    private fun watchDisplay() {
        val displays = manager ?: return
        if (Build.VERSION.SDK_INT >= 36) {
            val events = DisplayManager.EVENT_TYPE_DISPLAY_CHANGED or
                DisplayManager.EVENT_TYPE_DISPLAY_REFRESH_RATE or DisplayManager.EVENT_TYPE_DISPLAY_REMOVED
            try {
                displays.registerDisplayListener(window.context.mainExecutor, events, this)
                return
            } catch (e: RuntimeException) {
                Log.w("SessionRefreshRate", "Refresh event subscription unavailable", e)
            }
        }
        displays.registerDisplayListener(this, handler)
    }

    private fun chooseTarget(display: Display): Target {
        val current = display.mode
        val modes = display.supportedModes.filter {
            it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight &&
                it.refreshRate.isFinite() && it.refreshRate > 0f
        }
        val rates = sortedSetOf<Float>()
        modes.mapTo(rates) { it.refreshRate }
        if (Build.VERSION.SDK_INT >= 31) {
            current.alternativeRefreshRates.filterTo(rates) { it.isFinite() && it > 0f }
        }
        if (current.refreshRate.isFinite() && current.refreshRate > 0f) rates.add(current.refreshRate)
        val high = frameRate > 60f
        if (high && Build.VERSION.SDK_INT >= 36 && rates.none { it > 60f }) {
            val suggested = runCatching { display.getSuggestedFrameRate(Display.FRAME_RATE_CATEGORY_HIGH) }
                .getOrDefault(0f)
            if (suggested.isFinite() && suggested > 60f) rates.add(suggested)
        }
        val matching = rates.firstOrNull {
            val multiple = (it / frameRate).roundToInt()
            multiple >= 1 && abs(it - multiple * frameRate) < 0.5f
        }
        val rate = when {
            !high && Build.VERSION.SDK_INT >= 34 -> frameRate
            matching != null -> matching
            high -> rates.firstOrNull { it >= frameRate } ?: rates.lastOrNull()
            else -> rates.minByOrNull { abs(it - frameRate) }
        } ?: frameRate
        val mode = modes.firstOrNull { it.modeId == current.modeId && it.refreshRate == rate }
            ?: modes.firstOrNull { it.refreshRate == rate }
        return Target(display.displayId, rate, mode?.modeId ?: 0)
    }

    fun refresh() {
        val display = output?.display
        val activeSurface = surface
        if (!foreground || frameRate <= 0f || display == null || !display.isValid ||
            activeSurface == null || !activeSurface.isValid) {
            release()
            return
        }
        val next = chooseTarget(display)
        if (target == null) {
            val attrs = window.attributes
            originalWindow = WindowPreference(
                attrs.preferredRefreshRate, attrs.preferredDisplayModeId,
                Build.VERSION.SDK_INT >= 35 && attrs.isFrameRatePowerSavingsBalanced
            )
            watchDisplay()
        }
        if (next != target) {
            stopProbe()
            preferMode = false
            target = next
        }
        observedMode = display.mode.modeId
        observedRate = display.refreshRate
        val high = frameRate > 60f
        val highMode = high && next.rate > 60f
        val modeId = if (highMode && (preferMode || Build.VERSION.SDK_INT < 30)) next.modeId else 0
        val rate = if (modeId != 0 || (high && !highMode)) 0f else next.rate
        applyWindow(WindowPreference(rate, modeId, !high && originalWindow?.balanced == true))
        applyViews(if (high) next.rate else 0f)
        applySurface(activeSurface, if (highMode) next.rate else frameRate)
        if (high) {
            startProbe()
        } else {
            stopProbe()
        }
    }

    private fun applyWindow(preference: WindowPreference) {
        val attrs = window.attributes
        val balanceChanged = Build.VERSION.SDK_INT >= 35 &&
            attrs.isFrameRatePowerSavingsBalanced != preference.balanced
        if (attrs.preferredDisplayModeId == preference.modeId &&
            attrs.preferredRefreshRate == preference.rate && !balanceChanged) return
        try {
            attrs.preferredDisplayModeId = preference.modeId
            attrs.preferredRefreshRate = preference.rate
            if (Build.VERSION.SDK_INT >= 35) attrs.setFrameRatePowerSavingsBalanced(preference.balanced)
            window.attributes = attrs
        } catch (e: RuntimeException) {
            Log.w("SessionRefreshRate", "Window refresh request rejected", e)
        }
    }

    private fun applyViews(rate: Float) {
        if (Build.VERSION.SDK_INT < 35) return
        if (rate > 0f) {
            val requested = if (rate > 60f) rate else View.REQUESTED_FRAME_RATE_CATEGORY_HIGH
            for (view in listOfNotNull(output, output?.parent as? View, window.decorView)) {
                originalViewRates.getOrPut(view) { view.requestedFrameRate }
                setViewRate(view, requested)
            }
        } else {
            for ((view, previous) in originalViewRates) setViewRate(view, previous)
            originalViewRates.clear()
        }
    }

    private fun setViewRate(view: View, rate: Float) {
        if (Build.VERSION.SDK_INT < 35 || view.requestedFrameRate.compareTo(rate) == 0) return
        try {
            view.requestedFrameRate = rate
            view.invalidate()
        } catch (e: RuntimeException) {
            Log.w("SessionRefreshRate", "View refresh request rejected", e)
        }
    }

    private fun applySurface(surface: Surface, rate: Float) {
        if (Build.VERSION.SDK_INT < 30 || !surface.isValid) return
        val compatibility = if (rate > 0f && frameRate <= 60f)
            Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE else Surface.FRAME_RATE_COMPATIBILITY_DEFAULT
        try {
            surface.setFrameRate(rate, compatibility)
        } catch (e: RuntimeException) {
            Log.w("SessionRefreshRate", "Surface refresh request rejected", e)
        }
    }

    private fun startProbe() {
        if (probing) return
        probing = true
        probeStart = 0L
        probeFrames = 0
        choreographer.postFrameCallbackDelayed(this, 500L)
    }

    private fun stopProbe() {
        if (probing) choreographer.removeFrameCallback(this)
        probing = false
    }

    override fun doFrame(frameTimeNanos: Long) {
        if (!probing) return
        val request = target ?: return
        if (probeStart == 0L) probeStart = frameTimeNanos else probeFrames++
        val elapsed = frameTimeNanos - probeStart
        if (elapsed < 300_000_000L) {
            choreographer.postFrameCallback(this)
            return
        }
        probing = false
        val display = output?.display ?: return
        val vsyncHz = 1_000_000_000.0 * probeFrames / elapsed
        if (streamRate > 0f) report(
            mapOf(
                "streamFps" to frameRate,
                "requestedHz" to if (request.rate > 60f) request.rate else frameRate,
                "displayHz" to display.refreshRate,
                "modeHz" to display.mode.refreshRate,
                "appVsyncHz" to vsyncHz,
                "preferredModeId" to window.attributes.preferredDisplayModeId
            )
        )
        val minimum = minOf(frameRate, request.rate) * 0.9f
        if (!preferMode && Build.VERSION.SDK_INT >= 30 && request.rate > 60f && request.modeId != 0 &&
            (display.refreshRate < minimum || vsyncHz < minimum)) {
            preferMode = true
            refresh()
        }
    }

    private fun release() {
        val original = originalWindow ?: return
        stopProbe()
        handler.removeCallbacks(displayUpdate)
        displayUpdatePending = false
        manager?.unregisterDisplayListener(this)
        target = null
        originalWindow = null
        preferMode = false
        surface?.let { applySurface(it, 0f) }
        applyViews(0f)
        applyWindow(original)
    }
}
