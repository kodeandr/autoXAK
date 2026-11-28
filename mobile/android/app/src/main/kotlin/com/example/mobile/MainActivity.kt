package com.example.mobile

import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.EventChannel
import com.autoxak.mobile.services.RecordingForegroundService
import com.autoxak.mobile.sensors.SensorCollector

class MainActivity : FlutterActivity() {
    private val SENSOR_METHOD_CHANNEL = "com.autoxak.mobile/sensors"
    private val SENSOR_EVENT_CHANNEL = "com.autoxak.mobile/sensor_events"

    private var sensorCollector: SensorCollector? = null
    private var eventSink: EventChannel.EventSink? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Setup method channel for start/stop/status
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SENSOR_METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startRecording" -> {
                        startRecording()
                        result.success(null)
                    }
                    "stopRecording" -> {
                        stopRecording()
                        result.success(null)
                    }
                    "getStatus" -> {
                        val status = mapOf(
                            "isRecording" to (sensorCollector != null),
                            "timestamp" to System.currentTimeMillis()
                        )
                        result.success(status)
                    }
                    "canRequestBatteryOptimizationException" -> {
                        // Check if Doze mode is relevant (Android 6+)
                        result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.M)
                    }
                    else -> result.notImplemented()
                }
            }

        // Setup event channel for sensor events
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, SENSOR_EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })
    }

    private fun startRecording() {
        if (sensorCollector != null) return

        val sessionId = "session_${System.currentTimeMillis()}"
        RecordingForegroundService.startService(this, sessionId)

        sensorCollector = SensorCollector(this, sessionId) { event ->
            eventSink?.success(event)
        }
        sensorCollector!!.start()
    }

    private fun stopRecording() {
        sensorCollector?.stop()
        sensorCollector = null
        RecordingForegroundService.stopService(this)
    }

    override fun onDestroy() {
        stopRecording()
        super.onDestroy()
    }
}

