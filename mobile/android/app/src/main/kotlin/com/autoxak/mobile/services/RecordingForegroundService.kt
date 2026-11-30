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
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onCreate() {
        super.onCreate()
        Log.d(TAG, "Service created")
        setupNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        Log.d(TAG, "Service started with intent action: ${intent?.action}")

        when (intent?.action) {
            ACTION_START -> {
                val sessionId = intent.getStringExtra(EXTRA_SESSION_ID) ?: ""
                startRecording(sessionId)
            }
            ACTION_STOP -> {
                stopRecording()
                stopSelf()
            }
        }

        // Restart if killed by system (while recording)
        return START_STICKY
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
        // Dispatch on main thread to reach EventChannel
        mainHandler.post {
            eventSink?.success(event)
        }
        Log.d(TAG, "Sensor event dispatched: ${event.keys}")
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

        fun setEventSink(sink: EventChannel.EventSink?) {
            eventSink = sink
            Log.d("RecordingService", "Event sink set to ${if (sink != null) "active" else "null"}")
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
