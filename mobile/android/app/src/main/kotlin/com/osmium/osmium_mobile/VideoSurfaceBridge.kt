package com.osmium.osmium_mobile

import android.view.Surface
import io.flutter.view.TextureRegistry

class VideoSurfaceBridge(
    private val textureRegistry: TextureRegistry,
    private val onFrameRateChanged: (Float) -> Unit,
    private val onSurfaceHandleChanged: (Long) -> Unit
) {
    private var producer: TextureRegistry.SurfaceProducer? = null
    private var rendering = true
    private var requestedFrameRate = 0f
    private var currentSurfaceHandle: Long = 0L
    private var boundSurface: Surface? = null
    private var floatingSurface: Surface? = null

    companion object {
        init {
            System.loadLibrary("osmium_mobile_engine")
        }
    }

    private external fun nativeRegisterSurface(surface: Surface): Long
    private external fun nativeUnregisterSurface(handleId: Long)

    fun createSurface(width: Int, height: Int): Map<String, Long> {
        destroySurface()
        val prod = textureRegistry.createSurfaceProducer()
        prod.setSize(width.coerceAtLeast(16), height.coerceAtLeast(16))
        prod.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
            override fun onSurfaceAvailable() {
                rebindSurface(prod)
            }

            override fun onSurfaceCleanup() {
                if (producer !== prod || floatingSurface != null) return
                releaseNativeHandle()
                updateFrameRate()
                onSurfaceHandleChanged(0L)
            }
        })
        producer = prod
        rebindSurface(prod)
        return mapOf(
            "textureId" to prod.id(),
            "surfaceHandleId" to currentSurfaceHandle
        )
    }

    private fun rebindSurface(prod: TextureRegistry.SurfaceProducer, force: Boolean = false) {
        if (!rendering || producer !== prod || floatingSurface != null) return
        val surf = prod.surface
        if (!surf.isValid || (!force && surf === boundSurface && currentSurfaceHandle != 0L)) return
        releaseNativeHandle()
        boundSurface = surf
        currentSurfaceHandle = nativeRegisterSurface(surf)
        updateFrameRate()
        onSurfaceHandleChanged(currentSurfaceHandle)
    }

    fun ownsTexture(textureId: Long): Boolean = producer?.id() == textureId

    fun showFloatingSurface(textureId: Long, surface: Surface): Boolean {
        if (!ownsTexture(textureId) || !surface.isValid || floatingSurface != null) return false
        val handle = nativeRegisterSurface(surface)
        if (handle == 0L) return false
        releaseNativeHandle()
        floatingSurface = surface
        boundSurface = surface
        currentSurfaceHandle = handle
        updateFrameRate()
        onSurfaceHandleChanged(handle)
        return true
    }

    fun hideFloatingSurface(surface: Surface) {
        if (floatingSurface !== surface) return
        floatingSurface = null
        releaseNativeHandle()
        if (rendering) producer?.let { rebindSurface(it) }
        if (currentSurfaceHandle == 0L) {
            updateFrameRate()
            onSurfaceHandleChanged(0L)
        }
    }

    fun setRendering(enabled: Boolean) {
        if (rendering == enabled) return
        rendering = enabled
        if (floatingSurface != null) return
        if (enabled) {
            producer?.let { rebindSurface(it) }
        } else {
            releaseNativeHandle()
            updateFrameRate()
            onSurfaceHandleChanged(0L)
        }
    }

    fun rebindCurrentSurface(): Long {
        val prod = producer ?: return 0L
        rebindSurface(prod, force = true)
        return currentSurfaceHandle
    }

    fun resizeSurface(width: Int, height: Int) {
        val prod = producer ?: return
        prod.setSize(width.coerceAtLeast(16), height.coerceAtLeast(16))
        rebindSurface(prod)
    }

    fun setFrameRate(textureId: Long, fps: Int) {
        if (producer?.id() != textureId) return
        requestedFrameRate = fps.coerceAtLeast(0).toFloat()
        updateFrameRate()
    }

    private fun updateFrameRate() {
        onFrameRateChanged(if (currentSurfaceHandle != 0L) requestedFrameRate else 0f)
    }

    private fun releaseNativeHandle() {
        val h = currentSurfaceHandle
        currentSurfaceHandle = 0L
        boundSurface = null
        if (h != 0L) {
            nativeUnregisterSurface(h)
        }
    }

    fun destroySurface(textureId: Long? = null) {
        val old = producer
        if (textureId != null && old?.id() != textureId) return
        producer = null
        floatingSurface = null
        requestedFrameRate = 0f
        releaseNativeHandle()
        updateFrameRate()
        old?.release()
    }
}
