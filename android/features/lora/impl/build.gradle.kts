import extension.setupDependencyInjection
import extension.testCommonDependencies

/*
 * GSEC (LORA-CORE, LORA-PHASE2): gsec LoRa over gSecCore / MeshCore radios (companion protocol over Bluetooth LE,
 * Nordic UART): Android BLE transport, the app-wide radio manager with the LoRa engine, the SQLite store (spec §2),
 * the connected-device foreground service and Companion Device Manager, the per-account key cards and the LoRa tab.
 * Protocol, rules and the engine live in the pure JVM module libraries/gseccore.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
plugins {
    id("io.element.android-compose-library")
    id("kotlin-parcelize")
    alias(libs.plugins.sqldelight)
}

android {
    namespace = "io.element.android.features.lora.impl"
    testOptions {
        unitTests {
            isIncludeAndroidResources = true
        }
    }
}

setupDependencyInjection()

dependencies {
    api(projects.features.gsecextras.api)
    api(projects.libraries.gseccore)
    implementation(projects.libraries.architecture)
    implementation(projects.libraries.core)
    implementation(projects.libraries.di)
    implementation(projects.libraries.designsystem)
    implementation(projects.libraries.uiStrings)
    implementation(projects.libraries.androidutils)
    implementation(projects.libraries.matrix.api)
    implementation(projects.libraries.cryptography.api)
    implementation(projects.libraries.sessionStorage.api)
    implementation(projects.libraries.deeplink.api)
    implementation(projects.features.networkmonitor.api)
    implementation(projects.services.appnavstate.api)
    implementation(projects.services.toolbox.api)
    implementation(libs.accompanist.permission)
    implementation(projects.libraries.qrcode)
    implementation(libs.sqldelight.driver.android)
    implementation(libs.sqldelight.coroutines)
    implementation(libs.sqlite)

    testImplementation(libs.sqldelight.driver.jvm)

    testCommonDependencies(libs, true)
}

sqldelight {
    databases {
        create("LoRaDatabase") {
            packageName = "io.element.android.features.lora.impl.db"
        }
    }
}
