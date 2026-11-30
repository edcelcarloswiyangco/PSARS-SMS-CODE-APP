package site.psar.psars_sms_code_app

import android.Manifest
import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.telephony.SmsManager
import android.telephony.SubscriptionManager
import androidx.core.content.ContextCompat
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

data class SmsSendResult(
    val success: Boolean,
    val errorMessage: String? = null,
)

object SmsDispatcher {

    fun listAvailableSims(context: Context): List<Map<String, Any>> {
        val result = mutableListOf<Map<String, Any>>()

        val hasPhonePerm = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.READ_PHONE_STATE
        ) == PackageManager.PERMISSION_GRANTED

        if (!hasPhonePerm) {
            return result
        }

        try {
            val subscriptionManager =
                context.getSystemService(Context.TELEPHONY_SUBSCRIPTION_SERVICE) as? SubscriptionManager
            @Suppress("MissingPermission")
            val activeList = subscriptionManager?.activeSubscriptionInfoList.orEmpty()

            for (info in activeList.sortedBy { it.simSlotIndex }) {
                val carrier = info.carrierName?.toString()?.trim().orEmpty()
                val display = info.displayName?.toString()?.trim().orEmpty()
                val slotNumber = info.simSlotIndex + 1
                val name = when {
                    carrier.isNotEmpty() -> carrier
                    display.isNotEmpty() -> display
                    else -> "SIM $slotNumber"
                }
                val label = "SIM $slotNumber · $name"
                val isDito = name.contains("DITO", ignoreCase = true) ||
                    display.contains("DITO", ignoreCase = true)

                result.add(
                    mapOf(
                        "subscriptionId" to info.subscriptionId,
                        "slotIndex" to info.simSlotIndex,
                        "slotNumber" to slotNumber,
                        "carrierName" to name,
                        "displayName" to display,
                        "label" to label,
                        "isDito" to isDito,
                    )
                )
            }
        } catch (_: Throwable) {
            // Fall back to empty list (caller offers Default SIM)
        }

        return result
    }

    fun sendSms(
        context: Context,
        recipient: String,
        message: String,
        subscriptionId: Int = -1,
    ): SmsSendResult {
        val hasSmsPerm = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.SEND_SMS
        ) == PackageManager.PERMISSION_GRANTED

        if (!hasSmsPerm) {
            return SmsSendResult(
                success = false,
                errorMessage = "SEND_SMS permission is not granted on the gateway phone."
            )
        }

        val cleanRecipient = recipient.trim()
        if (cleanRecipient.isEmpty() || message.isBlank()) {
            return SmsSendResult(
                success = false,
                errorMessage = "Recipient or message is empty."
            )
        }

        return try {
            val smsManager = resolveSmsManager(context, subscriptionId)
            val parts = smsManager.divideMessage(message)
            val partCount = parts.size.coerceAtLeast(1)

            val action = "site.psar.psars_sms_code_app.SMS_SENT_${UUID.randomUUID()}"
            val latch = CountDownLatch(partCount)
            val failureReason = AtomicReference<String?>(null)

            val sentReceiver = object : BroadcastReceiver() {
                override fun onReceive(ctx: Context?, intent: Intent?) {
                    when (resultCode) {
                        Activity.RESULT_OK -> {
                            // Part sent successfully
                        }
                        SmsManager.RESULT_ERROR_GENERIC_FAILURE -> {
                            failureReason.compareAndSet(
                                null,
                                "Carrier generic failure (check DITO load/promo or SMS center)."
                            )
                        }
                        SmsManager.RESULT_ERROR_NO_SERVICE -> {
                            failureReason.compareAndSet(null, "No cellular service on selected SIM.")
                        }
                        SmsManager.RESULT_ERROR_NULL_PDU -> {
                            failureReason.compareAndSet(null, "Invalid SMS PDU.")
                        }
                        SmsManager.RESULT_ERROR_RADIO_OFF -> {
                            failureReason.compareAndSet(null, "Phone cellular radio is off (Airplane mode).")
                        }
                        else -> {
                            failureReason.compareAndSet(null, "Carrier SMS error code: $resultCode")
                        }
                    }
                    latch.countDown()
                }
            }

            ContextCompat.registerReceiver(
                context,
                sentReceiver,
                IntentFilter(action),
                ContextCompat.RECEIVER_NOT_EXPORTED
            )

            try {
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE

                if (parts.size <= 1) {
                    val sentIntent = PendingIntent.getBroadcast(
                        context,
                        action.hashCode(),
                        Intent(action).setPackage(context.packageName),
                        flags
                    )
                    smsManager.sendTextMessage(cleanRecipient, null, message, sentIntent, null)
                } else {
                    val sentIntents = ArrayList<PendingIntent>(parts.size)
                    for (i in parts.indices) {
                        sentIntents.add(
                            PendingIntent.getBroadcast(
                                context,
                                action.hashCode() + i,
                                Intent(action).setPackage(context.packageName),
                                flags
                            )
                        )
                    }
                    smsManager.sendMultipartTextMessage(cleanRecipient, null, parts, sentIntents, null)
                }

                val completed = latch.await(25, TimeUnit.SECONDS)
                if (!completed) {
                    SmsSendResult(
                        success = false,
                        errorMessage = "Timed out waiting for SIM carrier confirmation (25s)."
                    )
                } else {
                    val error = failureReason.get()
                    if (error == null) {
                        SmsSendResult(success = true)
                    } else {
                        SmsSendResult(success = false, errorMessage = error)
                    }
                }
            } finally {
                try {
                    context.unregisterReceiver(sentReceiver)
                } catch (_: Throwable) {
                }
            }
        } catch (se: SecurityException) {
            SmsSendResult(
                success = false,
                errorMessage = "Android blocked SEND_SMS permission: ${se.message}"
            )
        } catch (t: Throwable) {
            SmsSendResult(
                success = false,
                errorMessage = "SMS exception: ${t.message ?: t.javaClass.simpleName}"
            )
        }
    }

    @Suppress("DEPRECATION")
    private fun resolveSmsManager(context: Context, subscriptionId: Int): SmsManager {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val baseManager = context.getSystemService(SmsManager::class.java)
            return if (subscriptionId >= 0) {
                baseManager.createForSubscriptionId(subscriptionId)
            } else {
                baseManager
            }
        }

        return if (subscriptionId >= 0) {
            SmsManager.getSmsManagerForSubscriptionId(subscriptionId)
        } else {
            SmsManager.getDefault()
        }
    }
}
