/*
 * Copyright (c) 2025 Element Creations Ltd.
 * Copyright 2025 New Vector Ltd.
 *
 * SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
 * Please see LICENSE files in the repository root for full details.
 */

package config

// GSEC: build-time configuration of the gsec client (homeserver lock lives in DefaultEnterpriseService).
object BuildTimeConfig {
    // GSEC (D85): the only account provider the app may connect to — Matrix server_name geopot.eu (user IDs
    // @name:geopot.eu), homeserver (client API + MAS) at chat.geopot.eu.
    const val GSEC_SERVER_NAME = "geopot.eu"
    const val GSEC_HOMESERVER_URL = "https://chat.geopot.eu"

    // GSEC: public source code of this AGPL fork, linked from the About screen.
    const val GSEC_SOURCE_URL = "https://github.com/georgonr/gsec-android"

    // GSEC: private branding (applicationId / app name).
    const val APPLICATION_ID = "eu.geopot.gsec"
    const val APPLICATION_NAME = "gSec"
    // GSEC: OAuth redirect scheme = reversed sub-domain of URL_WEBSITE host (app.geopot.eu).
    val METADATA_HOST_REVERSED: String? = "eu.geopot.app"
    val OAUTH_CLIENT_URL_PATH: String? = null
    // GSEC: no element.io URLs. Legal pages are expected on app.geopot.eu (same host as the OAuth client URI).
    val URL_WEBSITE: String? = "https://app.geopot.eu"
    // GSEC: OAuth logo_uri must be an image on the client_uri host (Element Web ships vector-icons/512.png).
    val URL_LOGO: String? = "https://app.geopot.eu/vector-icons/512.png"
    // GSEC: Settings > About > Copyright -> gsec terms page (bilingual SK/EN); the AGPL source link is separate.
    val URL_COPYRIGHT: String? = "https://app.geopot.eu/terms.html"
    val URL_ACCEPTABLE_USE: String? = "https://app.geopot.eu/terms.html"
    val URL_PRIVACY: String? = "https://app.geopot.eu/privacy.html"
    val URL_POLICY: String? = "https://app.geopot.eu/privacy.html"
    val SERVICES_MAPTILER_BASE_URL: String? = null
    val SERVICES_MAPTILER_APIKEY: String? = null
    val SERVICES_MAPTILER_LIGHT_MAPID: String? = null
    val SERVICES_MAPTILER_DARK_MAPID: String? = null
    val SERVICES_POSTHOG_HOST: String? = null
    val SERVICES_POSTHOG_APIKEY: String? = null
    val SERVICES_SENTRY_DSN: String? = null
    val SERVICES_SENTRY_DSN_RUST: String? = null
    // GSEC: no rageshake server (Element's rageshakes.element.io is not used).
    val BUG_REPORT_URL: String? = null
    val BUG_REPORT_APP_NAME: String? = null
    // gSec: FCM (Firebase project gsec-geopot) is switched by gsec/firebase-config.py — off until google-services.json
    // of gsec-geopot is available; then push goes only through gSec push (own ntfy at chat.geopot.eu/_gsec/up).
    // GSEC: Firebase Cloud Messaging is the only push provider (our own Firebase project "gsec-macet" and our own
    // Sygnal at chat.geopot.eu, event_id_only). UnifiedPush is removed so the app never asks for a second app.
    const val PUSH_CONFIG_INCLUDE_FIREBASE: Boolean = true
    const val PUSH_CONFIG_INCLUDE_UNIFIED_PUSH: Boolean = false

    // GSEC (A-PUSH): gsec push (built-in distributor, gsec's own ntfy server) in every flavour — notifications without
    // Google Play services; with them FCM stays the automatic choice.
    const val PUSH_CONFIG_INCLUDE_GSEC_PUSH: Boolean = true
    val PUSHER_APP_ID_RELEASE: String? = "eu.geopot.gsec"
    val PUSHER_APP_ID_DEBUG: String? = "eu.geopot.gsec.debug"
    val PUSHER_APP_ID_NIGHTLY: String? = "eu.geopot.gsec.nightly"
}
