/*
 * GSEC (D81): QR code device verification (standard Matrix "QR codes" flow, compatible with Element Web/Desktop).
 * Implemented by the SessionVerificationService of this app (RustSessionVerificationService); the verification screens
 * get it with `sessionVerificationService as? GsecQrVerification`. See docs/android-qr-verification.md.
 */
package io.element.android.libraries.matrix.api.verification.gsec

import kotlinx.coroutines.flow.StateFlow

interface GsecQrVerification {
    /** Progress of a QR code verification of the current request. */
    val gsecQrProgress: StateFlow<GsecQrProgress>

    /** QR roles possible with the other device; both false before the request is ready or if it only knows emoji. */
    suspend fun gsecQrOptions(): GsecQrOptions

    /** Binary QR data to show (byte mode), or null when the other device cannot scan. */
    suspend fun gsecGenerateQrCode(): ByteArray?

    /** The other device's QR code scanned with the camera. */
    suspend fun gsecScanQrCode(data: ByteArray): GsecQrScanResult

    /** The user confirmed that the other device shows a successful scan of our code. */
    suspend fun gsecConfirmQrScanned()

    /** Cancel code of the last cancelled request/emoji/QR flow (e.g. `m.timeout`, `m.user`, `m.key_mismatch`). */
    fun gsecLastCancelCode(): GsecCancelInfo?
}

data class GsecQrOptions(val canShowQrCode: Boolean, val canScanQrCode: Boolean) {
    val any: Boolean get() = canShowQrCode || canScanQrCode
}

data class GsecCancelInfo(val code: String, val cancelledByUs: Boolean)

sealed interface GsecQrScanResult {
    data object Started : GsecQrScanResult
    data object InvalidCode : GsecQrScanResult
    data object KeyMismatch : GsecQrScanResult
    data object NotApplicable : GsecQrScanResult
    data object Failed : GsecQrScanResult
}

sealed interface GsecQrProgress {
    data object None : GsecQrProgress

    /** The other device scanned our code: ask the user to confirm. */
    data object Scanned : GsecQrProgress

    /** We scanned their code: waiting for the other device to confirm. */
    data object Reciprocated : GsecQrProgress

    /** We confirmed their scan: finishing. */
    data object Confirmed : GsecQrProgress
    data object Done : GsecQrProgress
    data class Cancelled(val info: GsecCancelInfo) : GsecQrProgress
}
