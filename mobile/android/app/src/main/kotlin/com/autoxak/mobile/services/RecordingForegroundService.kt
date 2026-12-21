package com.autoxak.mobile.services

import android.app.ForegroundServiceStartNotAllowedException
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.ResultReceiver
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.autoxak.mobile.sensors.SensorCollector
import io.flutter.plugin.common.EventChannel

/**
 * RecordingForegroundService: Background sensor pipeline
 * - Runs with foregroundServiceType="location"
 * - Persistent notification required (Android 8.0+)
 * - Holds PARTIAL_WAKE_LOCK to keep CPU on while screen off
 * - Owns SensorCollector; MainActivity NEVER stops it on destroy
 */
class RecordingForegroundService : Service() {

    private var sensorCollector: SensorCollector? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var recordingSessionId: String? = null
    private var isStopping = false
    private val pendingStarts = mutableListOf<ResultReceiver>()
    private val stopCallbacks = mutableListOf<() -> Unit>()
    private val TAG = "RecordingService"
    private val NOTIFICATION_ID = 1
    private val CHANNEL_ID = "com.autoxak.mobile.recording"

    override fun onCreate() {
        super.onCreate()
        Log.d(TAG, "Service created")
        setupNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        Log.d(TAG, "Service started with intent action: ${intent?.action}")

        if (intent == null && sensorCollector == null) {
            stopSelf()
            return START_NOT_STICKY
        }

        when (intent?.action) {
            ACTION_START -> {
                val receiver = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(EXTRA_START_RESULT, ResultReceiver::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra<ResultReceiver>(EXTRA_START_RESULT)
                }
                val sessionId = intent.getStringExtra(EXTRA_SESSION_ID)
                if (sessionId.isNullOrBlank()) {
                    replyStart(receiver, StartFailure("invalid_session", "sessionId required"))
                    if (sensorCollector == null) stopSelf()
                    return if (sensorCollector == null) START_NOT_STICKY else START_STICKY
                }
                startRecording(sessionId, receiver)
            }
            ACTION_STOP -> stopRecording { stopSelfResult(startId) }
        }

        // Restart if killed by system (while recording)
        return if (sensorCollector != null) START_STICKY else START_NOT_STICKY
    }

    private fun startRecording(sessionId: String, receiver: ResultReceiver?) {
        if (isStopping) {
            replyStart(receiver, StartFailure("recording_stopping", "Sensor collection is stopping"))
            stopCallbacks.add { stopSelf() }
            return
        }
        if (recordingSessionId != null) {
            if (recordingSessionId != sessionId) {
                replyStart(receiver, StartFailure("already_recording", "Another session is recording"))
            } else if (isServiceRecording) {
                replyStart(receiver, null)
            } else if (receiver != null) {
                pendingStarts.add(receiver)
            }
            return
        }

        recordingSessionId = sessionId
        if (receiver != null) pendingStarts.add(receiver)
        Log.d(TAG, "Starting sensor collection for session: $sessionId")

        var startupScheduled = false
        try {
            // Start foreground notification with an explicit location service type.
            val notification = buildNotification("Запись сенсоров...", "Идёт сбор данных")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }

            // Publish the lock before acquiring it so every failure can release it.
            val powerManager = getSystemService(POWER_SERVICE) as PowerManager
            wakeLock = powerManager.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "autoxak::RecordingWakeLock"
            )
            wakeLock!!.acquire()

            // Startup acknowledgement comes back only after worker registration succeeds.
            val collector = SensorCollector(this, sessionId) { event -> sendEventToDart(event) }
            sensorCollector = collector
            collector.start { error ->
                if (sensorCollector !== collector || isStopping) return@start
                if (error == null) {
                    isServiceRecording = true
                    completePendingStarts(null)
                } else {
                    failStart(startFailure(error))
                    stopRecording { stopSelf() }
                }
            }
            startupScheduled = true
        } catch (error: ForegroundServiceStartNotAllowedException) {
            failStart(StartFailure("foreground_start_not_allowed", error.message ?: "Foreground start not allowed"))
        } catch (error: SecurityException) {
            failStart(StartFailure("recording_permission_denied", error.message ?: "Recording permission denied"))
        } catch (error: RuntimeException) {
            failStart(StartFailure("recording_start_failed", error.message ?: "Recording startup failed"))
        } finally {
            if (!startupScheduled) stopRecording { stopSelf() }
        }
    }

    private fun failStart(failure: StartFailure) {
        Log.e(TAG, "Recording startup failed: ${failure.code}: ${failure.message}")
        completePendingStarts(failure)
        sendErrorToDart(failure)
    }

    private fun completePendingStarts(failure: StartFailure?) {
        val receivers = pendingStarts.toList()
        pendingStarts.clear()
        receivers.forEach { replyStart(it, failure) }
    }

    private fun stopRecording(onStopped: () -> Unit = {}) {
        stopCallbacks.add(onStopped)
        if (isStopping) return
        isStopping = true
        isServiceRecording = false
        recordingSessionId = null
        completePendingStarts(StartFailure("recording_start_cancelled", "Recording stopped during startup"))

        val collector = sensorCollector
        sensorCollector = null
        var stopScheduled = false
        try {
            if (collector != null) {
                collector.stop { finishStop() }
                stopScheduled = true
            }
        } catch (error: RuntimeException) {
            Log.e(TAG, "Error stopping sensor collection", error)
        } finally {
            if (!stopScheduled) finishStop()
        }
    }

    private fun finishStop() {
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (error: RuntimeException) {
            Log.e(TAG, "Error releasing wake lock", error)
        } finally {
            wakeLock = null
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    stopForeground(STOP_FOREGROUND_REMOVE)
                } else {
                    @Suppress("DEPRECATION")
                    stopForeground(true)
                }
            } catch (error: RuntimeException) {
                Log.e(TAG, "Error removing foreground notification", error)
            } finally {
                isStopping = false
                val callbacks = stopCallbacks.toList()
                stopCallbacks.clear()
                callbacks.forEach { it() }
            }
        }
        Log.d(TAG, "Sensor collection stopped")
    }

    private fun setupNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Запись сенсоров",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Запись данных сенсоров в фоне"
                enableVibration(false)
            }
            val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
            manager.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(title: String, text: String): Notification {
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setOngoing(true)
            .build()
    }

    private fun sendEventToDart(event: Map<String, Any>) {
        if (pendingBatches.size == MAX_PENDING_BATCHES) {
            pendingBatches.removeFirst()
            Log.w(TAG, "Pending sensor queue full; oldest batch evicted")
        }
        pendingBatches.addLast(event)
        drainPendingBatches()
    }

    private fun sendErrorToDart(failure: StartFailure) {
        try {
            eventSink?.error(failure.code, failure.message, null)
        } catch (error: RuntimeException) {
            eventSink = null
            Log.w(TAG, "Event sink detached while reporting recording failure")
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        Log.d(TAG, "Service destroyed")
        stopRecording()
        super.onDestroy()
    }

    class StartFailure(val code: String, override val message: String) : RuntimeException(message)

    companion object {
        const val ACTION_START = "com.autoxak.mobile.START_RECORDING"
        const val ACTION_STOP = "com.autoxak.mobile.STOP_RECORDING"
        const val EXTRA_SESSION_ID = "session_id"
        private const val EXTRA_START_RESULT = "start_result"
        private const val START_OK = 0
        private const val START_FAILED = 1

        @Volatile private var isServiceRecording = false
        private var eventSink: EventChannel.EventSink? = null
        private val mainHandler = Handler(Looper.getMainLooper())
        // Process-local, bounded backlog survives Activity/service recreation, not process death.
        private const val MAX_PENDING_BATCHES = 64
        private val pendingBatches = java.util.ArrayDeque<Map<String, Any>>()

        fun setEventSink(sink: EventChannel.EventSink?) {
            if (Looper.myLooper() != Looper.getMainLooper()) {
                mainHandler.post { setEventSink(sink) }
                return
            }
            eventSink = sink
            drainPendingBatches()
        }

        private fun drainPendingBatches() {
            val sink = eventSink ?: return
            while (pendingBatches.isNotEmpty()) {
                try {
                    sink.success(pendingBatches.first())
                    pendingBatches.removeFirst()
                } catch (error: RuntimeException) {
                    eventSink = null
                    Log.w("RecordingService", "Event sink detached; retaining pending batches")
                    return
                }
            }
        }

        /** True only while the service is actively collecting sensor data. */
        fun isRecording(): Boolean = isServiceRecording

        private fun startFailure(error: Throwable): StartFailure {
            val code = if (error is SecurityException) "recording_permission_denied" else "sensor_start_failed"
            return StartFailure(code, error.message ?: "Sensor collection startup failed")
        }

        private fun replyStart(receiver: ResultReceiver?, failure: StartFailure?) {
            val data = failure?.let {
                Bundle().apply {
                    putString("code", it.code)
                    putString("message", it.message)
                }
            }
            receiver?.send(if (failure == null) START_OK else START_FAILED, data)
        }

        fun startService(context: Context, sessionId: String, onStarted: (StartFailure?) -> Unit) {
            val receiver = object : ResultReceiver(mainHandler) {
                override fun onReceiveResult(resultCode: Int, resultData: Bundle?) {
                    onStarted(if (resultCode == START_OK) null else StartFailure(
                        resultData?.getString("code") ?: "recording_start_failed",
                        resultData?.getString("message") ?: "Recording startup failed"
                    ))
                }
            }
            val intent = Intent(context, RecordingForegroundService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_SESSION_ID, sessionId)
                putExtra(EXTRA_START_RESULT, receiver)
            }
            try {
                val component = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    ContextCompat.startForegroundService(context, intent)
                } else {
                    context.startService(intent)
                }
                checkNotNull(component) { "Recording service unavailable" }
            } catch (error: ForegroundServiceStartNotAllowedException) {
                replyStart(receiver, StartFailure("foreground_start_not_allowed", error.message ?: "Foreground start not allowed"))
            } catch (error: SecurityException) {
                replyStart(receiver, StartFailure("recording_permission_denied", error.message ?: "Recording permission denied"))
            } catch (error: RuntimeException) {
                replyStart(receiver, StartFailure("recording_start_failed", error.message ?: "Recording startup failed"))
            }
        }

        fun stopService(context: Context) {
            val intent = Intent(context, RecordingForegroundService::class.java).apply {
                action = ACTION_STOP
            }
            context.startService(intent)
        }
    }
}
