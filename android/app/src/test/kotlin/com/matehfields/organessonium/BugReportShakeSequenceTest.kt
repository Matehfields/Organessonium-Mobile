package com.matehfields.organessonium

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class BugReportShakeSequenceTest {
    @Test
    fun requiresTenDistinctPeaksAndDiscardsAnInterruptedSequence() {
        val sequence = BugReportShakeSequence()
        val start = 1_000_000_000L
        assertFalse(sequence.addPeak(start))
        assertFalse(sequence.addPeak(start + 50_000_000L))
        assertFalse(sequence.addPeak(start + 240_000_000L))

        val restarted = start + 1_200_000_000L
        repeat(9) { index ->
            assertFalse(sequence.addPeak(restarted + index * 200_000_000L))
        }
        val tenth = restarted + 9 * 200_000_000L
        assertTrue(sequence.addPeak(tenth))
        assertFalse(sequence.addPeak(tenth + 200_000_000L))
    }
}
