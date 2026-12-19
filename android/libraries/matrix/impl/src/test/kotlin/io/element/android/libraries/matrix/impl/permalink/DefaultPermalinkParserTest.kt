/*
 * Copyright (c) 2026 Element Creations Ltd.
 *
 * SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
 * Please see LICENSE files in the repository root for full details.
 */

package io.element.android.libraries.matrix.impl.permalink

import com.google.common.truth.Truth.assertThat
import io.element.android.libraries.matrix.api.core.EventId
import io.element.android.libraries.matrix.api.core.RoomAlias
import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.matrix.api.core.UserId
import io.element.android.libraries.matrix.api.core.toRoomIdOrAlias
import io.element.android.libraries.matrix.api.permalink.PermalinkData
import io.element.android.tests.testutils.robolectric.RobolectricTest
import kotlinx.collections.immutable.persistentListOf
import org.junit.Test

class DefaultPermalinkParserTest : RobolectricTest() {
    @Test
    fun `a matrix-to link to a user id with a slash is parsed as a user link`() {
        val result = createParser().parse("https://matrix.to/#/@it/sme:matrix.org")
        assertThat(result).isEqualTo(PermalinkData.UserLink(UserId("@it/sme:matrix.org")))
    }

    @Test
    fun `an escaped slash in a user id is parsed as a user link`() {
        val result = createParser().parse("https://matrix.to/#/@it%2Fsme:matrix.org")
        assertThat(result).isEqualTo(PermalinkData.UserLink(UserId("@it/sme:matrix.org")))
    }

    @Test
    fun `an element web link to a user id with a slash is parsed as a user link`() {
        val result = createParser().parse("https://app.element.io/#/user/@it/sme:matrix.org")
        assertThat(result).isEqualTo(PermalinkData.UserLink(UserId("@it/sme:matrix.org")))
    }

    @Test
    fun `a user id with a slash that is not a valid user id is not a user link`() {
        val result = createParser().parse("https://example.org/foo/@it/sme")
        assertThat(result).isInstanceOf(PermalinkData.FallbackLink::class.java)
    }

    // GSEC (D111): geopot.eu links

    @Test
    fun `gsec links to users are parsed`() {
        val expected = PermalinkData.UserLink(UserId("@alice:geopot.eu"))
        assertThat(createParser().parse("https://geopot.eu/u/@alice:geopot.eu")).isEqualTo(expected)
        assertThat(createParser().parse("https://www.geopot.eu/u/@alice:geopot.eu")).isEqualTo(expected)
        assertThat(createParser().parse("https://geopot.eu/u/@it%2Fsme:geopot.eu")).isEqualTo(PermalinkData.UserLink(UserId("@it/sme:geopot.eu")))
    }

    @Test
    fun `gsec links to rooms and events are parsed`() {
        assertThat(createParser().parse("https://geopot.eu/r/%23general:geopot.eu")).isEqualTo(
            PermalinkData.RoomLink(roomIdOrAlias = RoomAlias("#general:geopot.eu").toRoomIdOrAlias())
        )
        assertThat(createParser().parse("https://geopot.eu/r/#general:geopot.eu")).isEqualTo(
            PermalinkData.RoomLink(roomIdOrAlias = RoomAlias("#general:geopot.eu").toRoomIdOrAlias())
        )
        assertThat(createParser().parse("https://geopot.eu/r/#general:geopot.eu/\$evt")).isEqualTo(
            PermalinkData.RoomLink(roomIdOrAlias = RoomAlias("#general:geopot.eu").toRoomIdOrAlias(), eventId = EventId("\$evt"))
        )
        assertThat(createParser().parse("https://geopot.eu/r/!AbCd:geopot.eu?via=geopot.eu&via=matrix.org")).isEqualTo(
            PermalinkData.RoomLink(
                roomIdOrAlias = RoomId("!AbCd:geopot.eu").toRoomIdOrAlias(),
                viaParameters = persistentListOf("geopot.eu", "matrix.org"),
            )
        )
        assertThat(createParser().parse("https://geopot.eu/r/!AbCd:geopot.eu/\$evtId?via=geopot.eu")).isEqualTo(
            PermalinkData.RoomLink(
                roomIdOrAlias = RoomId("!AbCd:geopot.eu").toRoomIdOrAlias(),
                eventId = EventId("\$evtId"),
                viaParameters = persistentListOf("geopot.eu"),
            )
        )
    }

    @Test
    fun `gsec builder output round-trips through the parser`() {
        val builder = DefaultPermalinkBuilder()
        val parser = createParser()
        assertThat(parser.parse(builder.permalinkForUser(UserId("@alice:geopot.eu")).getOrThrow()))
            .isEqualTo(PermalinkData.UserLink(UserId("@alice:geopot.eu")))
        assertThat(parser.parse(builder.permalinkForRoomAlias(RoomAlias("#general:geopot.eu")).getOrThrow()))
            .isEqualTo(PermalinkData.RoomLink(roomIdOrAlias = RoomAlias("#general:geopot.eu").toRoomIdOrAlias()))
    }

    @Test
    fun `gsec builder outputs the gsec format`() {
        val builder = DefaultPermalinkBuilder()
        assertThat(builder.permalinkForUser(UserId("@alice:geopot.eu")).getOrThrow()).isEqualTo("https://geopot.eu/u/@alice:geopot.eu")
        assertThat(builder.permalinkForRoomAlias(RoomAlias("#general:geopot.eu")).getOrThrow()).isEqualTo("https://geopot.eu/r/%23general:geopot.eu")
    }

    @Test
    fun `invalid gsec links and other gsec pages are fallback links`() {
        listOf(
            "https://geopot.eu/u/@notauser",
            "https://geopot.eu/r/!AbCd:geopot.eu/notAnEvent",
            "https://geopot.eu/download/",
            "https://geopot.eu/",
        ).forEach {
            assertThat(createParser().parse(it)).isInstanceOf(PermalinkData.FallbackLink::class.java)
        }
    }

    // Old matrix.to links and matrix: URIs go through the Rust SDK (parseMatrixEntityFrom), which cannot be loaded in
    // JVM unit tests (no host binary); they are covered by the tests above for user ids with a slash, by
    // DefaultMatrixToConverterTest and verified on a device.

    @Test
    fun `old element-style app gsec links are still parsed`() {
        assertThat(createParser().parse("https://app.geopot.eu/#/user/@it/sme:geopot.eu"))
            .isEqualTo(PermalinkData.UserLink(UserId("@it/sme:geopot.eu")))
    }

    private fun createParser() = DefaultPermalinkParser(
        matrixToConverter = DefaultMatrixToConverter(),
    )
}
