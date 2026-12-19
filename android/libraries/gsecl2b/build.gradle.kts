/*
 * GSEC (R-2612): pure JVM codecs and engines of the gsec L2 features on Android — round video marker + voice trim (3),
 * scheduled messages (5), GIFs through the gsec proxy (9), local search normalisation (10), clear history (11) and custom
 * contact names (12). Wire formats are byte-compatible with the iOS packages GsecContent, GsecTools, GsecHistory and
 * GsecContacts (gsec-ios lab/telegram); the tests use the iOS example JSON.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
plugins {
    id("io.element.jvm-library")
}

dependencies {
    implementation(libs.coroutines.core)
    implementation(libs.serialization.json)

    testImplementation(libs.test.junit)
    testImplementation(libs.test.truth)
    testImplementation(libs.coroutines.test)
}
