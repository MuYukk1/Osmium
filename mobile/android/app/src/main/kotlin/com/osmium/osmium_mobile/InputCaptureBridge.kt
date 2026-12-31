package com.osmium.osmium_mobile

import android.hardware.input.InputManager
import android.os.Build
import android.os.CombinedVibration
import android.os.VibrationEffect
import android.os.Vibrator
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import io.flutter.plugin.common.EventChannel
import kotlin.math.abs
import kotlin.math.roundToInt

class InputCaptureBridge : EventChannel.StreamHandler, InputManager.InputDeviceListener {
    private var eventSink: EventChannel.EventSink? = null
    private var physicalKeyboardFocused = false
    private var physicalKeyboardScanCodes = emptySet<Int>()
    private var physicalKeyboardKeyCodes = emptySet<Int>()
    private var pendingSurfaceHandleId: Long? = null
    private var lastMouseButtons: Int = 0
    private var gamepadKeyMask: Int = 0
    private var gamepadHatMask: Int = 0
    private var gamepadDeviceId: Int? = null
    private var lastLx: Int = 0
    private var lastLy: Int = 0
    private var lastRx: Int = 0
    private var lastRy: Int = 0
    private var lastLt: Int = 0
    private var lastRt: Int = 0

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        updatePhysicalKeyboardCapture()
        val pending = pendingSurfaceHandleId
        if (events != null && pending != null) {
            pendingSurfaceHandleId = null
            emitSurfaceChanged(pending)
        }
    }

    override fun onCancel(arguments: Any?) {
        selectGamepad(null)
        lastMouseButtons = 0
        eventSink = null
        updatePhysicalKeyboardCapture()
    }

    fun emitRemoteDisconnectRequested(sessionId: String) {
        eventSink?.success(mapOf("kind" to "remote_disconnect_requested", "sessionId" to sessionId))
    }

    fun emitDisplayRate(metrics: Map<String, Number>) {
        eventSink?.success(mapOf("kind" to "display_rate", "metrics" to metrics))
    }

    fun emitFloatingInput(textureId: Long, action: String, x: Double = 0.0, y: Double = 0.0, wheel: Double = 0.0) {
        eventSink?.success(mapOf(
            "kind" to "floating_input", "texture" to textureId,
            "action" to action, "x" to x, "y" to y, "wheel" to wheel
        ))
    }

    fun setPhysicalKeyboardKeys(scanCodes: Set<Int>, keyCodes: Set<Int>) {
        physicalKeyboardScanCodes = scanCodes
        physicalKeyboardKeyCodes = keyCodes
        updatePhysicalKeyboardCapture()
    }

    fun setPhysicalKeyboardFocused(focused: Boolean) {
        physicalKeyboardFocused = focused
        updatePhysicalKeyboardCapture()
    }

    fun canCapturePhysicalKey(scanCode: Int, keyCode: Int): Boolean =
        scanCode in physicalKeyboardScanCodes || keyCode in physicalKeyboardKeyCodes

    fun emitPhysicalKey(deviceId: Int, scanCode: Int, keyCode: Int, isDown: Boolean): Boolean {
        val sink = eventSink ?: return false
        sink.success(
            mapOf(
                "kind" to "physical_key",
                "deviceId" to deviceId,
                "scanCode" to scanCode,
                "keyCode" to keyCode,
                "isDown" to isDown
            )
        )
        return true
    }

    private fun updatePhysicalKeyboardCapture() {
        RemoteKeyboardAccessibilityService.setCaptureTarget(
            this,
            physicalKeyboardFocused && eventSink != null &&
                (physicalKeyboardScanCodes.isNotEmpty() || physicalKeyboardKeyCodes.isNotEmpty())
        )
    }

    fun emitSurfaceChanged(surfaceHandleId: Long) {
        val sink = eventSink
        if (sink == null) {
            pendingSurfaceHandleId = surfaceHandleId
            return
        }
        sink.success(
            mapOf(
                "kind" to "surface_changed",
                "surfaceHandleId" to surfaceHandleId
            )
        )
    }

    fun handleCapturedPointerEvent(event: MotionEvent): Boolean {
        val sink = eventSink ?: return false
        when (event.actionMasked) {
            MotionEvent.ACTION_CANCEL -> releaseCapturedMouseButtons()
            MotionEvent.ACTION_MOVE, MotionEvent.ACTION_HOVER_MOVE -> {
                var dx = event.x
                var dy = event.y
                if (dx == 0f && dy == 0f) {
                    dx = event.getAxisValue(MotionEvent.AXIS_RELATIVE_X)
                    dy = event.getAxisValue(MotionEvent.AXIS_RELATIVE_Y)
                }
                if (dx != 0f || dy != 0f) {
                    sink.success(
                        mapOf(
                            "kind" to "pointer_delta",
                            "dx" to dx.toDouble(),
                            "dy" to dy.toDouble()
                        )
                    )
                }
                emitButtonDiff(event.buttonState)
            }
            MotionEvent.ACTION_BUTTON_PRESS -> {
                val state = event.buttonState or event.actionButton
                emitButtonDiff(state)
            }
            MotionEvent.ACTION_BUTTON_RELEASE -> {
                val state = event.buttonState and event.actionButton.inv()
                emitButtonDiff(state)
            }
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP -> {
                emitButtonDiff(event.buttonState)
            }
            MotionEvent.ACTION_SCROLL -> {
                val v = event.getAxisValue(MotionEvent.AXIS_VSCROLL).toDouble() * 120.0
                val h = event.getAxisValue(MotionEvent.AXIS_HSCROLL).toDouble() * 120.0
                if (v != 0.0 || h != 0.0) {
                    sink.success(
                        mapOf(
                            "kind" to "pointer_wheel",
                            "dx" to h,
                            "dy" to v
                        )
                    )
                }
            }
        }
        return true
    }

    fun releaseCapturedMouseButtons() {
        emitButtonDiff(0)
    }

    fun emitPointerCapture(active: Boolean) {
        if (!active) releaseCapturedMouseButtons()
        eventSink?.success(mapOf("kind" to "pointer_capture", "active" to active))
    }

    private fun emitButtonDiff(newState: Int) {
        val sink = eventSink ?: return
        val diff = newState xor lastMouseButtons
        if (diff == 0) return

        fun checkBtn(androidMask: Int, osmButton: Int) {
            if ((diff and androidMask) != 0) {
                val isDown = (newState and androidMask) != 0
                sink.success(
                    mapOf(
                        "kind" to "pointer_button",
                        "button" to osmButton,
                        "isDown" to isDown
                    )
                )
            }
        }

        // InputMouseButton ids: 1 left, 2 middle, 3 right.
        checkBtn(MotionEvent.BUTTON_PRIMARY, 1)
        checkBtn(MotionEvent.BUTTON_SECONDARY, 3)
        checkBtn(MotionEvent.BUTTON_TERTIARY, 2)
        checkBtn(MotionEvent.BUTTON_BACK, 4)
        checkBtn(MotionEvent.BUTTON_FORWARD, 5)
        lastMouseButtons = newState
    }

    fun handleGamepadKeyEvent(event: KeyEvent): Boolean {
        if (eventSink == null) return false
        val source = event.source
        val isGamepad = (source and InputDevice.SOURCE_GAMEPAD) == InputDevice.SOURCE_GAMEPAD
        val isJoystick = (source and InputDevice.SOURCE_JOYSTICK) == InputDevice.SOURCE_JOYSTICK
        val isStandaloneDpad = (source and InputDevice.SOURCE_DPAD) == InputDevice.SOURCE_DPAD &&
            (source and InputDevice.SOURCE_KEYBOARD) != InputDevice.SOURCE_KEYBOARD
        if (!isGamepad && !isJoystick && !isStandaloneDpad) {
            return false
        }
        val bit = when (event.keyCode) {
            KeyEvent.KEYCODE_DPAD_UP -> 0x0001
            KeyEvent.KEYCODE_DPAD_DOWN -> 0x0002
            KeyEvent.KEYCODE_DPAD_LEFT -> 0x0004
            KeyEvent.KEYCODE_DPAD_RIGHT -> 0x0008
            KeyEvent.KEYCODE_BUTTON_START -> 0x0010
            KeyEvent.KEYCODE_BUTTON_SELECT -> 0x0020
            KeyEvent.KEYCODE_BUTTON_THUMBL -> 0x0040
            KeyEvent.KEYCODE_BUTTON_THUMBR -> 0x0080
            KeyEvent.KEYCODE_BUTTON_L1 -> 0x0100
            KeyEvent.KEYCODE_BUTTON_R1 -> 0x0200
            KeyEvent.KEYCODE_BUTTON_A -> 0x1000
            KeyEvent.KEYCODE_BUTTON_B -> 0x2000
            KeyEvent.KEYCODE_BUTTON_X -> 0x4000
            KeyEvent.KEYCODE_BUTTON_Y -> 0x8000
            else -> return false
        }
        if (event.repeatCount > 0) return true
        if (event.action != KeyEvent.ACTION_DOWN && event.deviceId != gamepadDeviceId) return true

        selectGamepad(event.deviceId)
        gamepadKeyMask = if (event.action == KeyEvent.ACTION_DOWN) {
            gamepadKeyMask or bit
        } else {
            gamepadKeyMask and bit.inv()
        }
        emitGamepadState()
        return true
    }

    fun handleGamepadMotionEvent(event: MotionEvent): Boolean {
        if (eventSink == null ||
            (event.source and InputDevice.SOURCE_JOYSTICK) != InputDevice.SOURCE_JOYSTICK ||
            event.action != MotionEvent.ACTION_MOVE) {
            return false
        }
        fun normStick(v: Float): Int {
            val clean = if (abs(v) < 0.08f) 0f else v.coerceIn(-1f, 1f)
            return (clean * 32767f).roundToInt()
        }

        selectGamepad(event.deviceId)
        lastLx = normStick(event.getAxisValue(MotionEvent.AXIS_X))
        lastLy = normStick(event.getAxisValue(MotionEvent.AXIS_Y))
        lastRx = normStick(event.getAxisValue(MotionEvent.AXIS_Z))
        lastRy = normStick(event.getAxisValue(MotionEvent.AXIS_RZ))
        lastLt = (event.getAxisValue(MotionEvent.AXIS_LTRIGGER).coerceIn(0f, 1f) * 255f).roundToInt()
        lastRt = (event.getAxisValue(MotionEvent.AXIS_RTRIGGER).coerceIn(0f, 1f) * 255f).roundToInt()

        val hatX = event.getAxisValue(MotionEvent.AXIS_HAT_X)
        val hatY = event.getAxisValue(MotionEvent.AXIS_HAT_Y)
        gamepadHatMask = 0
        if (hatY < -0.5f) gamepadHatMask = gamepadHatMask or 0x0001
        if (hatY > 0.5f) gamepadHatMask = gamepadHatMask or 0x0002
        if (hatX < -0.5f) gamepadHatMask = gamepadHatMask or 0x0004
        if (hatX > 0.5f) gamepadHatMask = gamepadHatMask or 0x0008

        emitGamepadState()
        return true
    }

    override fun onInputDeviceAdded(deviceId: Int) = Unit
    override fun onInputDeviceChanged(deviceId: Int) = Unit
    override fun onInputDeviceRemoved(deviceId: Int) {
        if (deviceId != gamepadDeviceId) return
        selectGamepad(null)
        emitGamepadState()
    }

    fun neutralizeGamepad() {
        if (gamepadDeviceId == null) return
        resetGamepadState()
        emitGamepadState()
    }

    private fun selectGamepad(deviceId: Int?) {
        if (deviceId == gamepadDeviceId) return
        resetGamepadState()
        gamepadDeviceId = deviceId
    }

    private fun resetGamepadState() {
        setGamepadRumble(0, 0)
        gamepadKeyMask = 0
        gamepadHatMask = 0
        lastLx = 0
        lastLy = 0
        lastRx = 0
        lastRy = 0
        lastLt = 0
        lastRt = 0
    }

    private fun emitGamepadState() {
        eventSink?.success(
            mapOf(
                "kind" to "gamepad",
                "controllerIndex" to 0,
                "connected" to if (gamepadDeviceId == null) 0 else 1,
                "buttonsMask" to (gamepadKeyMask or gamepadHatMask),
                "leftTrigger" to lastLt,
                "rightTrigger" to lastRt,
                "leftThumbX" to lastLx,
                "leftThumbY" to lastLy,
                "rightThumbX" to lastRx,
                "rightThumbY" to lastRy
            )
        )
    }

    @Suppress("DEPRECATION")
    fun setGamepadRumble(left: Int, right: Int) {
        val device = InputDevice.getDevice(gamepadDeviceId ?: return) ?: return
        val strength = maxOf(left, right)
        // Host refreshes sustained effects, and a lost stop packet expires locally.
        fun effect(vibrator: Vibrator, level: Int) = VibrationEffect.createOneShot(
            600,
            if (vibrator.hasAmplitudeControl()) level else VibrationEffect.DEFAULT_AMPLITUDE,
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val manager = device.vibratorManager
            val ids = manager.vibratorIds
            if (ids.isEmpty()) return
            if (strength == 0) {
                manager.cancel()
            } else if (ids.size == 1) {
                manager.vibrate(CombinedVibration.createParallel(effect(manager.getVibrator(ids[0]), strength)))
            } else {
                val vibration = CombinedVibration.startParallel()
                if (left > 0) vibration.addVibrator(ids[0], effect(manager.getVibrator(ids[0]), left))
                if (right > 0) vibration.addVibrator(ids[1], effect(manager.getVibrator(ids[1]), right))
                manager.vibrate(vibration.combine())
            }
        } else {
            val vibrator = device.vibrator
            if (!vibrator.hasVibrator()) return
            if (strength == 0) vibrator.cancel() else vibrator.vibrate(effect(vibrator, strength))
        }
    }
}
