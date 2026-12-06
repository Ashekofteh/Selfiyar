package ir.ac.uk.bahonar_nut

/**
 * Thread-safe pure-JVM state machine guarding the Android SMS User Consent
 * request/broadcast/dialog lifecycle across consecutive top-up payments.
 */
class SmsConsentState(
    private val clockMs: () -> Long = { System.currentTimeMillis() },
) {
    enum class StartAction {
        START_NEW,
        REUSE_ACTIVE,
        IGNORE_DIALOG_OPEN,
    }

    data class StartDecision(
        val action: StartAction,
        val generation: Long,
    )

    var generation: Long = 0L
        private set

    var isInFlight: Boolean = false
        private set

    var isDialogOpen: Boolean = false
        private set

    var startedAtMs: Long = 0L
        private set

    var pendingOtpMessage: String? = null
        private set

    var pendingOtpGeneration: Long = 0L
        private set

    @Synchronized
    fun beginStart(): StartDecision {
        val now = clockMs()
        val elapsed = now - startedAtMs
        val isTimedOut = (isInFlight || isDialogOpen) && elapsed >= CONSENT_TIMEOUT_MS
        if (isTimedOut) {
            isInFlight = false
            isDialogOpen = false
        }

        if (isDialogOpen) {
            return StartDecision(StartAction.IGNORE_DIALOG_OPEN, generation)
        }
        if (isInFlight) {
            return StartDecision(StartAction.REUSE_ACTIVE, generation)
        }

        generation += 1L
        isInFlight = true
        isDialogOpen = false
        startedAtMs = now
        pendingOtpMessage = null
        pendingOtpGeneration = 0L
        return StartDecision(StartAction.START_NEW, generation)
    }

    @Synchronized
    fun onStartFailed(callGeneration: Long) {
        if (callGeneration == generation) {
            isInFlight = false
            isDialogOpen = false
        }
    }

    @Synchronized
    fun tryClaimDialogLaunch(expectedGeneration: Long? = null): Long? {
        if (expectedGeneration != null && expectedGeneration != generation) {
            return null
        }
        if (!isInFlight || isDialogOpen) {
            return null
        }
        isInFlight = false
        isDialogOpen = true
        return generation
    }

    @Synchronized
    fun onDialogLaunchFailed(dialogGeneration: Long) {
        if (dialogGeneration == generation) {
            isInFlight = false
            isDialogOpen = false
        }
    }

    @Synchronized
    fun onDialogResult(dialogGeneration: Long, message: String?) {
        if (dialogGeneration != generation) {
            return
        }
        isInFlight = false
        isDialogOpen = false
        if (!message.isNullOrEmpty()) {
            pendingOtpMessage = message
            pendingOtpGeneration = dialogGeneration
        }
    }

    @Synchronized
    fun consumePendingOtp(): String? {
        val message = pendingOtpMessage
        val messageGeneration = pendingOtpGeneration
        pendingOtpMessage = null
        pendingOtpGeneration = 0L
        if (message.isNullOrEmpty() || messageGeneration != generation) {
            return null
        }
        return message
    }

    @Synchronized
    fun onBroadcastTerminal(broadcastGeneration: Long = generation) {
        if (broadcastGeneration == generation) {
            isInFlight = false
            isDialogOpen = false
        }
    }

    @Synchronized
    fun stop() {
        generation += 1L
        isInFlight = false
        isDialogOpen = false
        startedAtMs = 0L
        pendingOtpMessage = null
        pendingOtpGeneration = 0L
    }

    @Synchronized
    fun isCurrent(expectedGeneration: Long): Boolean = expectedGeneration == generation

    companion object {
        const val CONSENT_TIMEOUT_MS: Long = 305_000L
    }
}
