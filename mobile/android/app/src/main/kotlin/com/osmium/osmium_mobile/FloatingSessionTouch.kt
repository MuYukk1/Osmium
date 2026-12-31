package com.osmium.osmium_mobile

import android.annotation.SuppressLint
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration

internal class FloatingSessionTouch(
    context: Context,
    private val send: (String, Double, Double, Double) -> Unit
) : View.OnTouchListener {
    private data class Tap(val x: Double, val y: Double, val width: Int, val height: Int, val time: Long)

    private val main = Handler(Looper.getMainLooper())
    private val threshold = ViewConfiguration.get(context).scaledTouchSlop.toFloat()
    private val doubleTapSlop = 32.0 * context.resources.displayMetrics.density
    private var lastTap: Tap? = null
    private var pointer = -1
    private var startX = 0f
    private var startY = 0f
    private var x = 0.0
    private var y = 0.0
    private var dragging = false
    private var scrolling = false
    private var longPressed = false
    private var scrollY = 0f
    private val hold = Runnable {
        if (pointer != -1 && !dragging && !scrolling) {
            longPressed = true
            send("right", x, y, 0.0)
        }
    }

    fun cancel() {
        lastTap = null
        releasePointer()
    }

    private fun releasePointer() {
        main.removeCallbacks(hold)
        if (dragging) send("up", x, y, 0.0)
        dragging = false
        scrolling = false
        longPressed = false
        pointer = -1
    }

    private fun sendTap(view: View, time: Long) {
        val previous = lastTap
        if (previous != null && time - previous.time in 0L..500L &&
            previous.width == view.width && previous.height == view.height) {
            val dx = (x - previous.x) * view.width
            val dy = (y - previous.y) * view.height
            if (dx * dx + dy * dy <= doubleTapSlop * doubleTapSlop) {
                x = previous.x
                y = previous.y
            }
        }
        lastTap = Tap(x, y, view.width, view.height, time)
        send("tap", x, y, 0.0)
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouch(view: View, event: MotionEvent): Boolean {
        if (view.width == 0 || view.height == 0 ||
            (event.flags and MotionEvent.FLAG_WINDOW_IS_OBSCURED) != 0) {
            cancel()
            return false
        }
        fun setPosition(at: Int) {
            x = (event.getX(at) / view.width).coerceIn(0f, 1f).toDouble()
            y = (event.getY(at) / view.height).coerceIn(0f, 1f).toDouble()
        }
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                if (pointer != -1) cancel()
                pointer = event.getPointerId(0)
                startX = event.x
                startY = event.y
                setPosition(0)
                main.postDelayed(hold, ViewConfiguration.getLongPressTimeout().toLong())
            }
            MotionEvent.ACTION_POINTER_DOWN -> {
                main.removeCallbacks(hold)
                if (dragging) send("up", x, y, 0.0)
                dragging = false
                scrolling = true
                scrollY = (event.getY(0) + event.getY(1)) / 2
            }
            MotionEvent.ACTION_MOVE -> {
                val at = event.findPointerIndex(pointer)
                if (scrolling && event.pointerCount == 2) {
                    val center = (event.getY(0) + event.getY(1)) / 2
                    send("wheel", x, y, (center - scrollY).toDouble())
                    scrollY = center
                } else if (at >= 0 && !longPressed && !scrolling) {
                    val dx = event.getX(at) - startX
                    val dy = event.getY(at) - startY
                    if (!dragging && dx * dx + dy * dy > threshold * threshold) {
                        main.removeCallbacks(hold)
                        dragging = true
                        send("down", x, y, 0.0)
                    }
                    if (dragging) {
                        setPosition(at)
                        send("move", x, y, 0.0)
                    }
                }
            }
            MotionEvent.ACTION_UP -> {
                val primary = !scrolling && !longPressed && event.getPointerId(0) == pointer
                if (primary && !dragging) {
                    sendTap(view, event.eventTime)
                    releasePointer()
                } else {
                    if (primary) setPosition(0)
                    cancel()
                }
            }
            MotionEvent.ACTION_CANCEL -> cancel()
        }
        return true
    }
}
