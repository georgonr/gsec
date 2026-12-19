/*
 * Copyright (c) 2025 Element Creations Ltd.
 * Copyright 2025 New Vector Ltd.
 *
 * SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
 * Please see LICENSE files in the repository root for full details.
 */

package io.element.android.features.home.impl

import androidx.annotation.StringRes
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.vectorResource
import io.element.android.compound.tokens.generated.CompoundIcons

enum class HomeNavigationBarItem(
    @StringRes
    val labelRes: Int,
) {
    // GSEC (NAV b71): the bar — Chats · Channels · LoRa
    Chats(
        labelRes = R.string.gsec_home_tab_chats
    ),

    // GSEC (NAV b71): Element's spaces tab is "Channels" — my communities and the channels outside them
    Spaces(
        labelRes = R.string.gsec_home_tab_channels
    ),

    // GSEC (NAV b71): LoRa (gSecCore) as a tab (features/lora draws its content)
    LoRa(
        labelRes = R.string.gsec_home_lora
    );

    @Composable
    fun icon(
        isSelected: Boolean,
    ) = when (this) {
        Chats -> if (isSelected) CompoundIcons.ChatSolid() else CompoundIcons.Chat()
        // GSEC (NAV b71): megaphone, three connected dots (as on iPhone)
        Spaces -> ImageVector.vectorResource(R.drawable.ic_gsec_tab_channels)
        LoRa -> ImageVector.vectorResource(R.drawable.ic_gsec_tab_lora)
    }

    companion object {
        // GSEC (EDITIONS, b5): the LoRa tab is in both editions
        val visibleEntries: List<HomeNavigationBarItem> = entries

        fun from(index: Int): HomeNavigationBarItem {
            return visibleEntries.firstOrNull { it.ordinal == index } ?: Chats
        }
    }
}
