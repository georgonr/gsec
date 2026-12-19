import extension.setupDependencyInjection

/*
 * GSEC (EDITIONS, b4): the play edition's bindings of the extras API (features/gsecextras/api): nothing, no tab, no
 * service. Not an ":impl" module, so allFeaturesImpl() never adds it; app/build.gradle.kts adds it for GSEC_EDITION=play
 * instead of features/lora/impl.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
plugins {
    id("io.element.android-compose-library")
}

android {
    namespace = "io.element.android.features.gsecextras.noop"
}

setupDependencyInjection()

dependencies {
    api(projects.features.gsecextras.api)
    implementation(projects.libraries.architecture)
    implementation(projects.libraries.di)
    implementation(libs.appyx.core)
}
