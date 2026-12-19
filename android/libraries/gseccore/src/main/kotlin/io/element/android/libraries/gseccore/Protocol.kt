/*
 * GSEC (LORA-CORE): constants of the MeshCore companion protocol as implemented by the gSecCore firmware
 * (examples/companion_radio/MyMesh.cpp, MyMesh.h, src/MeshCore.h, src/helpers/BaseChatMesh.h). MyMesh.cpp wins over
 * docs/companion_protocol.md where they differ.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gseccore

object GSecCoreBle {
    /** Nordic UART service. */
    const val SERVICE = "6e400001-b5a3-f393-e0a9-e50e24dcca9e"

    /** Host → radio (one write = one frame). */
    const val RX = "6e400002-b5a3-f393-e0a9-e50e24dcca9e"

    /** Radio → host (one notification = one frame). */
    const val TX = "6e400003-b5a3-f393-e0a9-e50e24dcca9e"
    const val CCCD = "00002902-0000-1000-8000-00805f9b34fb"

    /** MTU requested on Android (frames are ≤ MAX_FRAME_SIZE 176 + ATT header). */
    const val MTU = 185
    /** Bluetooth LE name prefix of the gSecCore firmware; scans and the system picker accept only these radios. */
    const val NAME_PREFIX = "gSecCore-"
}

object GSecCoreProtocol {
    const val APP_NAME = "gsec"

    /** Sent in CMD_DEVICE_QUERY: ≥ 3 makes the radio use the *_MSG_RECV_V3 frames (with SNR). */
    const val APP_TARGET_VER = 3
    const val PUB_KEY_SIZE = 32
    const val PUB_KEY_PREFIX_SIZE = 6
    const val MAX_PATH_SIZE = 64
    const val NAME_FIELD_SIZE = 32

    /** Longest name the radio keeps (32-byte field incl. NUL). */
    const val MAX_NAME_BYTES = 31

    /** MAX_TEXT_LEN = 10 * CIPHER_BLOCK_SIZE (BaseChatMesh.h): longer direct texts are refused by the radio. */
    const val MAX_TEXT_LEN = 160
    const val CHANNEL_SECRET_SIZE = 16
    const val MAX_FRAME_SIZE = 176
    const val RESPONSE_TIMEOUT_MS = 5_000L
    const val OUT_PATH_UNKNOWN = 0xFF
    const val ADV_TYPE_CHAT = 1
    const val ADV_TYPE_REPEATER = 2
    const val ADV_TYPE_ROOM = 3
    const val ADV_TYPE_SENSOR = 4

    /** Contact flags bit 0 = favourite (ContactInfo.h isFav): the radio never overwrites it when full. */
    const val FLAG_FAVOURITE = 0x01

    /** SET_AUTOADD_CONFIG (spec §1.1, F2): bit 0 = overwrite the oldest non-favourite when full, bit 1 = auto-add type 1. */
    const val AUTOADD_CONFIG_GSEC = 0x03

    /** Largest `attempt` gsec uses (firmware allows more only with text ≤ 158 B). */
    const val MAX_ATTEMPT = 3
    const val TXT_TYPE_PLAIN = 0
    const val TXT_TYPE_SIGNED_PLAIN = 2

    /** Payload type ADVERT in the raw packet header (docs/packet_format.md): `(header >> 2) & 0x0F`. */
    const val PAYLOAD_TYPE_ADVERT = 4
}

object Cmd {
    const val APP_START = 1
    const val SEND_TXT_MSG = 2
    const val SEND_CHANNEL_TXT_MSG = 3
    const val GET_CONTACTS = 4
    const val GET_DEVICE_TIME = 5
    const val SET_DEVICE_TIME = 6
    const val SEND_SELF_ADVERT = 7
    const val SET_ADVERT_NAME = 8
    const val ADD_UPDATE_CONTACT = 9
    const val SYNC_NEXT_MESSAGE = 10
    const val SET_RADIO_PARAMS = 11
    const val RESET_PATH = 13
    const val REMOVE_CONTACT = 15
    const val EXPORT_CONTACT = 17
    const val IMPORT_CONTACT = 18
    const val GET_BATT_AND_STORAGE = 20
    const val DEVICE_QUERY = 22
    const val GET_CONTACT_BY_KEY = 30
    const val GET_CHANNEL = 31
    const val SET_CHANNEL = 32
    const val SET_OTHER_PARAMS = 38
    const val GET_ADVERT_PATH = 42
    const val SEND_PATH_DISCOVERY_REQ = 52
    const val SET_AUTOADD_CONFIG = 58
    const val GET_AUTOADD_CONFIG = 59
}

object Resp {
    const val OK = 0
    const val ERR = 1
    const val CONTACTS_START = 2
    const val CONTACT = 3
    const val END_OF_CONTACTS = 4
    const val SELF_INFO = 5
    const val SENT = 6
    const val CONTACT_MSG_RECV = 7
    const val CHANNEL_MSG_RECV = 8
    const val CURR_TIME = 9
    const val NO_MORE_MESSAGES = 10
    const val EXPORT_CONTACT = 11
    const val BATT_AND_STORAGE = 12
    const val DEVICE_INFO = 13
    const val DISABLED = 15
    const val CONTACT_MSG_RECV_V3 = 16
    const val CHANNEL_MSG_RECV_V3 = 17
    const val CHANNEL_INFO = 18
    const val ADVERT_PATH = 22
    const val AUTOADD_CONFIG = 25
    const val CHANNEL_DATA_RECV = 27
}

object Push {
    const val ADVERT = 0x80
    const val PATH_UPDATED = 0x81
    const val SEND_CONFIRMED = 0x82
    const val MSG_WAITING = 0x83
    const val LOG_RX_DATA = 0x88
    const val NEW_ADVERT = 0x8A
    const val PATH_DISCOVERY_RESPONSE = 0x8D
    const val CONTACT_DELETED = 0x8F
    const val CONTACTS_FULL = 0x90
}

object ErrCode {
    const val UNSUPPORTED_CMD = 1
    const val NOT_FOUND = 2
    const val TABLE_FULL = 3
    const val BAD_STATE = 4
    const val FILE_IO_ERROR = 5
    const val ILLEGAL_ARG = 6
}
