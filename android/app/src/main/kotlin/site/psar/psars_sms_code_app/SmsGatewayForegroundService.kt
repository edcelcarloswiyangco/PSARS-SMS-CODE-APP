package site.psar.psars_sms_code_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean

class SmsGatewayForegroundService : Service() {

    companion object {
        const val ACTION_START = "site.psar.psars_sms_code_app.ACTION_START"
        const val ACTION_STOP = "site.psar.psars_sms_code_app.ACTION_STOP"

        private const val CHANNEL_ID = "psars_sms_gateway_channel"
        private const val NOTIF_ID = 7401
    }

    private val running = AtomicBoolean(false)
    private var workerThread: Thread? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private val pollTimeFormat = SimpleDateFormat("hh:mm:ss a", Locale.US)

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopGateway()
            return START_NOT_STICKY
        }

        val config = GatewayConfigStore.load(this)
        GatewayConfigStore.activeSimLabel = config.simLabel

        ensureNotificationChannel()
        val notification = buildNotification("Connected · Polling every ${config.pollIntervalSeconds}s")

        val foregroundType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
        } else {
            0
        }

        ServiceCompat.startForeground(this, NOTIF_ID, notification, foregroundType)

        if (running.compareAndSet(false, true)) {
            acquireWakeLock()
            GatewayConfigStore.isRunning = true
            GatewayConfigStore.lastError = null
            GatewayConfigStore.setWasRunning(this, true)
            GatewayConfigStore.addLog(
                "info",
                "SMS Gateway started",
                "Polling ${config.baseUrl} every ${config.pollIntervalSeconds}s (${config.simLabel})"
            )
            startWorkerLoop()
        } else {
            GatewayConfigStore.addLog(
                "info",
                "Gateway configuration refreshed",
                "Polling ${config.baseUrl} (${config.simLabel})"
            )
        }

        return START_STICKY
    }

    override fun onDestroy() {
        stopWorkerOnly()
        releaseWakeLock()
        GatewayConfigStore.isRunning = false
        GatewayConfigStore.notifyListeners()
        super.onDestroy()
    }

    private fun stopGateway() {
        GatewayConfigStore.setWasRunning(this, false)
        stopWorkerOnly()
        releaseWakeLock()
        GatewayConfigStore.isRunning = false
        GatewayConfigStore.addLog("info", "SMS Gateway stopped", "Background polling paused.")
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun stopWorkerOnly() {
        running.set(false)
        workerThread?.interrupt()
        workerThread = null
    }

    private fun acquireWakeLock() {
        try {
            val powerManager = getSystemService(Context.POWER_SERVICE) as? PowerManager
            if (wakeLock == null && powerManager != null) {
                wakeLock = powerManager.newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK,
                    "PSARS::SmsGatewayWakeLock"
                ).apply {
                    setReferenceCounted(false)
                    acquire()
                }
            }
        } catch (_: Throwable) {
        }
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (_: Throwable) {
        } finally {
            wakeLock = null
        }
    }

    private fun startWorkerLoop() {
        val thread = Thread {
            while (running.get()) {
                val config = GatewayConfigStore.load(applicationContext)
                GatewayConfigStore.activeSimLabel = config.simLabel

                if (config.secretKey.isBlank()) {
                    GatewayConfigStore.lastError = "Gateway Secret Key is empty. Enter SMS_GATEWAY_SECRET."
                    GatewayConfigStore.notifyListeners()
                } else {
                    pollAndProcessOnce(config)
                }

                try {
                    Thread.sleep((config.pollIntervalSeconds.coerceIn(2, 30) * 1000L))
                } catch (_: InterruptedException) {
                    if (!running.get()) break
                }
            }
        }
        thread.name = "PSARS-SmsGatewayPoller"
        thread.isDaemon = true
        workerThread = thread
        thread.start()
    }

    private fun pollAndProcessOnce(config: GatewayConfig) {
        val endpoint = "${config.baseUrl}/sms-gateway/pending?limit=5"

        try {
            val conn = (URL(endpoint).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 10000
                readTimeout = 15000
                setRequestProperty("Accept", "application/json")
                setRequestProperty("X-SMS-Gateway-Key", config.secretKey)
                setRequestProperty("X-SMS-Gateway-Device", config.deviceName)
                setRequestProperty("X-SMS-Gateway-Sim", config.simLabel)
            }

            try {
                val code = conn.responseCode
                val body = readStream(if (code in 200..299) conn.inputStream else conn.errorStream)
                GatewayConfigStore.lastPollAt = synchronized(pollTimeFormat) { pollTimeFormat.format(Date()) }

                if (code !in 200..299) {
                    val serverMsg = extractErrorMessage(body, "HTTP $code")
                    if (GatewayConfigStore.lastError != serverMsg) {
                        GatewayConfigStore.lastError = serverMsg
                        GatewayConfigStore.addLog("error", "Poll failed ($code)", serverMsg)
                    } else {
                        GatewayConfigStore.notifyListeners()
                    }
                    updateNotification("Error ($code) · Sent: ${GatewayConfigStore.sessionSentCount}")
                    return
                }

                if (GatewayConfigStore.lastError != null) {
                    GatewayConfigStore.lastError = null
                    GatewayConfigStore.addLog("success", "Connected to PSARS server", config.baseUrl)
                }

                val json = JSONObject(body)
                val messages = json.optJSONArray("messages")
                if (messages == null || messages.length() == 0) {
                    GatewayConfigStore.notifyListeners()
                    return
                }

                for (i in 0 until messages.length()) {
                    if (!running.get()) break
                    val item = messages.getJSONObject(i)
                    val id = item.getLong("id")
                    val recipient = item.getString("recipient")
                    val text = item.getString("message")
                    val purpose = item.optString("purpose", "otp")

                    GatewayConfigStore.addLog(
                        "info",
                        "Sending SMS #$id to $recipient",
                        "Purpose: $purpose · ${config.simLabel}"
                    )

                    val sendResult = SmsDispatcher.sendSms(
                        context = applicationContext,
                        recipient = recipient,
                        message = text,
                        subscriptionId = config.simSubscriptionId,
                    )

                    if (sendResult.success) {
                        GatewayConfigStore.sessionSentCount += 1
                        reportDeliveryStatus(config, id, "sent", null)
                        GatewayConfigStore.addLog(
                            "success",
                            "Sent SMS #$id to $recipient",
                            "Delivered via ${config.simLabel}"
                        )
                    } else {
                        GatewayConfigStore.sessionFailedCount += 1
                        reportDeliveryStatus(config, id, "failed", sendResult.errorMessage)
                        GatewayConfigStore.addLog(
                            "error",
                            "Failed SMS #$id to $recipient",
                            sendResult.errorMessage ?: "Unknown SIM error"
                        )
                    }

                    updateNotification(
                        "Active (${config.simLabel}) · Sent: ${GatewayConfigStore.sessionSentCount} · Failed: ${GatewayConfigStore.sessionFailedCount}"
                    )
                }
            } finally {
                conn.disconnect()
            }
        } catch (t: Throwable) {
            val err = t.message ?: t.javaClass.simpleName
            GatewayConfigStore.lastPollAt = synchronized(pollTimeFormat) { pollTimeFormat.format(Date()) }
            if (GatewayConfigStore.lastError != err) {
                GatewayConfigStore.lastError = err
                GatewayConfigStore.addLog("error", "Connection error", err)
            } else {
                GatewayConfigStore.notifyListeners()
            }
        }
    }

    private fun reportDeliveryStatus(
        config: GatewayConfig,
        smsId: Long,
        status: String,
        errorMessage: String?,
    ) {
        val endpoint = "${config.baseUrl}/sms-gateway/messages/$smsId/status"
        try {
            val conn = (URL(endpoint).openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                doOutput = true
                connectTimeout = 10000
                readTimeout = 15000
                setRequestProperty("Accept", "application/json")
                setRequestProperty("Content-Type", "application/json")
                setRequestProperty("X-SMS-Gateway-Key", config.secretKey)
                setRequestProperty("X-SMS-Gateway-Device", config.deviceName)
                setRequestProperty("X-SMS-Gateway-Sim", config.simLabel)
            }

            try {
                val payload = JSONObject().apply {
                    put("status", status)
                    put("sim_slot", config.simLabel)
                    if (!errorMessage.isNullOrBlank()) {
                        put("error_message", errorMessage)
                    }
                    put("retry", false)
                }

                OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { writer ->
                    writer.write(payload.toString())
                    writer.flush()
                }
                conn.responseCode
            } finally {
                conn.disconnect()
            }
        } catch (t: Throwable) {
            GatewayConfigStore.addLog(
                "error",
                "Failed to report status for #$smsId",
                t.message ?: t.javaClass.simpleName
            )
        }
    }

    private fun readStream(stream: java.io.InputStream?): String {
        if (stream == null) return ""
        return BufferedReader(InputStreamReader(stream, Charsets.UTF_8)).use { it.readText() }
    }

    private fun extractErrorMessage(body: String, fallback: String): String {
        return try {
            val json = JSONObject(body)
            json.optString("message").takeIf { it.isNotBlank() } ?: fallback
        } catch (_: Throwable) {
            fallback
        }
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java)
            val channel = NotificationChannel(
                CHANNEL_ID,
                "PSARS SMS Gateway",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Keeps the PSARS SMS OTP Gateway running in the background."
            }
            manager?.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(contentText: String): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingOpen = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val stopIntent = Intent(this, SmsGatewayForegroundService::class.java).apply {
            action = ACTION_STOP
        }
        val pendingStop = PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("PSARS SMS Gateway Active")
            .setContentText(contentText)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(pendingOpen)
            .addAction(0, "Stop", pendingStop)
            .build()
    }

    private fun updateNotification(contentText: String) {
        try {
            val manager = getSystemService(NotificationManager::class.java)
            manager?.notify(NOTIF_ID, buildNotification(contentText))
        } catch (_: Throwable) {
        }
    }
}
