/*
 * Copyright (c) 2025 Element Creations Ltd.
 * Copyright 2022-2025 New Vector Ltd.
 *
 * SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
 * Please see LICENSE files in the repository root for full details.
 */
plugins {
    id("io.element.jvm-library")
}

// GSEC (EDITIONS, b4): GsecEdition comes from src/gsecPlay or src/gsecFull (GSEC_EDITION, see Versions.kt)
kotlin {
    sourceSets.named("main") {
        kotlin.srcDir(if (Versions.GSEC_PLAY) "src/gsecPlay/kotlin" else "src/gsecFull/kotlin")
    }
}

dependencies {
    implementation(libs.coroutines.core)
    implementation(libs.serialization.json)
    implementation(libs.coroutines.test)
    testImplementation(libs.test.junit)
    testImplementation(libs.test.truth)
}
