package com.example.nhom_4

import android.app.*
import android.content.Context
import android.content.Intent
import android.hardware.*
import android.os.Build

class StepService : Service(), SensorEventListener {
    companion object {
        var started: ((String) -> Unit)? = null
        var event: ((Int) -> Unit)? = null
        private fun sensor(context: Context): Sensor? {
            val manager = context.getSystemService(Context.SENSOR_SERVICE) as SensorManager
            return manager.getDefaultSensor(Sensor.TYPE_STEP_DETECTOR)
                ?: manager.getDefaultSensor(Sensor.TYPE_STEP_COUNTER)
        }
        fun available(context: Context) = sensor(context) != null
    }

    private var previous: Int? = null
    private val manager by lazy { getSystemService(SENSOR_SERVICE) as SensorManager }
    override fun onBind(intent: Intent?) = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val mode = try {
            val id = "nhom4_tracking"
            val builder = if (Build.VERSION.SDK_INT >= 26) {
                val notifications = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
                notifications.createNotificationChannel(NotificationChannel(id, "Theo dõi bước chân", NotificationManager.IMPORTANCE_LOW))
                Notification.Builder(this, id)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(this)
            }
            val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            startForeground(704, builder.setSmallIcon(android.R.drawable.ic_menu_directions)
                .setContentTitle("Nhóm 4 • Đang đếm bước")
                .setContentText("Mở ứng dụng để tạm dừng").setContentIntent(open).setOngoing(true).build())
            manager.unregisterListener(this)
            previous = null
            val counter = manager.getDefaultSensor(Sensor.TYPE_STEP_COUNTER)
            val target = sensor(this)
            when {
                // Keep the foreground service, but let only the plugin read this sensor.
                intent?.getBooleanExtra("preferPlugin", true) != false && counter != null -> "pedometer"
                target == null || !manager.registerListener(this, target, SensorManager.SENSOR_DELAY_NORMAL) -> "accelerometer"
                target.type == Sensor.TYPE_STEP_DETECTOR -> "detector"
                else -> "counter"
            }
        } catch (_: RuntimeException) { "accelerometer" }
        started?.invoke(mode)
        if (mode == "accelerometer") stopSelf(startId)
        return START_NOT_STICKY
    }

    override fun onSensorChanged(sample: SensorEvent) {
        if (sample.sensor.type == Sensor.TYPE_STEP_DETECTOR) {
            event?.invoke(1)
        } else {
            val current = sample.values[0].toInt()
            val delta = current - (previous ?: current)
            previous = current
            if (delta > 0) event?.invoke(delta)
        }
    }
    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
    override fun onDestroy() {
        manager.unregisterListener(this)
        super.onDestroy()
    }
}
