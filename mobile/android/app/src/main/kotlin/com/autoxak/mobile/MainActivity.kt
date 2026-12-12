package com.autoxak.mobile

import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.EventChannel
import com.autoxak.mobile.services.RecordingForegroundService

class MainActivity : FlutterActivity() {
    private val SENSOR_METHOD_CHANNEL = "com.autoxak.mobile/sensors"
    private val SENSOR_EVENT_CHANNEL = "com.autoxak.mobile/sensor_events"

    private var eventSink: EventChannel.EventSink? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Setup method channel for start/stop/status
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SENSOR_METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startRecording" -> {
                        // Accept RFC4122 UUID sessionId from Dart
                        val sessionId = call.argument<String>("sessionId")
                            ?: throw IllegalArgumentException("sessionId required")
                        startRecording(sessionId)
                        result.success(null)
                    }
                    "stopRecording" -> {
                        stopRecording()
                        result.success(null)
                    }
                    "getStatus" -> {
                        val status = mapOf(
                            "isRecording" to RecordingForegroundService.isRecording(),
                            "timestamp" to System.currentTimeMillis()
                        )
                        result.success(status)
                    }
                    "canRequestBatteryOptimizationException" -> {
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
                    RecordingForegroundService.setEventSink(events)
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                    RecordingForegroundService.setEventSink(null)
                }
            })
    }

    private fun startRecording(sessionId: String) {
        RecordingForegroundService.startService(this, sessionId)
    }

    private fun stopRecording() {
        RecordingForegroundService.stopService(this)
    }

    override fun onDestroy() {
        // IMPORTANT: Never stop recording when activity is destroyed.
        // The foreground service continues independently.
        super.onDestroy()
    }
}
