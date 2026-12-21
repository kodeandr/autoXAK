package com.autoxak.mobile

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import android.os.PowerManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.EventChannel
import com.autoxak.mobile.services.RecordingForegroundService

class MainActivity : FlutterActivity() {
    private val SENSOR_METHOD_CHANNEL = "com.autoxak.mobile/sensors"
    private val SENSOR_EVENT_CHANNEL = "com.autoxak.mobile/sensor_events"

    private var eventSink: EventChannel.EventSink? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Setup method channel for start/stop/status
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SENSOR_METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startRecording" -> {
                        // Accept RFC4122 UUID sessionId from Dart
                        val sessionId = call.argument<String>("sessionId")
                        if (sessionId.isNullOrBlank()) {
                            result.error("invalid_session", "sessionId required", null)
                            return@setMethodCallHandler
                        }
                        startRecording(sessionId, result)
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
                    "getAndroidSdkVersion" -> result.success(Build.VERSION.SDK_INT)
                    "canRequestBatteryOptimizationException" -> {
                        result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.M)
                    }
                    "isIgnoringBatteryOptimizations" -> {
                        val manager = getSystemService(POWER_SERVICE) as PowerManager
                        result.success(Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
                            manager.isIgnoringBatteryOptimizations(packageName))
                    }
                    "requestIgnoreBatteryOptimizations" -> {
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                                try {
                                    startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                                        Uri.parse("package:$packageName")))
                                } catch (error: ActivityNotFoundException) {
                                    startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                                }
                            }
                            result.success(null)
                        } catch (error: Exception) {
                            result.error("battery_settings_unavailable", "Не удалось открыть настройки батареи", null)
                        }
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

    private fun startRecording(sessionId: String, result: MethodChannel.Result) {
        RecordingForegroundService.startService(this, sessionId) { failure ->
            if (failure == null) {
                result.success(null)
            } else {
                result.error(failure.code, failure.message, null)
            }
        }
    }

    private fun stopRecording() {
        RecordingForegroundService.stopService(this)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        // Detach the dead engine without stopping the independently owned recording.
        eventSink = null
        RecordingForegroundService.setEventSink(null)
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
