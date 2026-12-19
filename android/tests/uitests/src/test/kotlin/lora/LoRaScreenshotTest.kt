/*
 * GSEC (LORA-PHASE2): the LoRa screens (mockups 01–09) in English, light, for the iPhone parity review. Run:
 * `./gradlew :tests:uitests:testDebugUnitTest --tests 'lora.LoRaScreenshotTest'`; images land in
 * tests/uitests/build/reports/paparazzi (no reference comparison).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package lora

import android.content.res.Configuration
import base.PaparazziPreviewRule
import base.ScreenshotTest
import com.google.testing.junit.testparameterinjector.TestParameter
import com.google.testing.junit.testparameterinjector.TestParameterInjector
import com.google.testing.junit.testparameterinjector.TestParameterValuesProvider
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import sergio.sastre.composable.preview.scanner.android.AndroidComposablePreviewScanner
import sergio.sastre.composable.preview.scanner.android.AndroidPreviewInfo
import sergio.sastre.composable.preview.scanner.core.preview.ComposablePreview

object LoRaPreviewProvider : TestParameterValuesProvider() {
    override fun provideValues(context: Context): List<ComposablePreview<AndroidPreviewInfo>> =
        AndroidComposablePreviewScanner()
            .scanPackageTrees("io.element.android.features.lora")
            .getPreviews()
            .filter { it.previewInfo.uiMode and Configuration.UI_MODE_NIGHT_MASK != Configuration.UI_MODE_NIGHT_YES }
}

@RunWith(TestParameterInjector::class)
class LoRaScreenshotTest(
    @TestParameter(valuesProvider = LoRaPreviewProvider::class)
    val preview: ComposablePreview<AndroidPreviewInfo>,
) {
    @get:Rule
    val paparazziRule = PaparazziPreviewRule.createFor(preview, locale = "en")

    @Test
    fun snapshot() {
        ScreenshotTest.runTest(paparazzi = paparazziRule, preview = preview, localeStr = "en")
    }
}
