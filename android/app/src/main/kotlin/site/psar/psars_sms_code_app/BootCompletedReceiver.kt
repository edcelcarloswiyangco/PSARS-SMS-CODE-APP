package site.psar.psars_sms_code_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.content.ContextCompat

class BootCompletedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) {
            return
        }

        val config = GatewayConfigStore.load(context)
        if (config.autoStartOnBoot && config.secretKey.isNotBlank()) {
            val serviceIntent = Intent(context, SmsGatewayForegroundService::class.java).apply {
                action = SmsGatewayForegroundService.ACTION_START
            }
            ContextCompat.startForegroundService(context, serviceIntent)
        }
    }
}
