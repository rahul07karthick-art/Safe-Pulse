package com.safepulse.safepulse

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelId = "safepulse_emergency"
    private val actionOpenNotification = "com.safepulse.safepulse.OPEN_NOTIFICATION"
    private var notificationChannel: MethodChannel? = null
    private var initialNotification: Map<String, String?>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        createNotificationChannel()
        captureNotificationIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        notificationChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "safepulse/notifications")
        notificationChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "showNotification" -> {
                    val args = call.arguments as? Map<*, *>
                    if (args == null) {
                        result.error("INVALID_ARGUMENT", "Notification content is missing.", null)
                    } else {
                        showNotification(args)
                        result.success(null)
                    }
                }
                "getInitialNotification" -> {
                    result.success(initialNotification)
                    initialNotification = null
                }
                "openDialer" -> {
                    val number = (call.argument<String>("number") ?: "").filter(Char::isDigit)
                    if (number != "112" && number != "108") {
                        result.error("INVALID_NUMBER", "Only the configured demo shortcuts are available.", null)
                    } else {
                        startActivity(Intent(Intent.ACTION_DIAL, Uri.parse("tel:$number")))
                        result.success(true)
                    }
                }
                else -> result.notImplemented()
            }
        }
        captureNotificationIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val payload = captureNotificationIntent(intent)
        if (payload != null) notificationChannel?.invokeMethod("notificationTap", payload)
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channel = NotificationChannel(channelId, "SafePulse updates", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Private emergency request updates"
            lockscreenVisibility = Notification.VISIBILITY_PRIVATE
            setShowBadge(true)
        }
        getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
    }

    private fun showNotification(args: Map<*, *>) {
        val emergencyId = args["emergencyId"] as? String ?: return
        val title = args["title"] as? String ?: "SafePulse"
        val body = args["body"] as? String ?: "There is an update."
        val notificationId = args["notificationId"] as? String ?: emergencyId
        val contentIntent = Intent(this, MainActivity::class.java).apply {
            action = actionOpenNotification
            flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra("emergencyId", emergencyId)
            putExtra("notificationId", notificationId)
            putExtra("type", args["type"] as? String)
            putExtra("status", args["status"] as? String)
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            notificationId.hashCode(),
            contentIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, channelId)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val notification = builder
            .setSmallIcon(applicationInfo.icon)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setContentIntent(pendingIntent)
            .setAutoCancel(true)
            .build()
        val tag = notificationId.take(64)
        getSystemService(NotificationManager::class.java).notify(tag, notificationId.hashCode(), notification)
    }

    private fun captureNotificationIntent(intent: Intent?): Map<String, String?>? {
        if (intent?.action != actionOpenNotification) return null
        val payload = mapOf(
            "emergencyId" to intent.getStringExtra("emergencyId"),
            "notificationId" to intent.getStringExtra("notificationId"),
            "type" to intent.getStringExtra("type"),
            "status" to intent.getStringExtra("status"),
        )
        initialNotification = payload
        return payload
    }
}
