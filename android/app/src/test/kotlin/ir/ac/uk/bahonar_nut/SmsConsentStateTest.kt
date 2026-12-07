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
        assertFalse(state.isDialogOpen)

        val firstDialog = state.tryClaimDialogLaunch()
        assertEquals(1L, firstDialog)
        assertFalse(state.isInFlight)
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
    fun reusesActiveRequestAndIgnoresWhileDialogOpen() {
        val state = SmsConsentState(clockMs = { 10_000L })

        val initial = state.beginStart()
        assertEquals(SmsConsentState.StartAction.START_NEW, initial.action)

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
    fun timedOutSessionResetsAfter305Seconds() {
        var nowMs = 5_000L
        val state = SmsConsentState(clockMs = { nowMs })

        val first = state.beginStart()
        assertEquals(SmsConsentState.StartAction.START_NEW, first.action)
        assertEquals(1L, first.generation)

        nowMs += SmsConsentState.CONSENT_TIMEOUT_MS - 1L
        assertEquals(SmsConsentState.StartAction.REUSE_ACTIVE, state.beginStart().action)

        nowMs += 1L
        val afterTimeout = state.beginStart()
        assertEquals(SmsConsentState.StartAction.START_NEW, afterTimeout.action)
        assertEquals(2L, afterTimeout.generation)

        assertEquals(2L, state.tryClaimDialogLaunch())
        nowMs += SmsConsentState.CONSENT_TIMEOUT_MS
        val afterDialogTimeout = state.beginStart()
        assertEquals(SmsConsentState.StartAction.START_NEW, afterDialogTimeout.action)
        assertEquals(3L, afterDialogTimeout.generation)
        assertTrue(state.isInFlight)
        assertFalse(state.isDialogOpen)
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
    fun failuresAndBroadcastTerminalResetSessionCleanly() {
        val state = SmsConsentState(clockMs = { 1_000L })

        val first = state.beginStart()
        state.onStartFailed(first.generation)
        assertFalse(state.isInFlight)
        assertFalse(state.isDialogOpen)

        val second = state.beginStart()
        assertEquals(SmsConsentState.StartAction.START_NEW, second.action)
        val dialogGen = state.tryClaimDialogLaunch()!!
        state.onDialogLaunchFailed(dialogGen)
        assertFalse(state.isInFlight)
        assertFalse(state.isDialogOpen)

        val third = state.beginStart()
        assertEquals(SmsConsentState.StartAction.START_NEW, third.action)
        state.onBroadcastTerminal(third.generation)
        assertFalse(state.isInFlight)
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

        // Late failure from generation 1 must not clobber active generation 2.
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
