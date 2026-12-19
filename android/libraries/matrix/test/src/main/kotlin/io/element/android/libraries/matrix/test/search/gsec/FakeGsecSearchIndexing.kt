/*
 * GSEC (D80): test double of GsecSearchIndexing.
 */
package io.element.android.libraries.matrix.test.search.gsec

import io.element.android.libraries.matrix.api.search.gsec.GsecSearchIndexing
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

class FakeGsecSearchIndexing(
    private val sweepDue: Boolean = false,
) : GsecSearchIndexing {
    override val isIndexing: StateFlow<Boolean> = MutableStateFlow(false)
    override suspend fun runWhileVisible() = Unit
    override fun isSweepDue(): Boolean = sweepDue
    override suspend fun observe() = Unit
}
