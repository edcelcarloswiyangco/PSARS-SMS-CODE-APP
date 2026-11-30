package site.psar.psars_sms_code_app

import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.CopyOnWriteArrayList

data class GatewayConfig(
    val baseUrl: String,
    val secretKey: String,
    val simSubscriptionId: Int,
    val simLabel: String,
    val pollIntervalSeconds: Int,
    val autoStartOnBoot: Boolean,
    val deviceName: String,
) {
    fun toMap(): Map<String, Any> = mapOf(
        "baseUrl" to baseUrl,
        "secretKey" to secretKey,
        "simSubscriptionId" to simSubscriptionId,
        "simLabel" to simLabel,
        "pollIntervalSeconds" to pollIntervalSeconds,
        "autoStartOnBoot" to autoStartOnBoot,
        "deviceName" to deviceName,
    )
}

object GatewayConfigStore {
    private const val PREFS_NAME = "psars_sms_gateway_prefs"
    private const val KEY_BASE_URL = "base_url"
    private const val KEY_SECRET_KEY = "secret_key"
    private const val KEY_SIM_SUB_ID = "sim_subscription_id"
    private const val KEY_SIM_LABEL = "sim_label"
    private const val KEY_POLL_INTERVAL = "poll_interval_seconds"
    private const val KEY_AUTO_START = "auto_start_on_boot"
    private const val KEY_DEVICE_NAME = "device_name"
    private const val KEY_WAS_RUNNING = "was_running"

    const val DEFAULT_BASE_URL = "https://psar.site/api"

    @Volatile
    var isRunning: Boolean = false

    @Volatile
    var lastPollAt: String? = null

    @Volatile
    var lastError: String? = null

    @Volatile
    var sessionSentCount: Int = 0

    @Volatile
    var sessionFailedCount: Int = 0

    @Volatile
    var activeSimLabel: String = "Default SIM"

    private val logs = ArrayDeque<Map<String, Any>>()
    private val listeners = CopyOnWriteArrayList<(Map<String, Any?>) -> Unit>()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val timeFormat = SimpleDateFormat("hh:mm:ss a", Locale.US)

    fun load(context: Context): GatewayConfig {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val defaultDevice = "${Build.MANUFACTURER} ${Build.MODEL}".trim()
            .replaceFirstChar { if (it.isLowerCase()) it.titlecase(Locale.US) else it.toString() }

        return GatewayConfig(
            baseUrl = normalizeBaseUrl(prefs.getString(KEY_BASE_URL, DEFAULT_BASE_URL) ?: DEFAULT_BASE_URL),
            secretKey = prefs.getString(KEY_SECRET_KEY, "")?.trim() ?: "",
            simSubscriptionId = prefs.getInt(KEY_SIM_SUB_ID, -1),
            simLabel = prefs.getString(KEY_SIM_LABEL, "Default SIM") ?: "Default SIM",
            pollIntervalSeconds = prefs.getInt(KEY_POLL_INTERVAL, 3).coerceIn(2, 30),
            autoStartOnBoot = prefs.getBoolean(KEY_AUTO_START, false),
            deviceName = prefs.getString(KEY_DEVICE_NAME, defaultDevice)?.trim().takeUnless { it.isNullOrEmpty() }
                ?: defaultDevice,
        )
    }

    fun save(context: Context, config: GatewayConfig) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit()
            .putString(KEY_BASE_URL, normalizeBaseUrl(config.baseUrl))
            .putString(KEY_SECRET_KEY, config.secretKey.trim())
            .putInt(KEY_SIM_SUB_ID, config.simSubscriptionId)
            .putString(KEY_SIM_LABEL, config.simLabel)
            .putInt(KEY_POLL_INTERVAL, config.pollIntervalSeconds.coerceIn(2, 30))
            .putBoolean(KEY_AUTO_START, config.autoStartOnBoot)
            .putString(KEY_DEVICE_NAME, config.deviceName.trim())
            .apply()
        activeSimLabel = config.simLabel
    }

    fun setWasRunning(context: Context, running: Boolean) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_WAS_RUNNING, running)
            .apply()
    }

    fun wasRunning(context: Context): Boolean {
        return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getBoolean(KEY_WAS_RUNNING, false)
    }

    fun normalizeBaseUrl(raw: String): String {
        val trimmed = raw.trim().trimEnd('/')
        if (trimmed.isEmpty()) return DEFAULT_BASE_URL
        val withScheme = if (trimmed.contains("://")) trimmed else "https://$trimmed"
        return if (withScheme.endsWith("/api")) withScheme else "$withScheme/api"
    }

    fun addLog(level: String, title: String, detail: String = "") {
        val entry = mapOf(
            "time" to synchronized(timeFormat) { timeFormat.format(Date()) },
            "level" to level,
            "title" to title,
            "detail" to detail,
        )
        synchronized(logs) {
            logs.addFirst(entry)
            while (logs.size > 80) {
                logs.removeLast()
            }
        }
        notifyListeners()
    }

    fun clearLogs() {
        synchronized(logs) {
            logs.clear()
        }
        notifyListeners()
    }

    fun getStateMap(): Map<String, Any?> {
        val snapshotLogs = synchronized(logs) { logs.toList() }
        return mapOf(
            "isRunning" to isRunning,
            "lastPollAt" to lastPollAt,
            "lastError" to lastError,
            "sessionSentCount" to sessionSentCount,
            "sessionFailedCount" to sessionFailedCount,
            "activeSimLabel" to activeSimLabel,
            "logs" to snapshotLogs,
        )
    }

    fun addListener(listener: (Map<String, Any?>) -> Unit) {
        listeners.add(listener)
    }

    fun removeListener(listener: (Map<String, Any?>) -> Unit) {
        listeners.remove(listener)
    }

    fun notifyListeners() {
        val snapshot = getStateMap()
        mainHandler.post {
            for (listener in listeners) {
                listener(snapshot)
            }
        }
    }
}
