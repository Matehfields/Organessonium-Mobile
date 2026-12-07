package com.matehfields.organessonium

import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager

internal class BugReportShake(
    private val sensors: SensorManager,
    private val onShake: () -> Unit
) : SensorEventListener {
    private val sequence = BugReportShakeSequence()
    private var aboveThreshold = false

    fun start() {
        val accelerometer = sensors.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) ?: return
        sensors.registerListener(this, accelerometer, SensorManager.SENSOR_DELAY_GAME)
    }

    fun stop() {
        sensors.unregisterListener(this)
        sequence.reset()
        aboveThreshold = false
    }

    override fun onSensorChanged(event: SensorEvent) {
        val (x, y, z) = event.values
        val limit = 2 * SensorManager.GRAVITY_EARTH
        val strong = x * x + y * y + z * z >= limit * limit
        val peak = strong && !aboveThreshold
        aboveThreshold = strong
        if (peak && sequence.addPeak(event.timestamp)) onShake()
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
}

internal class BugReportShakeSequence {
    private var previousPeak = 0L
    private var lastShake = 0L
    private var peakCount = 0

    fun addPeak(now: Long): Boolean {
        if (lastShake != 0L && now - lastShake < 2_000_000_000L) return false
        if (previousPeak != 0L) {
            val gap = now - previousPeak
            if (gap < 110_000_000L) return false
            if (gap > 750_000_000L) reset()
        }
        previousPeak = now
        if (++peakCount < 10) return false
        lastShake = now
        reset()
        return true
    }

    fun reset() {
        previousPeak = 0L
        peakCount = 0
    }
}
