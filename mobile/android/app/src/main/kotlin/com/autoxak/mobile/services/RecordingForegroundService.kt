package com.autoxak.mobile.services

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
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
                val sessionId = intent.getStringExtra(EXTRA_SESSION_ID)
                if (sessionId.isNullOrBlank()) {
                    if (sensorCollector == null) stopSelf()
                    return if (sensorCollector == null) START_NOT_STICKY else START_STICKY
                }
                startRecording(sessionId)
            }
            ACTION_STOP -> {
                stopRecording()
                stopSelf()
            }
        }

        // Restart if killed by system (while recording)
        return if (sensorCollector != null) START_STICKY else START_NOT_STICKY
    }

    private fun startRecording(sessionId: String) {
        if (sensorCollector != null) {
            Log.d(TAG, "Already recording, ignoring start request")
            return
        }

        Log.d(TAG, "Starting sensor collection for session: $sessionId")

        // Start foreground notification (required)
        startForeground(NOTIFICATION_ID, buildNotification("Запись сенсоров...", "Идёт сбор данных"))

        // Acquire partial wake lock (CPU on, screen may be off)
        val powerManager = getSystemService(POWER_SERVICE) as PowerManager
        wakeLock = powerManager.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "autoxak::RecordingWakeLock"
        ).apply {
            acquire()
            Log.d(TAG, "Wake lock acquired")
        }

        // Start sensor collection (owned by this service)
        sensorCollector = SensorCollector(this, sessionId) { event ->
            // Dispatch event to Dart via EventChannel on main thread
            sendEventToDart(event)
        }
        sensorCollector!!.start()
        isServiceRecording = true
    }

    private fun stopRecording() {
        Log.d(TAG, "Stopping sensor collection")
        isServiceRecording = false

        sensorCollector?.stop()
        sensorCollector = null

        wakeLock?.release()
        wakeLock = null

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

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        Log.d(TAG, "Service destroyed")
        stopRecording()
        super.onDestroy()
    }

    companion object {
        const val ACTION_START = "com.autoxak.mobile.START_RECORDING"
        const val ACTION_STOP = "com.autoxak.mobile.STOP_RECORDING"
        const val EXTRA_SESSION_ID = "session_id"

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

        fun startService(context: Context, sessionId: String) {
            val intent = Intent(context, RecordingForegroundService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_SESSION_ID, sessionId)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                ContextCompat.startForegroundService(context, intent)
            } else {
                context.startService(intent)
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
