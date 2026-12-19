/*
 * GSEC (D99, LORA-CORE): see GsecExtraEntryPoint.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl

import com.bumble.appyx.core.modality.BuildContext
import com.bumble.appyx.core.node.Node
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesBinding
import io.element.android.features.gsecextras.api.GsecExtraEntryPoint
import io.element.android.libraries.architecture.createNode

@ContributesBinding(AppScope::class)
class DefaultLoRaEntryPoint : GsecExtraEntryPoint {
    override fun createNode(parentNode: Node, buildContext: BuildContext): Node =
        parentNode.createNode<LoRaFlowNode>(buildContext)
}
