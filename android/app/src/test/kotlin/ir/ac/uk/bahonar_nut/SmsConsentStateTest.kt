package ir.ac.uk.bahonar_nut

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SmsConsentStateTest {

    @Test
    fun consecutivePaymentsResetAndAdvanceGeneration() {
        var nowMs = 1_000L
        val state = SmsConsentState(clockMs = { nowMs })

        val firstStart = state.beginStart()
        assertEquals(SmsConsentState.StartAction.START_NEW, firstStart.action)
        assertEquals(1L, firstStart.generation)
        assertTrue(state.isInFlight)
        assertTrue(state.isSessionActive)
        assertFalse(state.isDialogOpen)
        assertTrue(state.onStartConfirmed(firstStart.generation))

        val firstDialog = state.tryClaimDialogLaunch()
        assertEquals(1L, firstDialog)
        assertFalse(state.isInFlight)
        assertFalse(state.isSessionActive)
        assertTrue(state.isDialogOpen)

        state.onDialogResult(1L, "رمز دوم: 123456")
        assertFalse(state.isInFlight)
        assertFalse(state.isDialogOpen)
        assertEquals("رمز دوم: 123456", state.consumePendingOtp())
        assertNull(state.consumePendingOtp())

        state.stop()

        nowMs += 5_000L
        val secondStart = state.beginStart()
        assertEquals(SmsConsentState.StartAction.START_NEW, secondStart.action)
        assertEquals(3L, secondStart.generation)
        assertTrue(state.isInFlight)
        assertFalse(state.isDialogOpen)

        val secondDialog = state.tryClaimDialogLaunch()
        assertEquals(3L, secondDialog)
        state.onDialogResult(3L, "رمز دوم: 654321")
        assertEquals("رمز دوم: 654321", state.consumePendingOtp())
    }

    @Test
    fun reusesActiveFreshRequestAndIgnoresWhileDialogOpen() {
        var nowMs = 10_000L
        val state = SmsConsentState(clockMs = { nowMs })

        val initial = state.beginStart()
        assertEquals(SmsConsentState.StartAction.START_NEW, initial.action)
        assertTrue(state.onStartConfirmed(initial.generation))

        nowMs += 30_000L
        val duplicateWhileInFlight = state.beginStart()
        assertEquals(SmsConsentState.StartAction.REUSE_ACTIVE, duplicateWhileInFlight.action)
        assertEquals(initial.generation, duplicateWhileInFlight.generation)

        val claimed = state.tryClaimDialogLaunch()
        assertEquals(initial.generation, claimed)

        val duplicateWhileOpen = state.beginStart()
        assertEquals(SmsConsentState.StartAction.IGNORE_DIALOG_OPEN, duplicateWhileOpen.action)
        assertEquals(initial.generation, duplicateWhileOpen.generation)
        assertNull(state.tryClaimDialogLaunch())
    }

    @Test
    fun refreshesAgingRequestUnackedStartAndTimedOutDialog() {
        var nowMs = 5_000L
        val state = SmsConsentState(clockMs = { nowMs })

        // Unacknowledged start is reused briefly, then refreshed after START_ACK_TIMEOUT_MS.
        val unacked = state.beginStart()
        assertEquals(SmsConsentState.StartAction.START_NEW, unacked.action)
        nowMs += SmsConsentState.START_ACK_TIMEOUT_MS - 1L
        assertEquals(SmsConsentState.StartAction.REUSE_ACTIVE, state.beginStart().action)
        nowMs += 1L
        val retriedUnacked = state.beginStart()
        assertEquals(SmsConsentState.StartAction.START_NEW, retriedUnacked.action)
        assertEquals(2L, retriedUnacked.generation)

        // Confirmed request is reused until REFRESH_THRESHOLD_MS, then refreshed before 5m expiry.
        assertTrue(state.onStartConfirmed(retriedUnacked.generation))
        nowMs += SmsConsentState.REFRESH_THRESHOLD_MS - 1L
        assertEquals(SmsConsentState.StartAction.REUSE_ACTIVE, state.beginStart().action)
        nowMs += 1L
        val refreshed = state.beginStart()
        assertEquals(SmsConsentState.StartAction.START_NEW, refreshed.action)
        assertEquals(3L, refreshed.generation)

        // Stuck open dialog resets after CONSENT_TIMEOUT_MS.
        assertEquals(3L, state.tryClaimDialogLaunch())
        nowMs += SmsConsentState.CONSENT_TIMEOUT_MS
        val afterDialogTimeout = state.beginStart()
        assertEquals(SmsConsentState.StartAction.START_NEW, afterDialogTimeout.action)
        assertEquals(4L, afterDialogTimeout.generation)
        assertTrue(state.isInFlight)
        assertFalse(state.isDialogOpen)
    }

    @Test
    fun staleTimeoutsBeforeAckAndBeforeMinValidWindowAreIgnored() {
        var nowMs = 100_000L
        val state = SmsConsentState(clockMs = { nowMs })

        val start = state.beginStart()
        assertEquals(SmsConsentState.StartAction.START_NEW, start.action)

        // GMS flushes expired prior requests synchronously BEFORE addOnSuccessListener fires.
        nowMs += 80L
        assertEquals(SmsConsentState.TimeoutOutcome.IGNORED_STALE, state.onTimeoutBroadcast())
        assertTrue(state.isInFlight)
        assertTrue(state.isSessionActive)

        // Confirm start; GMS later flushes an older orphan right before SUCCESS when SMS arrives.
        nowMs += 100L
        assertTrue(state.onStartConfirmed(start.generation))

        nowMs += 43_000L
        assertEquals(SmsConsentState.TimeoutOutcome.IGNORED_STALE, state.onTimeoutBroadcast())
        assertTrue(state.isInFlight)
        assertTrue(state.isSessionActive)

        // Still just under MIN_VALID_TIMEOUT_MS -> still stale.
        nowMs = 100_180L + SmsConsentState.MIN_VALID_TIMEOUT_MS - 1L
        assertEquals(SmsConsentState.TimeoutOutcome.IGNORED_STALE, state.onTimeoutBroadcast())
        assertTrue(state.isInFlight)

        // Trailing SUCCESS broadcast 6ms later claims the dialog immediately.
        nowMs += 6L
        assertEquals(start.generation, state.tryClaimDialogLaunch())
        assertTrue(state.isDialogOpen)
        assertFalse(state.isInFlight)
    }

    @Test
    fun eligibleTimeoutClearsInFlightWhileAllowingTrailingSuccess() {
        var nowMs = 1_000L
        val state = SmsConsentState(clockMs = { nowMs })

        val start = state.beginStart()
        assertTrue(state.onStartConfirmed(start.generation))

        nowMs += SmsConsentState.MIN_VALID_TIMEOUT_MS
        assertEquals(SmsConsentState.TimeoutOutcome.EXPIRED, state.onTimeoutBroadcast())
        assertFalse(state.isInFlight)
        assertTrue(state.isSessionActive)

        // Duplicate TIMEOUT right after EXPIRED is ignored (no double re-arm).
        assertEquals(SmsConsentState.TimeoutOutcome.IGNORED_INACTIVE, state.onTimeoutBroadcast())

        // A SUCCESS broadcast arriving milliseconds after the TIMEOUT is still captured!
        nowMs += 6L
        assertEquals(start.generation, state.tryClaimDialogLaunch())
        assertTrue(state.isDialogOpen)
        assertFalse(state.isSessionActive)
    }

    @Test
    fun eligibleTimeoutAllowsTrailingDeferredLaunchWhenPaused() {
        var nowMs = 1_000L
        val state = SmsConsentState(clockMs = { nowMs })

        val start = state.beginStart()
        assertTrue(state.onStartConfirmed(start.generation))

        nowMs += SmsConsentState.MIN_VALID_TIMEOUT_MS + 10_000L
        assertEquals(SmsConsentState.TimeoutOutcome.EXPIRED, state.onTimeoutBroadcast())
        assertEquals(start.generation, state.tryDeferConsentLaunch())
        assertTrue(state.hasPendingConsent)
        assertFalse(state.isSessionActive)
    }

    @Test
    fun stopInvalidatesPriorGenerationAndClearsPendingOtp() {
        val state = SmsConsentState(clockMs = { 1_000L })

        val first = state.beginStart()
        val claimed = state.tryClaimDialogLaunch()!!
        assertEquals(first.generation, claimed)

        state.stop()
        assertFalse(state.isCurrent(claimed))
        state.onDialogResult(claimed, "STALE_OTP")
        assertNull(state.consumePendingOtp())

        val second = state.beginStart()
        val secondClaimed = state.tryClaimDialogLaunch()!!
        state.onDialogResult(secondClaimed, "FRESH_OTP")
        state.stop()
        assertNull(state.consumePendingOtp())
        assertTrue(state.generation > second.generation)
    }

    @Test
    fun inSessionBeginStartPreservesPendingOtpAndPendingConsent() {
        val state = SmsConsentState(clockMs = { 5_000L })

        // Deferred consent intent must NOT be dropped by force=true (e.g. post-biometric).
        val first = state.beginStart()
        val deferredGen = state.tryDeferConsentLaunch()!!
        assertEquals(first.generation, deferredGen)

        val duringPendingConsent = state.beginStart(force = true)
        assertEquals(
            SmsConsentState.StartAction.IGNORE_PENDING_CONSENT,
            duringPendingConsent.action,
        )
        assertEquals(deferredGen, duringPendingConsent.generation)
        assertTrue(state.hasPendingConsent)

        assertTrue(state.tryClaimDeferredDialogLaunch(deferredGen))
        state.onDialogResult(deferredGen, "رمز پویا: 482915")
        assertTrue(state.hasPendingOtp())

        // Non-force start (e.g. AppLifecycleState.resumed racing onPostResume dispatch)
        // must neither arm a fresh GMS request nor discard pendingOtpMessage.
        val duringPendingOtp = state.beginStart(force = false)
        assertEquals(SmsConsentState.StartAction.IGNORE_PENDING_OTP, duringPendingOtp.action)
        assertFalse(state.isInFlight)
        assertTrue(state.hasPendingOtp())

        // Even an explicit force=true in the same session keeps the accepted OTP deliverable.
        val forced = state.beginStart(force = true)
        assertEquals(SmsConsentState.StartAction.START_NEW, forced.action)
        assertEquals("رمز پویا: 482915", state.consumePendingOtp())
    }

    @Test
    fun failuresAndBroadcastTerminalResetSessionCleanly() {
        val state = SmsConsentState(clockMs = { 1_000L })

        val first = state.beginStart()
        state.onStartFailed(first.generation)
        assertFalse(state.isInFlight)
        assertFalse(state.isSessionActive)
        assertFalse(state.isDialogOpen)

        val second = state.beginStart()
        assertEquals(SmsConsentState.StartAction.START_NEW, second.action)
        val dialogGen = state.tryClaimDialogLaunch()!!
        // Stale broadcast error must not clobber an open dialog.
        assertFalse(state.onBroadcastTerminal(dialogGen))
        assertTrue(state.isDialogOpen)
        state.onDialogLaunchFailed(dialogGen)
        assertFalse(state.isInFlight)
        assertFalse(state.isDialogOpen)

        val third = state.beginStart()
        assertEquals(SmsConsentState.StartAction.START_NEW, third.action)
        assertTrue(state.onBroadcastTerminal(third.generation))
        assertFalse(state.isInFlight)
        assertFalse(state.isSessionActive)
        assertFalse(state.isDialogOpen)
    }

    @Test
    fun forceStartRefreshesInFlightSessionUnlessDialogOpen() {
        val state = SmsConsentState(clockMs = { 2_000L })

        val initial = state.beginStart()
        assertEquals(SmsConsentState.StartAction.START_NEW, initial.action)
        assertEquals(1L, initial.generation)

        val forced = state.beginStart(force = true)
        assertEquals(SmsConsentState.StartAction.START_NEW, forced.action)
        assertEquals(2L, forced.generation)
        assertTrue(state.isInFlight)

        // Late failure/confirm from generation 1 must not clobber active generation 2.
        assertFalse(state.onStartConfirmed(initial.generation))
        state.onStartFailed(initial.generation)
        assertTrue(state.isInFlight)
        assertTrue(state.isCurrent(forced.generation))

        // While a dialog is actively open, force start must not stomp on it.
        assertEquals(2L, state.tryClaimDialogLaunch())
        val whileDialogOpen = state.beginStart(force = true)
        assertEquals(SmsConsentState.StartAction.IGNORE_DIALOG_OPEN, whileDialogOpen.action)
        assertEquals(2L, whileDialogOpen.generation)
    }

    @Test
    fun deferredConsentLaunchAndAbandonmentRecoverCleanly() {
        val state = SmsConsentState(clockMs = { 3_000L })

        // Case 1: Broadcast arrives while activity is paused -> defer and claim on resume.
        val first = state.beginStart()
        val deferredGen = state.tryDeferConsentLaunch()
        assertEquals(first.generation, deferredGen)
        assertFalse(state.isInFlight)
        assertFalse(state.isDialogOpen)
        assertTrue(state.hasPendingConsent)

        assertTrue(state.tryClaimDeferredDialogLaunch(deferredGen!!))
        assertFalse(state.hasPendingConsent)
        assertTrue(state.isDialogOpen)

        state.onDialogResult(deferredGen, "رمز پویا: 135790")
        assertEquals("رمز پویا: 135790", state.consumePendingOtp())

        // Case 2: Immediate claim pauses before startActivityForResult -> deferActiveLaunch -> resume -> abandoned.
        val second = state.beginStart()
        val claimedGen = state.tryClaimDialogLaunch()!!
        assertTrue(state.deferActiveLaunch(claimedGen))
        assertFalse(state.isDialogOpen)
        assertTrue(state.hasPendingConsent)

        assertTrue(state.tryClaimDeferredDialogLaunch(claimedGen))
        assertTrue(state.isDialogOpen)

        state.onDialogAbandoned(second.generation)
        assertFalse(state.isDialogOpen)
        assertFalse(state.isInFlight)
        assertFalse(state.hasPendingConsent)

        // Next start must immediately allocate a fresh active session.
        val next = state.beginStart()
        assertEquals(SmsConsentState.StartAction.START_NEW, next.action)
        assertTrue(state.isInFlight)
    }
}
