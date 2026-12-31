package com.osmium.osmium_mobile

import android.app.Activity
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import androidx.credentials.CredentialManager
import androidx.credentials.CredentialManagerCallback
import androidx.credentials.CustomCredential
import androidx.credentials.GetCredentialRequest
import androidx.credentials.GetCredentialResponse
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.GetCredentialException
import androidx.credentials.exceptions.GetCredentialProviderConfigurationException
import androidx.credentials.exceptions.GetCredentialUnsupportedException
import androidx.credentials.exceptions.NoCredentialException
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.libraries.identity.googleid.GetSignInWithGoogleOption
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executor

internal class GoogleLogin(private val activity: Activity) {
    private val handler = Handler(Looper.getMainLooper())
    private val executor = Executor { handler.post(it) }
    private var active: CancellationSignal? = null
    private var pending: MethodChannel.Result? = null
    private var activeNonce: String? = null

    fun cancel(nonce: String? = null) {
        if (nonce != null && activeNonce != nonce) return
        val signal = active
        val reply = pending
        active = null
        pending = null
        activeNonce = null
        signal?.cancel()
        reply?.success(mapOf("status" to "cancelled"))
    }

    private fun finish(signal: CancellationSignal, status: String, token: String? = null) {
        if (active !== signal) return
        val reply = pending
        active = null
        pending = null
        activeNonce = null
        reply?.success(mapOf("status" to status, "id_token" to token))
    }

    fun start(call: MethodCall, result: MethodChannel.Result) {
        val nonce = call.argument<String>("nonce")
        if (nonce == null || !Regex("[A-Za-z0-9_-]{43}").matches(nonce) ||
            activity.isFinishing || activity.isDestroyed || active != null) {
            result.success(mapOf("status" to "failed"))
            return
        }
        val signal = CancellationSignal()
        active = signal
        activeNonce = nonce
        pending = result
        try {
            if (GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(activity) != ConnectionResult.SUCCESS) {
                finish(signal, "unavailable")
                return
            }
            val option = GetSignInWithGoogleOption.Builder(
                "751441079329-uhjvg9rpsp9f4de4cvj0q30iffuupop6.apps.googleusercontent.com"
            ).setNonce(nonce).build()
            val request = GetCredentialRequest.Builder().addCredentialOption(option).build()
            CredentialManager.create(activity).getCredentialAsync(
                activity,
                request,
                signal,
                executor,
                object : CredentialManagerCallback<GetCredentialResponse, GetCredentialException> {
                    override fun onResult(result: GetCredentialResponse) {
                        if (active !== signal) return
                        val credential = result.credential
                        if (credential !is CustomCredential ||
                            credential.type != GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL) {
                            finish(signal, "failed")
                            return
                        }
                        val token = runCatching {
                            GoogleIdTokenCredential.createFrom(credential.data).idToken
                        }.getOrNull()
                        if (token.isNullOrBlank() || token.length > 16384) {
                            finish(signal, "failed")
                        } else {
                            finish(signal, "success", token)
                        }
                    }

                    override fun onError(e: GetCredentialException) {
                        val status = when (e) {
                            is GetCredentialCancellationException -> "cancelled"
                            is GetCredentialProviderConfigurationException,
                            is GetCredentialUnsupportedException,
                            is NoCredentialException -> "unavailable"
                            else -> "failed"
                        }
                        finish(signal, status)
                    }
                }
            )
        } catch (_: Exception) {
            finish(signal, "unavailable")
        }
    }
}
