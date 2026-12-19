/*
 * GSEC (R-2701-UX QA, Q4): the SDK's VerifiedUserHasUnsignedDevice refusal is recognised in its error text.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.matrix.api.room.gsec

import com.google.common.truth.Truth.assertThat
import io.element.android.libraries.matrix.api.room.gsec.community.GsecUnsignedDeviceException
import org.junit.Test

class GsecUnsignedDeviceExceptionTest {
    private val me = "@me:geopot.eu"

    @Test
    fun `own devices listed in the debug details`() {
        val text = "one or more verified users have unsigned devices " +
            "Encryption(SessionRecipientCollectionError(VerifiedUserHasUnsignedDevice({\"@me:geopot.eu\": [\"ABCDEFGH\"]})))"
        assertThat(GsecUnsignedDeviceException.fromErrorText(text, me)?.isOwnAccount).isTrue()
    }

    @Test
    fun `another member's devices`() {
        val text = "VerifiedUserHasUnsignedDevice({\"@ana:geopot.eu\": [\"XYZ\"]})"
        assertThat(GsecUnsignedDeviceException.fromErrorText(text, me)?.isOwnAccount).isFalse()
    }

    @Test
    fun `without the details own account is assumed`() {
        assertThat(GsecUnsignedDeviceException.fromErrorText("one or more verified users have unsigned devices", me)?.isOwnAccount).isTrue()
    }

    @Test
    fun `other errors are not it`() {
        assertThat(GsecUnsignedDeviceException.fromErrorText("HTTP 502 Bad Gateway", me)).isNull()
        assertThat(GsecUnsignedDeviceException.fromErrorText("VerifiedUserChangedIdentity([\"@ana:geopot.eu\"])", me)).isNull()
    }
}
