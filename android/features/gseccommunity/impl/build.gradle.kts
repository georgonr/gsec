import extension.setupDependencyInjection
import extension.testCommonDependencies

/*
 * GSEC (R-2701): gsec communities on Android — implementation (service, create screen, community sections of the space
 * screens, admins and member removal, auto-join of the announcements channel).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
plugins {
    id("io.element.android-compose-library")
    id("kotlin-parcelize")
}

android {
    namespace = "io.element.android.features.gseccommunity.impl"
    testOptions {
        unitTests {
            isIncludeAndroidResources = true
        }
    }
}

setupDependencyInjection()

dependencies {
    api(projects.features.gseccommunity.api)
    implementation(projects.features.gsecl2a.api)
    implementation(projects.libraries.architecture)
    implementation(projects.libraries.core)
    implementation(projects.libraries.di)
    implementation(projects.libraries.designsystem)
    implementation(projects.libraries.uiStrings)
    implementation(projects.libraries.androidutils)
    implementation(projects.libraries.matrix.api)
    implementation(projects.libraries.matrixui)
    implementation(libs.serialization.json)
    implementation(projects.services.toolbox.api)

    testCommonDependencies(libs, true)
    testImplementation(projects.libraries.matrix.test)
}
