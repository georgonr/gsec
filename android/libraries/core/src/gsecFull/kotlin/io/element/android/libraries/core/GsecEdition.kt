/*
 * GSEC (EDITIONS, b4): which edition this build is: "play" (Google Play: FCM push only; LoRa included since b5) or "full" (web
 * download and Geopot OS). Chosen at build time by GSEC_EDITION (plugins/src/main/kotlin/Versions.kt).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.core

object GsecEdition {
    const val IS_PLAY: Boolean = false
}
