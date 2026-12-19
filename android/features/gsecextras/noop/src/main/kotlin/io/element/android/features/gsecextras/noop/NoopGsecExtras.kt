/*
 * GSEC (EDITIONS, b4): play edition: the extras are absent (see features/gsecextras/noop/build.gradle.kts).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecextras.noop

import com.bumble.appyx.core.modality.BuildContext
import com.bumble.appyx.core.node.Node
import com.bumble.appyx.core.node.node
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesBinding
import dev.zacsweers.metro.Inject
import io.element.android.features.gsecextras.api.GsecExtraEntryPoint
import io.element.android.features.gsecextras.api.GsecExtraTabUi
import io.element.android.features.gsecextras.api.GsecExtrasService
import io.element.android.features.gsecextras.api.GsecHiddenEventIntake
import io.element.android.libraries.di.RoomScope
import io.element.android.libraries.di.SessionScope

/** Never reached in the play edition (no tab); an empty screen for a back stack saved by another edition. */
@ContributesBinding(AppScope::class)
@Inject
class NoopGsecExtraEntryPoint : GsecExtraEntryPoint {
    override fun createNode(parentNode: Node, buildContext: BuildContext): Node = node(buildContext) {}
}

@ContributesBinding(SessionScope::class)
@Inject
class NoopGsecExtrasService : GsecExtrasService by GsecExtrasService.None

@ContributesBinding(SessionScope::class)
@Inject
class NoopGsecExtraTabUi : GsecExtraTabUi by GsecExtraTabUi.None

@ContributesBinding(RoomScope::class)
@Inject
class NoopGsecHiddenEventIntake : GsecHiddenEventIntake by GsecHiddenEventIntake.None
