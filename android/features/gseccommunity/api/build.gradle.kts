/*
 * GSEC (R-2701): gsec communities on Android (Matrix spaces with an announcements channel) — the API other features use
 * (home, space screens, room creation, app navigation): services, the space-screen extension points and the texts.
 * Wire formats live in libraries/gseccommunity.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
plugins {
    id("io.element.android-compose-library")
}

android {
    namespace = "io.element.android.features.gseccommunity.api"
}

dependencies {
    api(projects.libraries.gseccommunity)
    implementation(projects.libraries.architecture)
    implementation(projects.libraries.designsystem)
    api(projects.libraries.matrix.api)
    implementation(libs.coroutines.core)
}
