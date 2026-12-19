/*
 * GSEC (D99, LORA-CORE; LORA-PHASE2): the LoRa section pushed on the LoggedInFlowNode back stack (top level, like the
 * room directory) by entry points other than the home "LoRa" tab. It renders the same screens as the tab
 * (ui/LoRaTab.kt) with a back button on the root.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl

import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import com.bumble.appyx.core.modality.BuildContext
import com.bumble.appyx.core.node.Node
import com.bumble.appyx.core.plugin.Plugin
import dev.zacsweers.metro.Assisted
import dev.zacsweers.metro.AssistedInject
import io.element.android.annotations.ContributesNode
import io.element.android.features.lora.impl.ui.LoRaPresenter
import io.element.android.features.lora.impl.ui.LoRaTab
import io.element.android.features.lora.impl.ui.LoRaTabNavigation
import io.element.android.libraries.di.SessionScope

@ContributesNode(SessionScope::class)
@AssistedInject
class LoRaFlowNode(
    @Assisted buildContext: BuildContext,
    @Assisted plugins: List<Plugin>,
    private val presenter: LoRaPresenter,
    private val manager: LoRaManager,
) : Node(buildContext = buildContext, plugins = plugins) {
    @Composable
    override fun View(modifier: Modifier) {
        val navigation = remember { LoRaTabNavigation() }
        LoRaTab(
            state = presenter.present(),
            navigation = navigation,
            companion = manager.companion,
            contentPadding = PaddingValues(),
            onExit = ::navigateUp,
            modifier = modifier,
        )
    }
}
