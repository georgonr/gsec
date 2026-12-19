/*
 * GSEC (EDITIONS, b4): neutral API of the full edition's extras (see GsecExtrasApi.kt).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
plugins {
    id("io.element.android-compose-library")
}

android {
    namespace = "io.element.android.features.gsecextras.api"
}

dependencies {
    implementation(projects.libraries.architecture)
    implementation(libs.coroutines.core)
}
