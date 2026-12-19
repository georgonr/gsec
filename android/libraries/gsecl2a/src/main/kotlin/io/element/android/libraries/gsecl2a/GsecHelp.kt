/*
 * GSEC (R-2701-UX, C/H): the help in the app links to the documentation on the web — no duplicated text.
 *
 *   index  https://geopot.eu/docs/en/          ("Documentation")
 *   topic  https://geopot.eu/docs/en/<slug>    (the "Help" list, "More in Help" links)
 *   The app is English only, so the English documentation is always used.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gsecl2a


object GsecHelp {
    const val BASE_URL = "https://geopot.eu/docs/"

    /** The topics in the order of the help list (slugs of the docs site). */
    val TOPICS: List<String> = listOf(
        "first-steps",
        "account",
        "verification",
        "chats",
        "groups",
        "channels",
        "communities",
        "threads",
        "calls",
        "round-video",
        "screen-protection",
        "welcome",
        "lora",
        "notifications",
        "desktop-web",
        "install",
        "privacy",
        "faq",
        "changelog",
    ) // GSEC (EDITIONS, b5): LoRa help in both editions

    const val INDEX_URL = BASE_URL + "en/"

    fun indexUrl(): String = INDEX_URL

    fun topicUrl(slug: String): String = INDEX_URL + slug
}
