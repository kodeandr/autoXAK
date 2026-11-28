package com.autoxak.mobile.services

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.autoxak.mobile.sensors.SensorCollector

/**
 * RecordingForegroundService: Background sensor pipeline
 * - Runs with foregroundServiceType="location"
 * - Persistent notification required (Android 8.0+)
 * - Holds PARTIAL_WAKE_LOCK to keep CPU on while screen off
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

        // Start sensor collection
        sensorCollector = SensorCollector(this, sessionId) { event ->
            // Callback when sensor event batch is ready
            // Send to Dart via event channel
            sendEventToDart(event)
        }
        sensorCollector!!.start()
    }

    private fun stopRecording() {
        Log.d(TAG, "Stopping sensor collection")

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
        // Event is sent via EventChannel in MainActivity
        // This is called from sensor listener, EventChannel will relay it
        Log.d(TAG, "Sensor event: ${event.keys}")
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
