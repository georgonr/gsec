/*
 * GSEC (A-PUSH): starts the stream service while an account uses gsec push and stops it when none does. Called at
 * pusher registration (every app start / login, via PushService.ensurePusherIsRegistered), on BOOT_COMPLETED and
 * MY_PACKAGE_REPLACED, and when an account switches provider or is removed.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.pushproviders.gsecpush

import android.content.Context
import android.content.Intent
import androidx.core.content.ContextCompat
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesBinding
import io.element.android.libraries.core.extensions.runCatchingExceptions
import io.element.android.libraries.di.annotations.ApplicationContext

interface GsecPushController {
    /** Runs the service (and makes it re-read the topics) when gsec push is in use, stops it otherwise. */
    fun sync()
}

@ContributesBinding(AppScope::class)
class DefaultGsecPushController(
    @ApplicationContext private val context: Context,
    private val store: GsecPushStore,
) : GsecPushController {
    override fun sync() {
        if (store.activeTopics().isEmpty()) {
            context.stopService(Intent(context, GsecPushService::class.java))
            return
        }
        val intent = Intent(context, GsecPushService::class.java).setAction(GsecPushService.ACTION_SYNC)
        runCatchingExceptions { ContextCompat.startForegroundService(context, intent) }
            // Android 12+ refuses a foreground service started from the background; the next app start, boot or
            // sticky restart starts it.
            .onFailure { GsecPushLog.w("stream service not started now", it) }
    }
}
