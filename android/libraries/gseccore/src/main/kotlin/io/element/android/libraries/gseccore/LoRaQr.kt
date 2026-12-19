/*
 * GSEC (LORA-PHASE2): MeshCore QR codes and links (spec §5, docs/qr_codes.md):
 *   meshcore://contact/add?name=<N>&public_key=<64hex>&type=<t>
 *   meshcore://channel/add?name=<N>&secret=<32hex>      (region_scope is ignored)
 *   meshcore://<hex of a signed raw advert packet>      (read only → IMPORT_CONTACT)
 * Hex is generated lower case and read in any case; names are application/x-www-form-urlencoded UTF-8 (space = '+').
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gseccore

import java.net.URLDecoder
import java.net.URLEncoder

sealed interface LoRaQrPayload {
    data class Contact(val name: String, val publicKeyHex: String, val type: Int) : LoRaQrPayload

    data class Group(val name: String, val secretHex: String) : LoRaQrPayload

    class SignedAdvert(val raw: ByteArray) : LoRaQrPayload
}

object LoRaQr {
    private const val SCHEME = "meshcore://"

    private fun enc(s: String): String = URLEncoder.encode(s, Charsets.UTF_8.name())

    private fun dec(s: String): String = runCatching { URLDecoder.decode(s, Charsets.UTF_8.name()) }.getOrDefault(s)

    fun contact(name: String, publicKeyHex: String, type: Int = LoRaNodeType.Chat.value): String =
        "${SCHEME}contact/add?name=${enc(name)}&public_key=${publicKeyHex.lowercase()}&type=$type"

    fun group(name: String, secretHex: String): String = "${SCHEME}channel/add?name=${enc(name)}&secret=${secretHex.lowercase()}"

    private val hex64 = Regex("^[0-9a-fA-F]{64}$")
    private val hex32 = Regex("^[0-9a-fA-F]{32}$")
    private val hexAny = Regex("^([0-9a-fA-F]{2})+$")

    /** null = not a LoRa contact / group (show the "not a LoRa contact nor group" error). */
    fun parse(text: String): LoRaQrPayload? {
        val s = text.trim()
        if (!s.startsWith(SCHEME, ignoreCase = true)) return null
        val rest = s.substring(SCHEME.length)
        val pathEnd = rest.indexOf('?')
        val path = (if (pathEnd < 0) rest else rest.substring(0, pathEnd)).trimEnd('/').lowercase()
        val query = if (pathEnd < 0) emptyMap() else rest.substring(pathEnd + 1).split('&').mapNotNull { part ->
            val eq = part.indexOf('=')
            if (eq <= 0) null else part.substring(0, eq).lowercase() to dec(part.substring(eq + 1))
        }.toMap()
        return when (path) {
            "contact/add" -> {
                val key = query["public_key"]?.takeIf { hex64.matches(it) } ?: return null
                val type = query["type"]?.toIntOrNull() ?: LoRaNodeType.Chat.value
                LoRaQrPayload.Contact(query["name"].orEmpty(), key.lowercase(), type)
            }
            "channel/add" -> {
                val secret = query["secret"]?.takeIf { hex32.matches(it) } ?: return null
                LoRaQrPayload.Group(query["name"].orEmpty(), secret.lowercase())
            }
            else -> if (pathEnd < 0 && hexAny.matches(path) && path.length > 2 * GSecCoreProtocol.PUB_KEY_SIZE) {
                LoRaQrPayload.SignedAdvert(Hex.decode(path))
            } else {
                null
            }
        }
    }
}
