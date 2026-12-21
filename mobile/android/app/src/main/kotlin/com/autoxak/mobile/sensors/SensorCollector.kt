package com.autoxak.mobile.sensors

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.SystemClock
import android.os.Looper
import android.util.Log
import kotlin.math.PI

/**
 * SensorCollector: 50 Hz IMU + 1 Hz GPS aggregation
 * - Accelerometer: m/s² including gravity
 * - Gyroscope: rad/s converted to deg/s (multiply by 180/π)
 * - GPS: 1 Hz nominal, WGS84 lat/lon
 * - Timestamps: monotonic high-resolution (Android SystemClock.elapsedRealtimeNanos)
 */
class SensorCollector(
    private val context: Context,
    private val sessionId: String,
    private val onEventBatch: (Map<String, Any>) -> Unit
) : SensorEventListener, LocationListener {

    private val TAG = "SensorCollector"
    private val sensorManager = context.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private val locationManager = context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
    private val handler = Handler(Looper.getMainLooper())

    // Sensor listeners
    private val accelerometer = sensorManager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
    private val gyroscope = sensorManager.getDefaultSensor(Sensor.TYPE_GYROSCOPE)

    // Buffer for batching (flush every 10-15 sec or 500 points)
    private val gpsBuffer = mutableListOf<Map<String, Any?>>()
    private val motionBuffer = mutableListOf<Map<String, Any?>>()
    private val telemetryBuffer = mutableListOf<Map<String, Any?>>()

    private var tripStartRealtimeNanos = 0L
    private var previousAccelerometerNanos: Long? = null
    private var latestGyroscope: DoubleArray? = null
    private var tripStartWallClockMs = System.currentTimeMillis()
    private var lastFlushMs = System.currentTimeMillis()
    private var lastGpsUpdateMs = 0L
    private val GPS_INTERVAL_MS = 1000  // 1 Hz nominal

    private var isRecording = false

    fun start() {
        if (isRecording) {
            Log.d(TAG, "Already recording")
            return
        }
        tripStartRealtimeNanos = SystemClock.elapsedRealtimeNanos()
        tripStartWallClockMs = System.currentTimeMillis()
        previousAccelerometerNanos = null
        latestGyroscope = null
        lastGpsUpdateMs = 0L
        lastFlushMs = tripStartWallClockMs
        isRecording = true

        Log.d(TAG, "Starting sensor collection at 50 Hz (IMU) + 1 Hz (GPS)")

        // IMU: 50 Hz = 20,000 µs
        sensorManager.registerListener(this, accelerometer, 20_000, handler)
        sensorManager.registerListener(this, gyroscope, 20_000, handler)

        // GPS: request updates every 1000 ms
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                locationManager.requestLocationUpdates(
                    LocationManager.GPS_PROVIDER,
                    1000,  // minTime (ms)
                    1f,    // minDistance (m)
                    this,
                    Looper.getMainLooper()
                )
            } else {
                @Suppress("MissingPermission")
                locationManager.requestLocationUpdates(
                    LocationManager.GPS_PROVIDER,
                    1000,
                    1f,
                    this
                )
            }
        } catch (e: SecurityException) {
            Log.e(TAG, "GPS permission not granted: ${e.message}")
        }

        // Periodic flush every 10 seconds
        schedulePeriodicFlush()
    }

    fun stop() {
        if (!isRecording) return
        isRecording = false

        Log.d(TAG, "Stopping sensor collection")

        sensorManager.unregisterListener(this, accelerometer)
        sensorManager.unregisterListener(this, gyroscope)

        try {
            @Suppress("MissingPermission")
            locationManager.removeUpdates(this)
        } catch (e: Exception) {
            Log.e(TAG, "Error removing GPS updates: ${e.message}")
        }

        handler.removeCallbacksAndMessages(null)

        // Final flush
        flush(isFinal = true)
    }

    override fun onSensorChanged(event: SensorEvent) {
        if (!isRecording) return

        if (event.timestamp < tripStartRealtimeNanos) return
        val elapsedMs = (event.timestamp - tripStartRealtimeNanos) / 1_000_000.0
        val wallClockMs = tripStartWallClockMs + elapsedMs.toLong()

        when (event.sensor.type) {
            Sensor.TYPE_ACCELEROMETER -> {
                // m/s² including gravity
                val ax = event.values[0]
                val ay = event.values[1]
                val az = event.values[2]

                val previous = previousAccelerometerNanos
                if (previous != null && event.timestamp <= previous) return
                val intervalMs = previous?.let { (event.timestamp - it) / 1_000_000.0 }
                previousAccelerometerNanos = event.timestamp
                val gyro = latestGyroscope
                val motionPoint = mapOf(
                    "timestamp_ms" to wallClockMs,
                    "event_timestamp_ms" to elapsedMs,
                    "ax" to ax,
                    "ay" to ay,
                    "az" to az,
                    "acceleration_includes_gravity" to true,
                    "interval_ms" to intervalMs,
                    "gx" to gyro?.get(0),
                    "gy" to gyro?.get(1),
                    "gz" to gyro?.get(2)
                )
                motionBuffer.add(motionPoint)
            }

            Sensor.TYPE_GYROSCOPE -> {
                // rad/s -> deg/s (multiply by 180/π ≈ 57.2958)
                val rad2deg = 180.0 / PI
                val gx = event.values[0] * rad2deg
                val gy = event.values[1] * rad2deg
                val gz = event.values[2] * rad2deg

                latestGyroscope = doubleArrayOf(gx, gy, gz)
            }
        }

        // Check if should flush
        val now = System.currentTimeMillis()
        if (motionBuffer.size + gpsBuffer.size >= 500 || (now - lastFlushMs > 10000)) {
            flush()
        }
    }

    override fun onLocationChanged(location: Location) {
        if (!isRecording) return

        if (location.elapsedRealtimeNanos < tripStartRealtimeNanos) return
        val now = location.time
        if (now - lastGpsUpdateMs < GPS_INTERVAL_MS) return  // Rate limit to 1 Hz
        lastGpsUpdateMs = now

        val gpsPoint = mapOf<String, Any?>(
            "timestamp_ms" to now,
            "latitude" to location.latitude,
            "longitude" to location.longitude,
            "speed_mps" to if (location.hasSpeed()) location.speed else null,
            "accuracy_m" to if (location.hasAccuracy()) location.accuracy else null,
            "speed_source" to if (location.hasSpeed()) "gps" else "missing",
            "altitude_m" to if (location.hasAltitude()) location.altitude else null,
            "altitude_accuracy_m" to if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && location.hasVerticalAccuracy()) location.verticalAccuracyMeters else null,
            "heading_deg" to if (location.hasBearing()) location.bearing else null,
            "speed_accuracy_mps" to if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && location.hasSpeedAccuracy()) location.speedAccuracyMetersPerSecond else null
        )
        gpsBuffer.add(gpsPoint)

        if (gpsBuffer.size + motionBuffer.size >= 500) {
            flush()
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    override fun onProviderEnabled(provider: String) {
        Log.d(TAG, "Provider enabled: $provider")
    }

    override fun onProviderDisabled(provider: String) {
        Log.d(TAG, "Provider disabled: $provider")
    }

    @Deprecated("Deprecated in Android 11, use onLocationChanged only")
    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}

    private fun flush(isFinal: Boolean = false) {
        if (!isFinal && gpsBuffer.isEmpty() && motionBuffer.isEmpty()) return

        Log.d(TAG, "Flushing: ${gpsBuffer.size} GPS, ${motionBuffer.size} motion")

        val event = mapOf(
            "gps" to gpsBuffer.toList(),
            "motion" to motionBuffer.toList(),
            "telemetry" to telemetryBuffer.toList(),
            "batchTimestampMs" to System.currentTimeMillis(),
            "session_id" to sessionId,
            "is_final" to isFinal
        )

        gpsBuffer.clear()
        motionBuffer.clear()
        telemetryBuffer.clear()
        lastFlushMs = System.currentTimeMillis()

        // Registration, callbacks, flushes and service lifecycle all use the main looper.
        onEventBatch(event)
    }

    private fun schedulePeriodicFlush() {
        handler.postDelayed({
            if (isRecording) {
                flush()
                schedulePeriodicFlush()
            }
        }, 10000)  // 10 seconds
    }
}
