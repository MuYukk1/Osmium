package com.osmium.osmium_mobile

import android.app.Application
import android.os.Process
import java.io.File
import java.security.MessageDigest
import java.util.Date
import kotlin.system.exitProcess

class OsmiumApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        val previousHandler = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            try {
                val record = "[${Date()}] Thread=${thread.name}\n${error.stackTraceToString()}".toByteArray()
                filesDir.resolve("jvm-crash.log").writeBytes(record)
                if (record.size <= 524288) markCrash(record)
            } catch (_: Exception) {
                // Keep the original exception when local logging fails.
            } finally {
                if (previousHandler != null) {
                    previousHandler.uncaughtException(thread, error)
                } else {
                    Process.killProcess(Process.myPid())
                    exitProcess(10)
                }
            }
        }
    }

    private fun markCrash(record: ByteArray) {
        val directory = File(filesDir, "osmium-diagnostics")
        val session = File(directory, "session")
        val disabled = File(directory, "disabled")
        if (disabled.exists() || !session.isFile || session.length() !in 68L..100L) return
        val binding = session.readText()
        if (!Regex("[a-f0-9]{64}\\n\\d{1,4}(?:\\.\\d{1,5}){1,3}").matches(binding)) return
        val digest = MessageDigest.getInstance("SHA-256").digest(record)
            .joinToString("") { (it.toInt() and 255).toString(16).padStart(2, '0') }
        val marker = File(directory, "jvm.tmp")
        val build = BuildConfig.GIT_COMMIT_HASH.take(12)
        marker.writeText(binding + "\n" + System.currentTimeMillis() / 1000 + "\n" + digest + "\n" + build)
        if (disabled.exists() || !marker.renameTo(File(directory, "jvm.pending"))) marker.delete()
    }
}
