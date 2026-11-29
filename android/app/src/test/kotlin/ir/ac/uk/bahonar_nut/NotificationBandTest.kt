package ir.ac.uk.bahonar_nut

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

/**
 * Holds the one notification id Kotlin owns to its own band.
 *
 * Android's `NotificationManager` keys a notification by its id alone, so an
 * id that lands inside one of the Dart bands lets that feature replace the
 * notification of a running foreground service — while the service keeps
 * running. The Dart side owns the bands (`lib/platform/notification_ids.dart`)
 * and asserts they are disjoint; this is the other half, and it covers the id
 * that is posted before any Dart side exists.
 */
class NotificationBandTest {

    /** The Dart bands, as documented in `notification_ids.dart`. */
    private val dartBands = listOf(
        "reminder digests" to 4101..4103,
        "hunt outcomes" to 4150..5149,
        "hunt refusals" to 5151..6150,
        "portal notices" to 6201..6749,
    )

    @Test
    fun `the foreground id matches the Dart registry`() {
        // Kept equal on purpose: the Kotlin side posts before Dart is
        // reachable, so the value cannot be passed across the channel.
        assertEquals(4001, HuntService.FOREGROUND_ID)
    }

    @Test
    fun `the foreground id is outside every Dart notification band`() {
        for ((name, band) in dartBands) {
            assertFalse(
                "FOREGROUND_ID ${HuntService.FOREGROUND_ID} falls inside $band ($name)",
                HuntService.FOREGROUND_ID in band,
            )
        }
    }
}
