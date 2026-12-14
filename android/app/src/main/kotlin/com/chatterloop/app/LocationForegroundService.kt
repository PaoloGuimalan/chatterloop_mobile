package com.chatterloop.app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel

/** Holds Android's location foreground service while Flutter watches positions. */
class LocationForegroundService : Service() {
    private var session = 0

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val requested = intent?.getIntExtra(EXTRA_SESSION, 0) ?: 0
        if (intent?.action == ACTION_STOP) {
            if (requested == session && requested == activeSession) {
                events?.success(false)
                stopSelf()
            }
            return START_NOT_STICKY
        }
        session = requested
        try {
            ServiceCompat.startForeground(
                this, NOTIFICATION_ID, notification(),
                ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION,
            )
            running = this
            if (session == activeSession && events != null) {
                events?.success(true)
            } else {
                stopSelf(startId)
            }
        } catch (error: RuntimeException) {
            if (session == activeSession) events?.error("location_service", error.message, null)
            stopSelf(startId)
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        if (running === this) running = null
        if (session == activeSession) events?.success(false)
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }

    private fun notification(): android.app.Notification {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Location", NotificationManager.IMPORTANCE_LOW),
            )
        }
        val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), pendingFlags)
        val stop = PendingIntent.getService(this, session,
            Intent(this, LocationForegroundService::class.java)
                .setAction(ACTION_STOP).putExtra(EXTRA_SESSION, session), pendingFlags)
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_chatterloop)
            .setContentTitle("Location is enabled")
            .setContentText("Chatterloop is updating your location in the background.")
            .setContentIntent(open)
            .setOngoing(true)
            .setShowWhen(false)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .addAction(0, "Stop location", stop)
            .build()
    }

    companion object {
        private const val CHANNEL_ID = "chatterloop_location"
        private const val NOTIFICATION_ID = 54731
        private const val ACTION_STOP = "com.chatterloop.app.STOP_LOCATION"
        private const val EXTRA_SESSION = "session"
        private var events: EventChannel.EventSink? = null
        private var activeSession = 0
        private var running: LocationForegroundService? = null

        fun register(context: Context, messenger: BinaryMessenger) {
            EventChannel(messenger, "chatterloop/background_location").setStreamHandler(
                object : EventChannel.StreamHandler {
                    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
                        events = sink
                        val intent = Intent(context, LocationForegroundService::class.java)
                            .putExtra(EXTRA_SESSION, ++activeSession)
                        try {
                            ContextCompat.startForegroundService(context, intent)
                        } catch (error: RuntimeException) {
                            sink.error("location_service", error.message, null)
                        }
                    }

                    override fun onCancel(arguments: Any?) {
                        events = null
                        running?.stopSelf()
                    }
                },
            )
        }
    }
}
