package ir.ac.uk.bahonar_nut

/**
 * Thread-safe pure-JVM state machine guarding the Android SMS User Consent
 * request/broadcast/dialog lifecycle across consecutive and retried top-up payments.
 *
 * Google Play Services `SmsRetriever.startSmsUserConsent(null)` appends a new
 * 5-minute request per invocation rather than cancelling prior pending entries,
 * consumes only one entry per matched SMS, and lazily flushes expired entries
 * as `CommonStatusCodes.TIMEOUT` broadcasts both synchronously during the next
 * `startSmsUserConsent(null)` call and right before dispatching `SUCCESS` on an
 * incoming SMS. This state machine distinguishes those stale timeouts from an
 * expiry of the active request, keeps the session open to catch a `SUCCESS`
 * arriving immediately after a timeout, avoids redundant re-registrations while
 * a fresh request is active, and prevents losing deferred consent intents or
 * undelivered OTPs across lifecycle transitions.
 */
class SmsConsentState(
    private val clockMs: () -> Long = { System.nanoTime() / 1_000_000L },
) {
    enum class StartAction {
        START_NEW,
        REUSE_ACTIVE,
        IGNORE_DIALOG_OPEN,
        IGNORE_PENDING_CONSENT,
        IGNORE_PENDING_OTP,
    }

    enum class TimeoutOutcome {
        /** No active session (or a dialog/deferred intent already owns it). */
        IGNORED_INACTIVE,

        /** Timeout arrived too early to belong to the current GMS request. */
        IGNORED_STALE,

        /** Current GMS request is old enough to have expired; re-arm required. */
        EXPIRED,
    }

    data class StartDecision(
        val action: StartAction,
        val generation: Long,
    )

    var generation: Long = 0L
        private set

    /**
     * Incremented only on [stop], grouping re-arms within a single payment
     * screen lifecycle so an accepted but not-yet-dispatched OTP is never
     * discarded by an in-session `beginStart` before `onPostResume` drains it.
     */
    var sessionId: Long = 0L
        private set

    /**
     * True while the active payment screen wants an incoming `SUCCESS`
     * broadcast (including the brief re-arm window after [TimeoutOutcome.EXPIRED]
     * in case Play Services dispatches `SUCCESS` milliseconds after sweeping an
     * older expired request for the same SMS).
     */
    var isSessionActive: Boolean = false
        private set

    var isInFlight: Boolean = false
        private set

    var startConfirmed: Boolean = false
        private set

    var isDialogOpen: Boolean = false
        private set

    var hasPendingConsent: Boolean = false
        private set

    var startedAtMs: Long = 0L
        private set

    var pendingOtpMessage: String? = null
        private set

    var pendingOtpGeneration: Long = 0L
        private set

    private var pendingOtpSessionId: Long = 0L

    private fun elapsedSinceStart(now: Long): Long =
        (now - startedAtMs).coerceAtLeast(0L)

    @Synchronized
    fun beginStart(force: Boolean = false): StartDecision {
        val now = clockMs()
        val elapsed = elapsedSinceStart(now)
        val isTimedOut =
            (isInFlight || isDialogOpen || hasPendingConsent) &&
                elapsed >= CONSENT_TIMEOUT_MS
        if (isTimedOut) {
            isInFlight = false
            startConfirmed = false
            isDialogOpen = false
            hasPendingConsent = false
            isSessionActive = false
        }

        if (isDialogOpen) {
            return StartDecision(StartAction.IGNORE_DIALOG_OPEN, generation)
        }
        if (hasPendingConsent) {
            return StartDecision(StartAction.IGNORE_PENDING_CONSENT, generation)
        }
        if (!force && !pendingOtpMessage.isNullOrEmpty() && pendingOtpSessionId == sessionId) {
            return StartDecision(StartAction.IGNORE_PENDING_OTP, generation)
        }

        val needsRefresh =
            elapsed >= REFRESH_THRESHOLD_MS ||
                (!startConfirmed && elapsed >= START_ACK_TIMEOUT_MS)
        if (isInFlight && !force && !needsRefresh) {
            return StartDecision(StartAction.REUSE_ACTIVE, generation)
        }

        generation += 1L
        isSessionActive = true
        isInFlight = true
        startConfirmed = false
        isDialogOpen = false
        hasPendingConsent = false
        startedAtMs = now
        return StartDecision(StartAction.START_NEW, generation)
    }

    @Synchronized
    fun onStartConfirmed(callGeneration: Long): Boolean {
        if (callGeneration != generation || !isInFlight) {
            return false
        }
        startConfirmed = true
        startedAtMs = clockMs()
        return true
    }

    @Synchronized
    fun onStartFailed(callGeneration: Long) {
        if (callGeneration == generation) {
            isSessionActive = false
            isInFlight = false
            startConfirmed = false
            isDialogOpen = false
            hasPendingConsent = false
        }
    }

    @Synchronized
    fun tryClaimDialogLaunch(expectedGeneration: Long? = null): Long? {
        if (expectedGeneration != null && expectedGeneration != generation) {
            return null
        }
        if ((!isInFlight && !isSessionActive) || isDialogOpen || hasPendingConsent) {
            return null
        }
        isSessionActive = false
        isInFlight = false
        startConfirmed = false
        hasPendingConsent = false
        isDialogOpen = true
        return generation
    }

    @Synchronized
    fun tryDeferConsentLaunch(expectedGeneration: Long? = null): Long? {
        if (expectedGeneration != null && expectedGeneration != generation) {
            return null
        }
        if ((!isInFlight && !isSessionActive) || isDialogOpen || hasPendingConsent) {
            return null
        }
        isSessionActive = false
        isInFlight = false
        startConfirmed = false
        hasPendingConsent = true
        return generation
    }

    @Synchronized
    fun deferActiveLaunch(expectedGeneration: Long): Boolean {
        if (expectedGeneration != generation || !isDialogOpen) {
            return false
        }
        isDialogOpen = false
        isInFlight = false
        startConfirmed = false
        isSessionActive = false
        hasPendingConsent = true
        return true
    }

    @Synchronized
    fun tryClaimDeferredDialogLaunch(expectedGeneration: Long): Boolean {
        if (expectedGeneration != generation || !hasPendingConsent || isDialogOpen) {
            return false
        }
        hasPendingConsent = false
        isInFlight = false
        startConfirmed = false
        isSessionActive = false
        isDialogOpen = true
        return true
    }

    @Synchronized
    fun onDialogLaunchFailed(dialogGeneration: Long) {
        if (dialogGeneration == generation) {
            isSessionActive = false
            isInFlight = false
            startConfirmed = false
            isDialogOpen = false
            hasPendingConsent = false
        }
    }

    @Synchronized
    fun onDialogAbandoned(dialogGeneration: Long) {
        if (dialogGeneration == generation && isDialogOpen) {
            isSessionActive = false
            isInFlight = false
            startConfirmed = false
            isDialogOpen = false
            hasPendingConsent = false
        }
    }

    @Synchronized
    fun onDialogResult(dialogGeneration: Long, message: String?) {
        if (dialogGeneration != generation) {
            return
        }
        isSessionActive = false
        isInFlight = false
        startConfirmed = false
        isDialogOpen = false
        hasPendingConsent = false
        if (!message.isNullOrEmpty()) {
            pendingOtpMessage = message
            pendingOtpGeneration = dialogGeneration
            pendingOtpSessionId = sessionId
        }
    }

    @Synchronized
    fun consumePendingOtp(): String? {
        val message = pendingOtpMessage
        val messageSession = pendingOtpSessionId
        pendingOtpMessage = null
        pendingOtpGeneration = 0L
        pendingOtpSessionId = 0L
        if (message.isNullOrEmpty() || messageSession != sessionId) {
            return null
        }
        return message
    }

    @Synchronized
    fun hasPendingOtp(): Boolean =
        !pendingOtpMessage.isNullOrEmpty() && pendingOtpSessionId == sessionId

    /**
     * Evaluates an incoming `CommonStatusCodes.TIMEOUT` broadcast.
     *
     * Because Google Play Services does not tag `SMS_RETRIEVED_ACTION` with a
     * request id and flushes expired prior requests both during subsequent
     * `startSmsUserConsent(null)` calls and right before dispatching `SUCCESS`
     * on a newly arrived SMS, any timeout arriving before the current request
     * is acknowledged or earlier than [MIN_VALID_TIMEOUT_MS] is ignored without
     * disturbing [isInFlight] or [isSessionActive].
     *
     * When a timeout is old enough to be genuine, [isInFlight] clears so the
     * caller can arm a fresh request, while [isSessionActive] stays `true` so
     * a `SUCCESS` broadcast trailing milliseconds behind the timeout is still
     * accepted.
     */
    @Synchronized
    fun onTimeoutBroadcast(broadcastGeneration: Long = generation): TimeoutOutcome {
        if (broadcastGeneration != generation || !isInFlight || isDialogOpen || hasPendingConsent) {
            return TimeoutOutcome.IGNORED_INACTIVE
        }
        val elapsed = elapsedSinceStart(clockMs())
        if (!startConfirmed || elapsed < MIN_VALID_TIMEOUT_MS) {
            return TimeoutOutcome.IGNORED_STALE
        }
        isInFlight = false
        startConfirmed = false
        return TimeoutOutcome.EXPIRED
    }

    @Synchronized
    fun onBroadcastTerminal(broadcastGeneration: Long = generation): Boolean {
        if (broadcastGeneration != generation || isDialogOpen || hasPendingConsent) {
            return false
        }
        val wasActive = isInFlight || isSessionActive
        isSessionActive = false
        isInFlight = false
        startConfirmed = false
        return wasActive
    }

    @Synchronized
    fun stop() {
        sessionId += 1L
        generation += 1L
        isSessionActive = false
        isInFlight = false
        startConfirmed = false
        isDialogOpen = false
        hasPendingConsent = false
        startedAtMs = 0L
        pendingOtpMessage = null
        pendingOtpGeneration = 0L
        pendingOtpSessionId = 0L
    }

    @Synchronized
    fun isCurrent(expectedGeneration: Long): Boolean = expectedGeneration == generation

    companion object {
        /** Upper bound after which any stuck in-flight/dialog/deferred state auto-resets. */
        const val CONSENT_TIMEOUT_MS: Long = 305_000L

        /**
         * Refresh an active GMS request if a caller asks to ensure consent once
         * 3.5 minutes have elapsed, leaving a 90-second cushion before GMS's
         * hard-coded 5-minute expiry.
         */
        const val REFRESH_THRESHOLD_MS: Long = 210_000L

        /**
         * Minimum age a confirmed GMS request must have before a `TIMEOUT`
         * broadcast is accepted as belonging to it (GMS timeouts are 5 minutes).
         */
        const val MIN_VALID_TIMEOUT_MS: Long = 240_000L

        /** If a prior GMS task has not acked within 10s, allow starting a fresh one. */
        const val START_ACK_TIMEOUT_MS: Long = 10_000L
    }
}
