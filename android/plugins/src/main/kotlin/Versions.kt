/*
 * Copyright (c) 2025 Element Creations Ltd.
 * Copyright 2022-2025 New Vector Ltd.
 *
 * SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
 * Please see LICENSE files in the repository root for full details.
 */

import org.gradle.api.JavaVersion
import org.gradle.jvm.toolchain.JavaLanguageVersion

/**
 * Version codes are quite sensitive, because there is a mix between bundle and APKs.
 * Max versionCode allowed by the PlayStore (for information):
 * 2_100_000_000
 *
 * Also note that the versionCode is multiplied by 10 in app/build.gradle.kts:
 * ```
 * output.versionCode.set((output.versionCode.orNull ?: 0) * 10 + abiCode)
 * ```
 * We are using a CalVer-like approach to version the application. The version code is calculated as follows:
 * - 2 digits for the year
 * - 2 digits for the month
 * - 1 (or 2) digits for the release number
 * Note that the version codes need to be greater than the ones calculated for the previous releases, so we use
 * year on 4 digits for this internal value.
 * So for instance, the first release of Jan 2025 will have:
 * - the version name: 25.01.0
 * - the version code: 20250100a (202_501_00a) where `a` stands for the architecture code
 */

/**
 * Year of the version on 2 digits.
 * Do not update this value. it is updated by the release script.
 */
private const val versionYear = 27

/**
 * Month of the version on 2 digits. Value must be in [1,12].
 * Do not update this value. it is updated by the release script.
 */
private const val versionMonth = 1

/**
 * Release number in the month. Value must be in [0,99].
 * Do not update this value. it is updated by the release script.
 */
// GSEC (R-2612): gsec 26.12.0 (L2 features from gsec lab on every platform); 26.11.2 = D99..D103, 26.11.1 = D94..D97.
private const val versionReleaseNumber = 0

// GSEC (EDITIONS, b4): getters, not stored values — the Gradle daemon keeps this object between builds, and the
// edition / build number come from the environment of each build.
object Versions {
    /**
     * Base version code that will be set in the Android Manifest.
     * The value will be modified at build time to add the ABI code when APK are build.
     * AAB will have a ABI code of 0.
     * See comment above for the calculation method.
     */
    // GSEC: every build has its own number (CI: GSEC_BUILD_NUMBER = GitHub run number) and date (GSEC_BUILD_DATE,
    // YYYYMMDD). versionCode = (21_000_000 + build) * 10 + ABI, always above upstream's 202611xxx so it installs
    // over older gsec APKs. Shown in Settings → About as "26.11.2-b42+2026-11-15". See BUILD.md / DECISIONS D54.
    val GSEC_BUILD_NUMBER: Int get() = System.getenv("GSEC_BUILD_NUMBER")?.toIntOrNull() ?: 0
    val GSEC_BUILD_DATE: String get() = System.getenv("GSEC_BUILD_DATE")
        ?: java.time.LocalDate.now(java.time.ZoneOffset.UTC).format(java.time.format.DateTimeFormatter.BASIC_ISO_DATE)
    // GSEC (EDITIONS, b4): GSEC_EDITION=play → Google Play build (FCM only, no gSec push / UnifiedPush; LoRa included since b5);
    // anything else (default) → full (web download, Geopot OS). The full APKs get +1 000 000 000 on their version code
    // (app/build.gradle.kts), so a Play update can never replace an installed full edition.
    val GSEC_PLAY: Boolean get() = System.getenv("GSEC_EDITION") == "play"
    val GSEC_EDITION: String get() = if (GSEC_PLAY) "play" else "full"
    const val GSEC_FULL_VERSION_CODE_OFFSET = 1_000_000_000
    val VERSION_CODE get() = 21_000_000 + GSEC_BUILD_NUMBER
    private val UPSTREAM_VERSION_NAME get() = "$versionYear.${versionMonth.toString().padStart(2, '0')}.$versionReleaseNumber"
    // No spaces/parentheses: versionName is part of the User-Agent ("gsec/<versionName> (<device>; …)") and
    // servers take the device name from the first parentheses (D60).
    // GSEC (D120, R-2612): test builds for the "Testovacia verzia" channel of geopot.eu/download carry "-test" in the
    // versionName (GSEC_TEST=1, CI input "test"); sign-release.sh / upload-download.sh route them by this marker and
    // never to Google Play. Same app id, so it installs as an update over gsec — the build number (GitHub run number)
    // only grows, so its versionCode is higher than every earlier stable build.
    val GSEC_TEST: Boolean get() = System.getenv("GSEC_TEST") == "1"
    val VERSION_NAME get() = UPSTREAM_VERSION_NAME + (if (GSEC_TEST) "-test" else "") + "-b$GSEC_BUILD_NUMBER+" +
        "${GSEC_BUILD_DATE.substring(0, 4)}-${GSEC_BUILD_DATE.substring(4, 6)}-${GSEC_BUILD_DATE.substring(6, 8)}" + "-$GSEC_EDITION"

    /**
     * Compile SDK version. Must be updated when a new Android version is released.
     * When updating COMPILE_SDK, please also update BUILD_TOOLS_VERSION.
     */
    const val COMPILE_SDK = 37

    /**
     * Build tools version. Must be kept in sync with COMPILE_SDK.
     * The value is used by the release script.
     */
    @Suppress("unused")
    private const val BUILD_TOOLS_VERSION = "37.0.0"

    /**
     * Target SDK version. Should be kept up to date with COMPILE_SDK.
     */
    const val TARGET_SDK = 37

    /**
     * Minimum SDK version for FOSS builds.
     */
    private const val MIN_SDK_FOSS = 24

    /**
     * Minimum SDK version for Enterprise builds.
     */
    private const val MIN_SDK_ENTERPRISE = 33

    /**
     * minSdkVersion that will be set in the Android Manifest.
     */
    val minSdk = if (isEnterpriseBuild) MIN_SDK_ENTERPRISE else MIN_SDK_FOSS

    /**
     * Java version used for compilation.
     * Update this value when you want to use a newer Java version.
     */
    private const val JAVA_VERSION = 21

    val javaVersion: JavaVersion = JavaVersion.toVersion(JAVA_VERSION)
    val javaLanguageVersion: JavaLanguageVersion = JavaLanguageVersion.of(JAVA_VERSION)

    // Perform some checks on the values to avoid releasing with bad values
    init {
        require(versionMonth in 1..12) { "versionMonth must be in [1,12]" }
        require(versionReleaseNumber in 0..99) { "versionReleaseNumber must be in [0,99]" }
        require(BUILD_TOOLS_VERSION.startsWith(COMPILE_SDK.toString())) { "When updating COMPILE_SDK, please also update BUILD_TOOLS_VERSION" }
    }
}
