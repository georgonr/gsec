/*
 * GSEC (R-2612, L2-02…L2-12): gsec L2 wire formats as a pure JVM module (no Android dependencies) — channels and
 * their discussion rooms, topics, checklists, folders, Saved messages and no-forwarding. A 1:1 port of the iOS gsec lab
 * codecs (gsec-ios lab/telegram: Components/GsecRooms, GsecContent/Checklist, GsecOrganize); the unit tests use the
 * same example JSON as the Swift tests, so both platforms read and write the same events.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
plugins {
    id("io.element.jvm-library")
    alias(libs.plugins.kotlin.serialization)
}

dependencies {
    api(libs.serialization.json)
    implementation(projects.libraries.core)

    testImplementation(libs.test.junit)
    testImplementation(libs.test.truth)
}
