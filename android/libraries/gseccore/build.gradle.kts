/*
 * GSEC (LORA-CORE, LORA-PHASE2): gSecCore = MeshCore companion protocol (gsec fork of MeshCore v1.19.0) as a pure JVM module (no
 * Android dependencies): frame codec (byte-exact with examples/companion_radio/MyMesh.cpp of the gSecCore firmware),
 * the client state machine with its one-request-at-a-time queue, the Slovak preset, cards / channel events of gsec
 * rooms, hashtag / public channel keys, battery %, routing helpers and the per-account LoRa store.
 * The radio does all LoRa crypto itself; nothing here encrypts. Shared spec with iOS: lora-work/SPEC.md (LORA-CORE).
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
    implementation(libs.coroutines.core)

    testImplementation(libs.test.junit)
    testImplementation(libs.test.truth)
    testImplementation(libs.coroutines.test)
}
