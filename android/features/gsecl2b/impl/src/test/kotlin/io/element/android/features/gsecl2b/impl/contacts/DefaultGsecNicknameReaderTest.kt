/*
 * GSEC (R-2701): the notifications read the same local copy of the custom names as the session (26.12 file name).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2b.impl.contacts

import com.google.common.truth.Truth.assertThat
import io.element.android.features.gsecl2b.impl.EncryptedTextFile
import org.junit.Test

class DefaultGsecNicknameReaderTest {
    @Test
    fun `the file name is the session's local copy and never contains the Matrix ID`() {
        val name = DefaultGsecNicknameReader.nicknameFileName("@alice:geopot.eu")
        assertThat(name).isEqualTo("nicknames-${EncryptedTextFile.accountStem("@alice:geopot.eu")}.json")
        assertThat(name).matches("nicknames-[0-9a-f]{16}\\.json")
        assertThat(DefaultGsecNicknameReader.nicknameFileName("@bob:geopot.eu")).isNotEqualTo(name)
    }
}
