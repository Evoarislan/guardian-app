package org.guardian.guardian_app

import android.content.Intent
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// Health Connect permission flow requires a ComponentActivity.
class MainActivity : FlutterFragmentActivity() {
    private val monitoringChannel = "org.guardian.guardian_app/monitoring"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, monitoringChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        val intent = Intent(this, GuardianMonitoringService::class.java)
                            .setAction(GuardianMonitoringService.ACTION_START)
                        try {
                            ContextCompat.startForegroundService(this, intent)
                            result.success(true)
                        } catch (error: Exception) {
                            result.error("MONITORING_START_FAILED", error.message, null)
                        }
                    }
                    "stop" -> {
                        val intent = Intent(this, GuardianMonitoringService::class.java)
                            .setAction(GuardianMonitoringService.ACTION_STOP)
                        startService(intent)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
