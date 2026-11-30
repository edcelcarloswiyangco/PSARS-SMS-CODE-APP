package site.psar.psars_sms_code_app

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    companion object {
        private const val METHOD_CHANNEL = "site.psar.psars_sms_code_app/gateway"
        private const val EVENT_CHANNEL = "site.psar.psars_sms_code_app/events"
        private const val PERMISSION_REQUEST_CODE = 7402
    }

    private var pendingPermissionResult: MethodChannel.Result? = null
    private var eventSink: EventChannel.EventSink? = null
    private var stateListener: ((Map<String, Any?>) -> Unit)? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getConfig" -> {
                        result.success(GatewayConfigStore.load(this).toMap())
                    }

                    "saveConfig" -> {
                        val baseUrl = call.argument<String>("baseUrl") ?: GatewayConfigStore.DEFAULT_BASE_URL
                        val secretKey = call.argument<String>("secretKey") ?: ""
                        val simSubscriptionId = call.argument<Int>("simSubscriptionId") ?: -1
                        val simLabel = call.argument<String>("simLabel") ?: "Default SIM"
                        val pollIntervalSeconds = call.argument<Int>("pollIntervalSeconds") ?: 3
                        val autoStartOnBoot = call.argument<Boolean>("autoStartOnBoot") ?: false
                        val deviceName = call.argument<String>("deviceName")
                            ?: GatewayConfigStore.load(this).deviceName

                        val config = GatewayConfig(
                            baseUrl = baseUrl,
                            secretKey = secretKey,
                            simSubscriptionId = simSubscriptionId,
                            simLabel = simLabel,
                            pollIntervalSeconds = pollIntervalSeconds,
                            autoStartOnBoot = autoStartOnBoot,
                            deviceName = deviceName,
                        )
                        GatewayConfigStore.save(this, config)
                        result.success(config.toMap())
                    }

                    "getPermissionsStatus" -> {
                        result.success(getPermissionsStatus())
                    }

                    "requestPermissions" -> {
                        requestRequiredPermissions(result)
                    }

                    "openBatteryOptimizationSettings" -> {
                        openBatteryOptimizationSettings()
                        result.success(true)
                    }

                    "openAppDetailsSettings" -> {
                        val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                            data = Uri.fromParts("package", packageName, null)
                        }
                        startActivity(intent)
                        result.success(true)
                    }

                    "getAvailableSims" -> {
                        result.success(SmsDispatcher.listAvailableSims(this))
                    }

                    "getGatewayState" -> {
                        result.success(GatewayConfigStore.getStateMap())
                    }

                    "clearLogs" -> {
                        GatewayConfigStore.clearLogs()
                        result.success(true)
                    }

                    "startGateway" -> {
                        val status = getPermissionsStatus()
                        if (status["sendSms"] != true) {
                            result.error("PERMISSION_DENIED", "Grant SEND_SMS permission first.", null)
                            return@setMethodCallHandler
                        }
                        val intent = Intent(this, SmsGatewayForegroundService::class.java).apply {
                            action = SmsGatewayForegroundService.ACTION_START
                        }
                        ContextCompat.startForegroundService(this, intent)
                        result.success(true)
                    }

                    "stopGateway" -> {
                        val intent = Intent(this, SmsGatewayForegroundService::class.java).apply {
                            action = SmsGatewayForegroundService.ACTION_STOP
                        }
                        startService(intent)
                        result.success(true)
                    }

                    "sendDirectTestSms" -> {
                        val phone = call.argument<String>("phone") ?: ""
                        val message = call.argument<String>("message") ?: ""
                        val subId = call.argument<Int>("subscriptionId")
                            ?: GatewayConfigStore.load(this).simSubscriptionId

                        Thread {
                            val sendResult = SmsDispatcher.sendSms(
                                context = applicationContext,
                                recipient = phone,
                                message = message,
                                subscriptionId = subId,
                            )
                            runOnUiThread {
                                if (sendResult.success) {
                                    GatewayConfigStore.addLog(
                                        "success",
                                        "Direct test SMS sent to $phone",
                                        "Sent directly via SIM (subId: $subId)"
                                    )
                                    result.success(mapOf("success" to true))
                                } else {
                                    GatewayConfigStore.addLog(
                                        "error",
                                        "Direct test SMS failed ($phone)",
                                        sendResult.errorMessage ?: "Unknown error"
                                    )
                                    result.success(
                                        mapOf(
                                            "success" to false,
                                            "error" to (sendResult.errorMessage ?: "Failed to send SMS.")
                                        )
                                    )
                                }
                            }
                        }.start()
                    }

                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                    val listener: (Map<String, Any?>) -> Unit = { state ->
                        eventSink?.success(state)
                    }
                    stateListener = listener
                    GatewayConfigStore.addListener(listener)
                    events?.success(GatewayConfigStore.getStateMap())
                }

                override fun onCancel(arguments: Any?) {
                    stateListener?.let { GatewayConfigStore.removeListener(it) }
                    stateListener = null
                    eventSink = null
                }
            })
    }

    private fun getPermissionsStatus(): Map<String, Boolean> {
        val sendSms = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.SEND_SMS
        ) == PackageManager.PERMISSION_GRANTED

        val readPhoneState = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.READ_PHONE_STATE
        ) == PackageManager.PERMISSION_GRANTED

        val postNotifications = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
        } else {
            true
        }

        val batteryUnrestricted = try {
            val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
            pm?.isIgnoringBatteryOptimizations(packageName) == true
        } catch (_: Throwable) {
            false
        }

        return mapOf(
            "sendSms" to sendSms,
            "readPhoneState" to readPhoneState,
            "postNotifications" to postNotifications,
            "batteryUnrestricted" to batteryUnrestricted,
        )
    }

    private fun requestRequiredPermissions(result: MethodChannel.Result) {
        val toRequest = mutableListOf<String>()

        if (ContextCompat.checkSelfPermission(this, Manifest.permission.SEND_SMS)
            != PackageManager.PERMISSION_GRANTED
        ) {
            toRequest.add(Manifest.permission.SEND_SMS)
        }

        if (ContextCompat.checkSelfPermission(this, Manifest.permission.READ_PHONE_STATE)
            != PackageManager.PERMISSION_GRANTED
        ) {
            toRequest.add(Manifest.permission.READ_PHONE_STATE)
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS)
            != PackageManager.PERMISSION_GRANTED
        ) {
            toRequest.add(Manifest.permission.POST_NOTIFICATIONS)
        }

        if (toRequest.isEmpty()) {
            result.success(getPermissionsStatus())
            return
        }

        pendingPermissionResult = result
        ActivityCompat.requestPermissions(this, toRequest.toTypedArray(), PERMISSION_REQUEST_CODE)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == PERMISSION_REQUEST_CODE) {
            pendingPermissionResult?.success(getPermissionsStatus())
            pendingPermissionResult = null
        }
    }

    private fun openBatteryOptimizationSettings() {
        try {
            val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                data = Uri.parse("package:$packageName")
            }
            startActivity(intent)
        } catch (_: Throwable) {
            try {
                startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
            } catch (_: Throwable) {
            }
        }
    }
}
