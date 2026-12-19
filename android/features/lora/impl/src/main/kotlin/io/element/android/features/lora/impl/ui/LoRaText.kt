/*
 * GSEC (LORA-PHASE2): the texts of spec §12 built from times, routes and states — the same rules as the iPhone
 * (GSecCoreKit LoRaText). Strings come through LoRaStrings so the rules are testable without Android resources.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl.ui

import android.content.res.Resources
import androidx.annotation.PluralsRes
import androidx.annotation.StringRes
import io.element.android.features.lora.impl.R
import io.element.android.libraries.gseccore.LoRaMessageState
import io.element.android.libraries.gseccore.LoRaRoute
import io.element.android.libraries.gseccore.LoRaSignal
import io.element.android.libraries.gseccore.LoRaSignals
import io.element.android.libraries.gseccore.MessageRow
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.Locale
import kotlin.math.roundToInt

interface LoRaStrings {
    fun get(@StringRes id: Int, vararg args: Any): String

    fun plural(@PluralsRes id: Int, count: Int, vararg args: Any): String

    val decimalSeparator: Char
}

class ResourceLoRaStrings(private val resources: Resources, override val decimalSeparator: Char) : LoRaStrings {
    override fun get(id: Int, vararg args: Any): String = if (args.isEmpty()) resources.getString(id) else resources.getString(id, *args)

    override fun plural(id: Int, count: Int, vararg args: Any): String = resources.getQuantityString(id, count, *args)
}

class LoRaText(
    val strings: LoRaStrings,
    private val zone: ZoneId = ZoneId.systemDefault(),
) {
    private fun local(ms: Long): ZonedDateTime = Instant.ofEpochMilli(ms).atZone(zone)

    private fun day(ms: Long): LocalDate = local(ms).toLocalDate()

    private fun isToday(ms: Long, nowMs: Long) = day(ms) == day(nowMs)

    private fun isYesterday(ms: Long, nowMs: Long) = day(ms) == day(nowMs).minusDays(1)

    /** §12.4 "just now", "3 min ago", "5 h ago", "2 days ago (10 Dec)", "6 Dec", "not heard yet". */
    fun heard(heardAtMs: Long?, nowMs: Long): String {
        heardAtMs ?: return strings.get(R.string.gsec_lora_heard_never)
        val elapsed = (nowMs - heardAtMs).coerceAtLeast(0)
        if (elapsed < MINUTE_MS) return strings.get(R.string.gsec_lora_heard_now)
        if (elapsed < HOUR_MS) return strings.get(R.string.gsec_lora_heard_min, (elapsed / MINUTE_MS).toInt())
        if (elapsed < DAY_MS) return strings.get(R.string.gsec_lora_heard_hours, (elapsed / HOUR_MS).toInt())
        val days = (elapsed / DAY_MS).toInt()
        val date = shortDate(heardAtMs, nowMs)
        if (days < 7) return strings.plural(R.plurals.gsec_lora_heard_days, days, days, date)
        return strings.get(R.string.gsec_lora_heard_date, date)
    }

    /** §12.4 "direct", "via 2 repeaters", "route is found with the first message". */
    fun route(route: LoRaRoute): String = when (route) {
        LoRaRoute.Direct -> strings.get(R.string.gsec_lora_route_direct)
        is LoRaRoute.Hops -> strings.plural(R.plurals.gsec_lora_route_hops, route.count, route.count)
        LoRaRoute.Unknown -> strings.get(R.string.gsec_lora_route_unknown)
    }

    fun routeExplanation(route: LoRaRoute): String = when (route) {
        LoRaRoute.Direct -> strings.get(R.string.gsec_lora_profile_route_direct_expl)
        is LoRaRoute.Hops -> strings.plural(R.plurals.gsec_lora_profile_route_hops_expl, route.count, route.count)
        LoRaRoute.Unknown -> strings.get(R.string.gsec_lora_profile_route_unknown_expl)
    }

    /** „6. 12.“ this year, „6. 12. 2025“ otherwise (both languages). */
    fun shortDate(ms: Long, nowMs: Long): String {
        val d = local(ms)
        return if (d.year == local(nowMs).year) "${d.dayOfMonth}. ${d.monthValue}." else "${d.dayOfMonth}. ${d.monthValue}. ${d.year}"
    }

    /** Always 24-hour „HH:mm“. */
    fun clock(ms: Long): String {
        val d = local(ms)
        return String.format(Locale.ROOT, "%02d:%02d", d.hour, d.minute)
    }

    /** §12.3 today "HH:mm", yesterday "Yesterday", else the date. */
    fun conversationTime(ms: Long, nowMs: Long): String = when {
        isToday(ms, nowMs) -> clock(ms)
        isYesterday(ms, nowMs) -> strings.get(R.string.gsec_lora_yesterday)
        else -> shortDate(ms, nowMs)
    }

    /** The day header in a conversation. */
    fun dayHeader(ms: Long, nowMs: Long): String = when {
        isToday(ms, nowMs) -> strings.get(R.string.gsec_lora_today)
        isYesterday(ms, nowMs) -> strings.get(R.string.gsec_lora_yesterday)
        else -> shortDate(ms, nowMs)
    }

    fun isSameDay(a: Long, b: Long) = day(a) == day(b)

    /** §12.7 "today 14:29", "yesterday 9:05", else the date and time. */
    fun lastHeard(ms: Long?, nowMs: Long): String {
        ms ?: return strings.get(R.string.gsec_lora_heard_never)
        val time = clock(ms)
        return when {
            isToday(ms, nowMs) -> strings.get(R.string.gsec_lora_today_at, time)
            isYesterday(ms, nowMs) -> strings.get(R.string.gsec_lora_yesterday_at, time)
            else -> "${shortDate(ms, nowMs)} $time"
        }
    }

    /** §12.5 < 1 h „pred 12 min“, today „o 10:14“, else the date. */
    fun networkTime(ms: Long?, nowMs: Long): String? {
        ms ?: return null
        val elapsed = (nowMs - ms).coerceAtLeast(0)
        return when {
            elapsed < MINUTE_MS -> strings.get(R.string.gsec_lora_heard_now)
            elapsed < HOUR_MS -> strings.get(R.string.gsec_lora_heard_min, (elapsed / MINUTE_MS).toInt())
            isToday(ms, nowMs) -> strings.get(R.string.gsec_lora_time_at, clock(ms))
            else -> shortDate(ms, nowMs)
        }
    }

    /** „6,5“ / „6.5“. */
    fun decimal(value: Double): String = String.format(Locale.ROOT, "%.1f", value).replace('.', strings.decimalSeparator)

    fun signalWord(signal: LoRaSignal): String = strings.get(
        when (signal) {
            LoRaSignal.Strong -> R.string.gsec_lora_snr_strong
            LoRaSignal.Good -> R.string.gsec_lora_snr_good
            LoRaSignal.Weak -> R.string.gsec_lora_snr_weak
        }
    )

    fun signalText(signal: LoRaSignal): String = strings.get(
        when (signal) {
            LoRaSignal.Strong -> R.string.gsec_lora_signal_strong
            LoRaSignal.Good -> R.string.gsec_lora_signal_good
            LoRaSignal.Weak -> R.string.gsec_lora_signal_weak
        }
    )

    /** §12.10 "Radio reception" from the last SNR of 0x88 within 60 s: ≥ 5 good, ≥ 0 weak, else none. */
    fun reception(snr: Double?): LoRaReceptionState = when {
        snr == null -> LoRaReceptionState(strings.get(R.string.gsec_lora_reception_none), 0)
        snr >= 5 -> LoRaReceptionState(strings.get(R.string.gsec_lora_reception_good), 3)
        snr >= 0 -> LoRaReceptionState(strings.get(R.string.gsec_lora_reception_weak), 1)
        else -> LoRaReceptionState(strings.get(R.string.gsec_lora_reception_none), 0)
    }

    /** §3.1 the text under an outgoing bubble (null for received). */
    fun state(message: MessageRow, isReady: Boolean): String? = when (message.state) {
        LoRaMessageState.Queued -> strings.get(if (isReady) R.string.gsec_lora_state_sending else R.string.gsec_lora_state_queued)
        LoRaMessageState.Sending -> strings.get(R.string.gsec_lora_state_sending)
        LoRaMessageState.AwaitingAck -> strings.get(R.string.gsec_lora_state_awaiting, message.attempt + 1)
        LoRaMessageState.Delivered -> message.rttMs?.takeIf { it >= 3000 }?.let {
            strings.get(R.string.gsec_lora_state_delivered_in, (it / 1000.0).roundToInt())
        } ?: strings.get(R.string.gsec_lora_state_delivered)
        LoRaMessageState.Unconfirmed -> strings.get(R.string.gsec_lora_state_unconfirmed)
        LoRaMessageState.Failed -> strings.get(R.string.gsec_lora_state_failed_full)
        LoRaMessageState.Received -> null
        LoRaMessageState.SentGroup -> strings.get(R.string.gsec_lora_state_group_sent)
    }

    /** "24 characters left" / "Shorten the message by 3 characters". */
    fun counter(remaining: Int): String = if (remaining < 0) {
        strings.plural(R.plurals.gsec_lora_shorten_by, -remaining, -remaining)
    } else {
        strings.plural(R.plurals.gsec_lora_chars_left, remaining, remaining)
    }

    companion object {
        const val MINUTE_MS = 60_000L
        const val HOUR_MS = 3_600_000L
        const val DAY_MS = 86_400_000L

        fun signalBars(signal: LoRaSignal): Int = when (signal) {
            LoRaSignal.Strong -> 3
            LoRaSignal.Good -> 2
            LoRaSignal.Weak -> 1
        }

        fun signalOf(snr: Double): LoRaSignal = LoRaSignals.of(snr)
    }
}
