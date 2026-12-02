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

    private val tripStartRealtime = System.nanoTime() / 1_000_000  // ms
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
        isRecording = true

        Log.d(TAG, "Starting sensor collection at 50 Hz (IMU) + 1 Hz (GPS)")

        // IMU: 50 Hz = 20,000 µs
        sensorManager.registerListener(this, accelerometer, SensorManager.SENSOR_DELAY_FASTEST)
        sensorManager.registerListener(this, gyroscope, SensorManager.SENSOR_DELAY_FASTEST)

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
        flush()
    }

    override fun onSensorChanged(event: SensorEvent) {
        if (!isRecording) return

        val realtimeMs = System.nanoTime() / 1_000_000
        val wallClockMs = System.currentTimeMillis()

        when (event.sensor.type) {
            Sensor.TYPE_ACCELEROMETER -> {
                // m/s² including gravity
                val ax = event.values[0]
                val ay = event.values[1]
                val az = event.values[2]

                val motionPoint = mapOf(
                    "timestamp_ms" to wallClockMs,
                    "event_timestamp_ms" to (realtimeMs - tripStartRealtime),
                    "ax" to ax,
                    "ay" to ay,
                    "az" to az,
                    "acceleration_includes_gravity" to true,
                    "interval_ms" to 20.0  // 50 Hz nominal
                )
                motionBuffer.add(motionPoint)
            }

            Sensor.TYPE_GYROSCOPE -> {
                // rad/s -> deg/s (multiply by 180/π ≈ 57.2958)
                val rad2deg = 180.0 / PI
                val gx = event.values[0] * rad2deg
                val gy = event.values[1] * rad2deg
                val gz = event.values[2] * rad2deg

                // Merge with last acceleration if available
                if (motionBuffer.isNotEmpty()) {
                    val last = motionBuffer.last().toMutableMap()
                    last["gx"] = gx
                    last["gy"] = gy
                    last["gz"] = gz
                    motionBuffer[motionBuffer.size - 1] = last
                }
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

        val now = System.currentTimeMillis()
        if (now - lastGpsUpdateMs < GPS_INTERVAL_MS) return  // Rate limit to 1 Hz
        lastGpsUpdateMs = now

        Log.d(TAG, "GPS: ${location.latitude}, ${location.longitude}, accuracy=${location.accuracy}")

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

    private fun flush() {
        if (gpsBuffer.isEmpty() && motionBuffer.isEmpty()) return

        Log.d(TAG, "Flushing: ${gpsBuffer.size} GPS, ${motionBuffer.size} motion")

        val event = mapOf(
            "gps" to gpsBuffer.toList(),
            "motion" to motionBuffer.toList(),
            "telemetry" to telemetryBuffer.toList(),
            "batchTimestampMs" to System.currentTimeMillis()
        )

        gpsBuffer.clear()
        motionBuffer.clear()
        telemetryBuffer.clear()
        lastFlushMs = System.currentTimeMillis()

        // Dispatch on main thread for EventChannel compatibility
        handler.post {
            onEventBatch(event)
        }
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
