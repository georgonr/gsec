/*
 * GSEC (A-PUSH)
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.pushproviders.gsecpush

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesTo

@ContributesTo(AppScope::class)
interface GsecPushBindings {
    fun inject(service: GsecPushService)
    fun inject(receiver: GsecPushBootReceiver)
}
