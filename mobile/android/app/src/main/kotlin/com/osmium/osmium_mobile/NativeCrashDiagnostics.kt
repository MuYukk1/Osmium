package com.osmium.osmium_mobile

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import android.os.Process
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

internal class NativeCrashDiagnostics(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "com.osmium/diagnostics")

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method == "runtimeInfo") {
                result.success(mapOf("release" to Build.VERSION.RELEASE, "commit" to BuildConfig.GIT_COMMIT_HASH))
                return@setMethodCallHandler
            }
            if (call.method != "nativeFailures") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val pid = call.argument<Number>("pid")?.toInt() ?: 0
            val since = call.argument<Number>("since")?.toLong() ?: 0
            if (pid < 1 || since < 1 || Build.VERSION.SDK_INT < 30) {
                result.success(emptyList<Any>())
                return@setMethodCallHandler
            }
            thread(name = "Osmium-ExitInfo", isDaemon = true) {
                val rows = try {
                    read(pid, since)
                } catch (_: Exception) {
                    emptyList()
                }
                result.success(rows)
            }
        }
    }

    private fun read(pid: Int, since: Long): List<Map<String, Any>> {
        if (Build.VERSION.SDK_INT < 30) return emptyList()
        val manager = context.getSystemService(ActivityManager::class.java) ?: return emptyList()
        val record = manager.getHistoricalProcessExitReasons(context.packageName, pid, 1).firstOrNull()
            ?: return emptyList()
        if (record.reason != ApplicationExitInfo.REASON_CRASH_NATIVE ||
            record.processName != context.packageName || record.realUid != Process.myUid() ||
            record.pid != pid || record.timestamp / 1000 < since) return emptyList()
        return listOf(mapOf(
            "at" to record.timestamp / 1000,
            "type" to "Android.NativeFault",
            "message" to record.description.orEmpty().take(4096),
            "code" to "0x" + record.status.toUInt().toString(16),
            "memory" to (record.rss / 1024).coerceIn(0L, 1048576L)
        ))
    }

    fun close() = channel.setMethodCallHandler(null)
}
