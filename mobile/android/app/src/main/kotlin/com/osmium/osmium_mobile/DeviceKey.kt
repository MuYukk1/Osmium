package com.osmium.osmium_mobile

import android.app.Activity
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyInfo
import android.security.keystore.KeyProperties
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

internal class DeviceKey(private val activity: Activity) {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var pending: CancellationSignal? = null
    private val provider = "AndroidKeyStore"

    fun close() {
        pending?.cancel()
        worker.shutdown()
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id").orEmpty()
        if (pending != null || Build.VERSION.SDK_INT < 28 || !id.matches(Regex("[a-zA-Z0-9_-]{43}"))) {
            result.error("unavailable", null, null)
            return
        }
        val alias = "com.osmium.key.v1.$id"
        val create = call.method == "deviceKeyCreate"
        val signal = CancellationSignal()
        pending = signal
        val completed = AtomicBoolean()
        var created = false
        fun finish(value: Any?) {
            if (!completed.compareAndSet(false, true)) return
            main.post {
                pending = null
                if (value == null) result.error("unavailable", null, null)
                else result.success(value)
            }
        }
        fun failed() {
            if (created) runCatching { store().deleteEntry(alias) }
            finish(null)
        }
        worker.execute {
            try {
                val keys = store()
                if (call.method == "deviceKeyRemove") {
                    keys.deleteEntry(alias)
                    finish(true)
                    return@execute
                }
                val message = requireNotNull(call.argument<ByteArray>("input"))
                val action = if (create) "register" else "login"
                require(message.size < 100 && message.toString(Charsets.US_ASCII)
                    .matches(Regex("Osmium device key v1\n$action\n[a-zA-Z0-9_-]{43}")))
                val reason = requireNotNull(call.argument<String>("reason"))
                if (create) {
                    check(!keys.containsAlias(alias))
                    generate(alias)
                    created = true
                }
                val privateKey = keys.getKey(alias, null) as PrivateKey
                val info = KeyFactory.getInstance(KeyProperties.KEY_ALGORITHM_EC, provider)
                    .getKeySpec(privateKey, KeyInfo::class.java)
                check(if (Build.VERSION.SDK_INT >= 31) {
                    info.securityLevel == KeyProperties.SECURITY_LEVEL_TRUSTED_ENVIRONMENT ||
                        info.securityLevel == KeyProperties.SECURITY_LEVEL_STRONGBOX
                } else info.isInsideSecureHardware)
                val publicKey = keys.getCertificate(alias).publicKey.encoded
                val signature = Signature.getInstance("SHA256withECDSA")
                signature.initSign(privateKey)
                main.post {
                    if (signal.isCanceled || activity.isDestroyed || activity.isFinishing) {
                        failed()
                        return@post
                    }
                    try {
                        val prompt = BiometricPrompt.Builder(activity).setTitle(reason)
                        if (Build.VERSION.SDK_INT >= 30) {
                            prompt.setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG or
                                BiometricManager.Authenticators.DEVICE_CREDENTIAL)
                        } else {
                            prompt.setNegativeButton(activity.getString(android.R.string.cancel),
                                activity.mainExecutor) { _, _ -> failed() }
                        }
                        prompt.build().authenticate(BiometricPrompt.CryptoObject(signature), signal, activity.mainExecutor,
                            object : BiometricPrompt.AuthenticationCallback() {
                                override fun onAuthenticationError(code: Int, text: CharSequence) = failed()

                                override fun onAuthenticationSucceeded(auth: BiometricPrompt.AuthenticationResult) {
                                    try {
                                        val authorized = requireNotNull(auth.cryptoObject?.signature)
                                        check(authorized === signature && !signal.isCanceled && !completed.get())
                                        authorized.update(message)
                                        finish(mapOf("publicKey" to publicKey, "signature" to authorized.sign()))
                                    } catch (_: Exception) {
                                        failed()
                                    }
                                }
                            })
                    } catch (_: Exception) {
                        failed()
                    }
                }
            } catch (_: Exception) {
                failed()
            }
        }
    }

    private fun store() = KeyStore.getInstance(provider).apply { load(null) }

    private fun generate(alias: String) {
        val spec = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
            .setUserAuthenticationRequired(true)
        if (Build.VERSION.SDK_INT >= 30) {
            spec.setUserAuthenticationParameters(0,
                KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL)
        } else {
            spec.setUserAuthenticationValidityDurationSeconds(-1)
        }
        KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, provider).apply {
            initialize(spec.build())
            generateKeyPair()
        }
    }
}
