/*
 * GSEC (NAV b71, LORA-PHASE2): see GsecExtraTabUi. The tab content (screens like the iPhone) lives in ui/. The
 * tab's back stack is kept here (session scope), so it survives switching between the home tabs like the iPhone
 * NavigationStack.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl

import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import dev.zacsweers.metro.ContributesBinding
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import io.element.android.features.gsecextras.api.GsecExtraTabUi
import io.element.android.features.lora.impl.ui.LoRaPresenter
import io.element.android.features.lora.impl.ui.LoRaTab
import io.element.android.features.lora.impl.ui.LoRaTabNavigation
import io.element.android.libraries.di.SessionScope

@SingleIn(SessionScope::class)
@ContributesBinding(SessionScope::class)
@Inject
class DefaultGsecLoRaUi(
    private val presenter: LoRaPresenter,
    private val manager: LoRaManager,
) : GsecExtraTabUi {
    private val navigation = LoRaTabNavigation()

    @Composable
    override fun HomeTab(contentPadding: PaddingValues, modifier: Modifier) {
        LoRaTab(
            state = presenter.present(),
            navigation = navigation,
            companion = manager.companion,
            contentPadding = contentPadding,
            onExit = null,
            modifier = modifier,
        )
    }

    @Composable
    override fun isShowingSubScreen(): Boolean = navigation.stack.isNotEmpty()
}
