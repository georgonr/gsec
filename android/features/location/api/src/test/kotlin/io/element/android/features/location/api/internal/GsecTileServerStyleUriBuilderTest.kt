/*
 * GSEC (D97)
 */
package io.element.android.features.location.api.internal

import com.google.common.truth.Truth.assertThat
import io.element.android.features.location.api.GsecMaps
import io.element.android.features.location.api.buildTimeMapTilerConfig
import org.junit.Test

class GsecTileServerStyleUriBuilderTest {
    @Test
    fun `gsec styles, no MapTiler`() {
        val config = buildTimeMapTilerConfig()!!
        val builder = GsecTileServerStyleUriBuilder()
        assertThat(builder.build(config, darkMode = false)).isEqualTo("https://app.geopot.eu/maps/styles/liberty")
        assertThat(builder.build(config, darkMode = true)).isEqualTo("https://app.geopot.eu/maps/styles/dark")
        assertThat(GsecMaps.ATTRIBUTION).isEqualTo("© OpenMapTiles © OpenStreetMap contributors")
    }
}
