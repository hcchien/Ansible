package io.trisaura.ansible_node

import android.content.Context
import com.google.android.play.core.integrity.IntegrityManagerFactory
import com.google.android.play.core.integrity.IntegrityServiceException
import com.google.android.play.core.integrity.IntegrityTokenRequest
import com.google.android.play.core.integrity.model.IntegrityErrorCode
import io.flutter.plugin.common.MethodChannel

/**
 * Classic Play Integrity API client for the `io.trisaura.ansible_node/client_integrity`
 * channel.
 *
 * The Relay verifier (PlayIntegrityVerifier) decodes the token with Google's
 * decodeIntegrityToken and compares `requestDetails.nonce` with the single-use
 * challenge nonce issued by `POST /api/v1/integrity/challenges`. Only the classic
 * API puts the caller-supplied value into `requestDetails.nonce`; the Standard
 * API uses `requestDetails.requestHash`, which the verifier would reject. The
 * challenge nonce is therefore passed through unchanged as the classic nonce.
 *
 * Every failure is returned to Dart as a stable `play_integrity_*` error code.
 * There is no fallback token and no silent success.
 */
class AndroidPlayIntegrity(private val context: Context) {
    fun requestToken(nonce: String, result: MethodChannel.Result) {
        if (!isValidNonce(nonce)) {
            result.error(
                "play_integrity_invalid_nonce",
                "Integrity challenge nonce is not a URL-safe base64 value of valid length.",
                null,
            )
            return
        }

        val task = try {
            val builder = IntegrityTokenRequest.builder().setNonce(nonce)
            cloudProjectNumber()?.let { builder.setCloudProjectNumber(it) }
            IntegrityManagerFactory.create(context.applicationContext)
                .requestIntegrityToken(builder.build())
        } catch (error: Throwable) {
            result.error(
                "play_integrity_request_failed",
                "Play Integrity request could not be started (${error.javaClass.simpleName}).",
                null,
            )
            return
        }

        task
            .addOnSuccessListener { response ->
                val token = response.token()
                if (token.isNullOrBlank()) {
                    result.error("play_integrity_empty_response", "Empty integrity token.", null)
                } else {
                    result.success(
                        mapOf(
                            "platform" to "android_play_integrity",
                            "integrity_token" to token,
                        ),
                    )
                }
            }
            .addOnFailureListener { error ->
                val code = (error as? IntegrityServiceException)?.errorCode
                result.error(
                    reasonCodeFor(code),
                    describe(code, error),
                    code?.let { mapOf("play_error_code" to it) },
                )
            }
    }

    /**
     * Optional Google Cloud project number linked to the Play Console app.
     * Required by Google for builds that are not installed from Google Play
     * (for example local debug builds). Configured with the Gradle property
     * `elixPlayIntegrityCloudProjectNumber`; empty means "use the Play-linked
     * project".
     */
    private fun cloudProjectNumber(): Long? {
        val raw = try {
            context.getString(R.string.elix_play_integrity_cloud_project_number).trim()
        } catch (_: Throwable) {
            ""
        }
        return raw.toLongOrNull()?.takeIf { it > 0 }
    }

    companion object {
        private val NONCE_PATTERN = Regex("^[A-Za-z0-9_-]+={0,2}$")

        /** Mirrors the classic API rules: web-safe base64, 16..500 decoded bytes. */
        fun isValidNonce(nonce: String): Boolean {
            if (!NONCE_PATTERN.matches(nonce)) return false
            val unpadded = nonce.trimEnd('=').length
            val decodedBytes = unpadded * 6 / 8
            return decodedBytes in 16..500
        }

        fun reasonCodeFor(code: Int?): String = when (code) {
            null -> "play_integrity_request_failed"
            IntegrityErrorCode.API_NOT_AVAILABLE -> "play_integrity_api_not_available"
            IntegrityErrorCode.PLAY_STORE_NOT_FOUND -> "play_integrity_play_store_not_found"
            IntegrityErrorCode.NETWORK_ERROR -> "play_integrity_network_error"
            IntegrityErrorCode.PLAY_STORE_ACCOUNT_NOT_FOUND -> "play_integrity_play_store_account_not_found"
            IntegrityErrorCode.APP_NOT_INSTALLED -> "play_integrity_app_not_installed"
            IntegrityErrorCode.PLAY_SERVICES_NOT_FOUND -> "play_integrity_play_services_not_found"
            IntegrityErrorCode.APP_UID_MISMATCH -> "play_integrity_app_uid_mismatch"
            IntegrityErrorCode.TOO_MANY_REQUESTS -> "play_integrity_too_many_requests"
            IntegrityErrorCode.CANNOT_BIND_TO_SERVICE -> "play_integrity_cannot_bind_to_service"
            IntegrityErrorCode.NONCE_TOO_SHORT,
            IntegrityErrorCode.NONCE_TOO_LONG,
            IntegrityErrorCode.NONCE_IS_NOT_BASE64 -> "play_integrity_invalid_nonce"
            IntegrityErrorCode.GOOGLE_SERVER_UNAVAILABLE -> "play_integrity_google_server_unavailable"
            IntegrityErrorCode.PLAY_STORE_VERSION_OUTDATED -> "play_integrity_play_store_outdated"
            IntegrityErrorCode.PLAY_SERVICES_VERSION_OUTDATED -> "play_integrity_play_services_outdated"
            IntegrityErrorCode.CLOUD_PROJECT_NUMBER_IS_INVALID -> "play_integrity_cloud_project_invalid"
            IntegrityErrorCode.CLIENT_TRANSIENT_ERROR -> "play_integrity_transient_error"
            IntegrityErrorCode.INTERNAL_ERROR -> "play_integrity_internal_error"
            else -> "play_integrity_request_failed"
        }

        private fun describe(code: Int?, error: Exception): String {
            val reason = when (reasonCodeFor(code)) {
                "play_integrity_api_not_available" ->
                    "Play Integrity API is not available. Update Google Play Store and Google Play services."
                "play_integrity_play_store_not_found" ->
                    "Google Play Store is not installed on this device."
                "play_integrity_network_error" ->
                    "No network connection available for Play Integrity."
                "play_integrity_play_store_account_not_found" ->
                    "No Google Play Store account is signed in on this device."
                "play_integrity_app_not_installed" ->
                    "This app install is not known to Google Play."
                "play_integrity_play_services_not_found" ->
                    "Google Play services are not installed on this device."
                "play_integrity_app_uid_mismatch" ->
                    "The calling app UID does not match Package Manager."
                "play_integrity_too_many_requests" ->
                    "Too many Play Integrity requests. Try again later."
                "play_integrity_cannot_bind_to_service" ->
                    "Could not bind to the Play Store service."
                "play_integrity_invalid_nonce" ->
                    "Play Integrity rejected the challenge nonce format."
                "play_integrity_google_server_unavailable" ->
                    "Google Play Integrity servers are unavailable. Try again later."
                "play_integrity_play_store_outdated" ->
                    "Google Play Store needs to be updated."
                "play_integrity_play_services_outdated" ->
                    "Google Play services need to be updated."
                "play_integrity_cloud_project_invalid" ->
                    "The Google Cloud project number for Play Integrity is missing or invalid. " +
                        "Builds not installed from Google Play must set elixPlayIntegrityCloudProjectNumber."
                "play_integrity_transient_error" ->
                    "Temporary Play Integrity error. Try again."
                "play_integrity_internal_error" ->
                    "Internal Play Integrity error. Try again later."
                else -> "Play Integrity token request failed."
            }
            return if (code != null) "$reason (code $code)" else "$reason (${error.javaClass.simpleName})"
        }
    }
}
