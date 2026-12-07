package com.matehfields.organessonium

import android.content.Context
import android.os.Build
import android.util.TypedValue
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.ViewConfiguration

// Windows defaults to three lines per notch. Use a 16 dp line in the Android UI.
private const val WheelStepDp = 3f * 16f

internal fun normalizedMouseWheel(event: MotionEvent, context: Context): MotionEvent? {
    if (event.actionMasked != MotionEvent.ACTION_SCROLL ||
        !event.isFromSource(InputDevice.SOURCE_MOUSE) ||
        event.pointerCount != 1 ||
        event.getToolType(0) != MotionEvent.TOOL_TYPE_MOUSE ||
        !KeyEvent.metaStateHasNoModifiers(event.metaState)
    ) return null

    val turns = event.getAxisValue(MotionEvent.AXIS_VSCROLL)
    if (!turns.isFinite() || turns == 0f) return null
    val engineFactor = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        ViewConfiguration.get(context).scaledVerticalScrollFactor
    } else {
        // Match the Flutter Android embedding's wheel factor on older devices.
        val value = TypedValue()
        if (context.theme.resolveAttribute(android.R.attr.listPreferredItemHeight, value, true)) {
            value.getDimension(context.resources.displayMetrics).toInt().toFloat()
        } else {
            48f
        }
    }
    if (engineFactor <= 0f) return null

    val properties = MotionEvent.PointerProperties().also { event.getPointerProperties(0, it) }
    val coords = MotionEvent.PointerCoords().also { event.getPointerCoords(0, it) }
    coords.setAxisValue(
        MotionEvent.AXIS_VSCROLL,
        turns * (WheelStepDp * context.resources.displayMetrics.density / engineFactor)
    )
    return MotionEvent.obtain(
        event.downTime, event.eventTime, event.action, 1, arrayOf(properties), arrayOf(coords),
        event.metaState, event.buttonState, event.xPrecision, event.yPrecision,
        event.deviceId, event.edgeFlags, event.source, event.flags
    )
}
