/*
 * GSEC (D80): state of "Search in chat".
 */
package io.element.android.features.roomdetails.impl.gsec.search

import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.runtime.Immutable
import io.element.android.libraries.matrix.api.core.EventId
import kotlinx.collections.immutable.ImmutableList

@Immutable
data class GsecRoomSearchState(
    val roomName: String?,
    val queryState: TextFieldState,
    /** The query the [items] belong to (the field may already hold a newer one). */
    val searchedQuery: String,
    val items: ImmutableList<GsecRoomSearchItem>,
    val isLoading: Boolean,
    val endReached: Boolean,
    val isIndexing: Boolean,
    val eventSink: (GsecRoomSearchEvent) -> Unit,
)

@Immutable
data class GsecRoomSearchItem(
    val eventId: EventId,
    /** null = sent by me. */
    val senderName: String?,
    val text: String,
    val date: String,
)

sealed interface GsecRoomSearchEvent {
    data object LoadMore : GsecRoomSearchEvent
    data object Clear : GsecRoomSearchEvent
}
