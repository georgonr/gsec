/*
 * Copyright (c) 2026 gsec.
 *
 * SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
 * Please see LICENSE files in the repository root for full details.
 */

package io.element.android.libraries.matrix.api.permalink

import com.google.common.truth.Truth.assertThat
import org.junit.Test

/**
 * GSEC (D111): the geopot.eu link format of the shared spec (iOS, Android, web/desktop).
 */
class GsecPermalinksTest {
    @Test
    fun `user link`() {
        assertThat(GsecPermalinks.user("@alice:geopot.eu")).isEqualTo("https://geopot.eu/u/@alice:geopot.eu")
    }

    @Test
    fun `room alias link encodes the hash`() {
        assertThat(GsecPermalinks.roomAlias("#general:geopot.eu")).isEqualTo("https://geopot.eu/r/%23general:geopot.eu")
    }

    @Test
    fun `room id link with via`() {
        assertThat(GsecPermalinks.roomId("!AbCd:geopot.eu", listOf("geopot.eu"))).isEqualTo("https://geopot.eu/r/!AbCd:geopot.eu?via=geopot.eu")
        assertThat(GsecPermalinks.roomId("!AbCd:geopot.eu", listOf("geopot.eu", "matrix.org")))
            .isEqualTo("https://geopot.eu/r/!AbCd:geopot.eu?via=geopot.eu&via=matrix.org")
        assertThat(GsecPermalinks.roomId("!AbCd:geopot.eu")).isEqualTo("https://geopot.eu/r/!AbCd:geopot.eu")
    }

    @Test
    fun `event links`() {
        assertThat(GsecPermalinks.event("!AbCd:geopot.eu", "\$evtId", listOf("geopot.eu")))
            .isEqualTo("https://geopot.eu/r/!AbCd:geopot.eu/\$evtId?via=geopot.eu")
        // via only for room id links
        assertThat(GsecPermalinks.event("#general:geopot.eu", "\$evtId", listOf("geopot.eu")))
            .isEqualTo("https://geopot.eu/r/%23general:geopot.eu/\$evtId")
    }

    @Test
    fun `encoding is encodeURIComponent except for at, bang, dollar and colon`() {
        assertThat(GsecPermalinks.encode("@a/b+c=d:geopot.eu")).isEqualTo("@a%2Fb%2Bc%3Dd:geopot.eu")
        assertThat(GsecPermalinks.encode("#ä ö?&")).isEqualTo("%23%C3%A4%20%C3%B6%3F%26")
        assertThat(GsecPermalinks.encode("-_.!~*'()\$")).isEqualTo("-_.!~*'()\$")
        assertThat(GsecPermalinks.encode("\$abc+/def")).isEqualTo("\$abc%2B%2Fdef")
    }

    @Test
    fun `decode reverses encode`() {
        listOf("@a/b+c=d:geopot.eu", "#ä ö?&:geopot.eu", "\$abc+/def", "😀").forEach {
            assertThat(GsecPermalinks.decode(GsecPermalinks.encode(it))).isEqualTo(it)
        }
        // invalid escapes are kept
        assertThat(GsecPermalinks.decode("%zz%2")).isEqualTo("%zz%2")
    }

    @Test
    fun `parse round-trips every generated form`() {
        assertThat(GsecPermalinks.parse(GsecPermalinks.user("@alice:geopot.eu"))).isEqualTo(GsecPermalinks.Link.User("@alice:geopot.eu"))
        assertThat(GsecPermalinks.parse(GsecPermalinks.user("@it/sme:geopot.eu"))).isEqualTo(GsecPermalinks.Link.User("@it/sme:geopot.eu"))
        assertThat(GsecPermalinks.parse(GsecPermalinks.roomAlias("#general:geopot.eu")))
            .isEqualTo(GsecPermalinks.Link.Room("#general:geopot.eu"))
        assertThat(GsecPermalinks.parse(GsecPermalinks.roomId("!AbCd:geopot.eu", listOf("geopot.eu", "matrix.org"))))
            .isEqualTo(GsecPermalinks.Link.Room("!AbCd:geopot.eu", via = listOf("geopot.eu", "matrix.org")))
        assertThat(GsecPermalinks.parse(GsecPermalinks.event("!AbCd:geopot.eu", "\$evtId", listOf("geopot.eu"))))
            .isEqualTo(GsecPermalinks.Link.Room("!AbCd:geopot.eu", eventId = "\$evtId", via = listOf("geopot.eu")))
        assertThat(GsecPermalinks.parse(GsecPermalinks.event("#general:geopot.eu", "\$evtId")))
            .isEqualTo(GsecPermalinks.Link.Room("#general:geopot.eu", eventId = "\$evtId"))
    }

    @Test
    fun `parse accepts the fragment form`() {
        assertThat(GsecPermalinks.parse("https://geopot.eu/r/#general:geopot.eu")).isEqualTo(GsecPermalinks.Link.Room("#general:geopot.eu"))
        assertThat(GsecPermalinks.parse("https://geopot.eu/r/#general:geopot.eu/\$evt"))
            .isEqualTo(GsecPermalinks.Link.Room("#general:geopot.eu", eventId = "\$evt"))
        assertThat(GsecPermalinks.parse("https://geopot.eu/r/#general:geopot.eu?via=geopot.eu"))
            .isEqualTo(GsecPermalinks.Link.Room("#general:geopot.eu", via = listOf("geopot.eu")))
    }

    @Test
    fun `parse accepts www, http, upper case host and a trailing slash`() {
        assertThat(GsecPermalinks.parse("https://www.geopot.eu/u/@alice:geopot.eu")).isEqualTo(GsecPermalinks.Link.User("@alice:geopot.eu"))
        assertThat(GsecPermalinks.parse("http://example.org/u/@alice:geopot.eu/")).isEqualTo(GsecPermalinks.Link.User("@alice:geopot.eu"))
        assertThat(GsecPermalinks.parse("https://www.geopot.eu/r/%23general:geopot.eu")).isEqualTo(GsecPermalinks.Link.Room("#general:geopot.eu"))
        assertThat(GsecPermalinks.parse("https://geopot.eu/u/%40alice%3Ageopot.eu")).isEqualTo(GsecPermalinks.Link.User("@alice:geopot.eu"))
    }

    @Test
    fun `parse rejects other hosts, paths and identifiers`() {
        listOf(
            "https://app.geopot.eu/#/user/@alice:geopot.eu",
            "https://geopot.eu.evil.com/u/@alice:geopot.eu",
            "https://evil.com/u/@alice:geopot.eu",
            "https://geopot.eu/",
            "https://geopot.eu/download/",
            "https://geopot.eu/u/",
            "https://geopot.eu/u/alice:geopot.eu",
            "https://geopot.eu/r/",
            "https://geopot.eu/r/general:geopot.eu",
            "https://geopot.eu/r/!AbCd:geopot.eu/notAnEvent",
            "https://geopot.eu/r/!AbCd:geopot.eu/\$evt/extra",
            "matrix:u/alice:geopot.eu",
            "geopot.eu/u/@alice:geopot.eu",
        ).forEach {
            assertThat(GsecPermalinks.parse(it)).isNull()
        }
    }

    // GSEC (R-2701)
    @Test
    fun `community links`() {
        assertThat(GsecPermalinks.community("!Space:geopot.eu")).isEqualTo("https://geopot.eu/c/!Space:geopot.eu?via=geopot.eu")
        assertThat(GsecPermalinks.community("#klub:geopot.eu")).isEqualTo("https://geopot.eu/c/%23klub:geopot.eu?via=geopot.eu")
        assertThat(GsecPermalinks.parse("https://geopot.eu/c/!Space:geopot.eu?via=geopot.eu"))
            .isEqualTo(GsecPermalinks.Link.Room("!Space:geopot.eu", via = listOf("geopot.eu")))
        assertThat(GsecPermalinks.parse("https://www.geopot.eu/c/%23klub:geopot.eu")).isEqualTo(GsecPermalinks.Link.Room("#klub:geopot.eu"))
        assertThat(GsecPermalinks.parse("https://geopot.eu/c/#klub:geopot.eu")).isEqualTo(GsecPermalinks.Link.Room("#klub:geopot.eu"))
        assertThat(GsecPermalinks.parse("https://geopot.eu/c/")).isNull()
        assertThat(GsecPermalinks.parse("https://geopot.eu/c/klub")).isNull()
        assertThat(GsecPermalinks.parse("https://geopot.eu/c/!Space:geopot.eu/\$evt")).isNull()
    }
}
