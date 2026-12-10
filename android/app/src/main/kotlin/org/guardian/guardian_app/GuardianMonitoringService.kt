package org.guardian.guardian_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat

/**
 * Foreground-service foundation only. It keeps an accelerometer subscription
 * alive while running; it does not yet run Guardian fall classification or
 * SOS escalation in the background. The persistent notification discloses this.
 */
class GuardianMonitoringService : Service(), SensorEventListener {
    private lateinit var sensorManager: SensorManager
    private var accelerometer: Sensor? = null
    private var sampleCount = 0L
    private var lastNotificationAt = 0L

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
        sensorManager = getSystemService(SENSOR_SERVICE) as SensorManager
        accelerometer = sensorManager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopMonitoring()
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_START, null -> startMonitoring()
            else -> return START_NOT_STICKY
        }
        return START_STICKY
    }

    private fun startMonitoring() {
        startForeground(NOTIFICATION_ID, buildNotification())
        val sensor = accelerometer
        if (sensor == null) {
            updateNotification("No accelerometer is available on this device.")
            return
        }
        sensorManager.unregisterListener(this)
        sensorManager.registerListener(this, sensor, SensorManager.SENSOR_DELAY_GAME)
        updateNotification("Sensor service active. Fall detection still requires Guardian to remain open.")
    }

    private fun stopMonitoring() {
        if (::sensorManager.isInitialized) sensorManager.unregisterListener(this)
    }

    override fun onSensorChanged(event: SensorEvent?) {
        if (event?.sensor?.type != Sensor.TYPE_ACCELEROMETER) return
        sampleCount++
        val now = System.currentTimeMillis()
        if (now - lastNotificationAt >= NOTIFICATION_UPDATE_INTERVAL_MS) {
            lastNotificationAt = now
            updateNotification("Sensor service active ($sampleCount samples). Background fall classification is not enabled yet.")
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit

    override fun onDestroy() {
        stopMonitoring()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun buildNotification(text: String = NOTIFICATION_TEXT): Notification =
        NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
            .setContentTitle("Guardian sensor service")
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setOngoing(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .build()

    private fun updateNotification(text: String) {
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(NOTIFICATION_ID, buildNotification(text))
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(CHANNEL_ID, "Guardian sensor monitoring", NotificationManager.IMPORTANCE_LOW)
            channel.description = "Persistent status for Guardian foreground sensor service."
            channel.setShowBadge(false)
            (getSystemService(NOTIFICATION_SERVICE) as NotificationManager).createNotificationChannel(channel)
        }
    }

    companion object {
        const val ACTION_START = "org.guardian.guardian_app.MONITORING_START"
        const val ACTION_STOP = "org.guardian.guardian_app.MONITORING_STOP"
        private const val CHANNEL_ID = "guardian_sensor_monitoring"
        private const val NOTIFICATION_ID = 4201
        private const val NOTIFICATION_UPDATE_INTERVAL_MS = 15_000L
        private const val NOTIFICATION_TEXT = "Service foundation only. Background fall detection and SOS escalation are not active."
    }
}