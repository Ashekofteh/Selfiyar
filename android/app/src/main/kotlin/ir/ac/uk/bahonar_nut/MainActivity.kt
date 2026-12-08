package ir.ac.uk.bahonar_nut

import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import androidx.core.content.ContextCompat
import com.google.android.gms.auth.api.phone.SmsRetriever
import com.google.android.gms.common.api.CommonStatusCodes
import com.google.android.gms.common.api.Status
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    private var channel: MethodChannel? = null
    private var notifier: ReminderNotifier? = null
    private var alarms: AlarmScheduler? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val smsConsentState = SmsConsentState(clockMs = { SystemClock.elapsedRealtime() })
    private var activeDialogGeneration: Long = 0L
    private var pendingConsentIntent: Intent? = null
    private var pendingConsentGeneration: Long = 0L
    private var dialogLaunchWatchdog: Runnable? = null
    private var dialogPausedActivity = false
    private var isActivityResumed = false
    private var isSmsReceiverRegistered = false

    private val smsVerificationReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            // A broadcast receiver runs on the main looper. Any uncaught throwable here
            // (BadParcelableException, ClassCastException, ...) kills the process, so the
            // whole body is defensive: whatever happens, the consent session is reset and
            // the receiver is removed instead of crashing the app.
            try {
                if (SmsRetriever.SMS_RETRIEVED_ACTION != intent.action) return
                val extras = intent.extras
                if (extras == null) {
                    if (smsConsentState.onBroadcastTerminal()) {
                        unregisterSmsReceiver()
                        notifySmsConsentEnded("error")
                    }
                    return
                }
                // Unmarshalling parcelables needs the framework/app ClassLoader. Without it
                // Android throws BadParcelableException on the main thread when the extras
                // were written by Play Services.
                extras.classLoader = Status::class.java.classLoader

                val smsRetrieverStatus =
                    extras.safeParcelable<Status>(SmsRetriever.EXTRA_STATUS)
                when (smsRetrieverStatus?.statusCode) {
                    CommonStatusCodes.SUCCESS -> {
                        val consentIntent =
                            extras.safeParcelable<Intent>(SmsRetriever.EXTRA_CONSENT_INTENT)
                        if (consentIntent == null || isFinishing || isDestroyed) {
                            Log.w(TAG, "SMS_RETRIEVED SUCCESS had null consentIntent or finishing activity")
                            if (smsConsentState.onBroadcastTerminal()) {
                                unregisterSmsReceiver()
                                notifySmsConsentEnded("error")
                            }
                            return
                        }
                        val uriGrants = Intent.FLAG_GRANT_READ_URI_PERMISSION or
                            Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                        consentIntent.flags = consentIntent.flags and uriGrants.inv()

                        if (!isActivityResumed) {
                            val deferredGen = smsConsentState.tryDeferConsentLaunch()
                                ?: return
                            // Unregister only after claiming so an unrelated/stale broadcast
                            // cannot tear down an active session.
                            unregisterSmsReceiver()
                            pendingConsentIntent = consentIntent
                            pendingConsentGeneration = deferredGen
                            return
                        }

                        val claimedGeneration = smsConsentState.tryClaimDialogLaunch()
                            ?: return
                        unregisterSmsReceiver()
                        mainHandler.post {
                            launchConsentDialog(consentIntent, claimedGeneration)
                        }
                    }
                    CommonStatusCodes.TIMEOUT -> {
                        // Play Services appends a queue entry per startSmsUserConsent(null) call
                        // and lazily flushes expired prior entries as TIMEOUT both during the next
                        // startSmsUserConsent(null) call and milliseconds before dispatching SUCCESS
                        // on a newly arrived SMS. Ignore stale timeouts completely, and even on an
                        // eligible expiry keep the receiver registered while Dart re-arms so a
                        // trailing SUCCESS broadcast for the same SMS is not dropped.
                        when (smsConsentState.onTimeoutBroadcast()) {
                            SmsConsentState.TimeoutOutcome.IGNORED_STALE -> {
                                Log.d(TAG, "Ignoring stale SMS User Consent TIMEOUT broadcast")
                            }
                            SmsConsentState.TimeoutOutcome.EXPIRED -> {
                                notifySmsConsentEnded("timeout")
                            }
                            SmsConsentState.TimeoutOutcome.IGNORED_INACTIVE -> Unit
                        }
                    }
                    else -> {
                        Log.w(
                            TAG,
                            "SMS_RETRIEVED ended with status=${smsRetrieverStatus?.statusCode}",
                        )
                        if (smsConsentState.onBroadcastTerminal()) {
                            unregisterSmsReceiver()
                            notifySmsConsentEnded("error")
                        }
                    }
                }
            } catch (t: Throwable) {
                Log.w(TAG, "Error handling SMS_RETRIEVED broadcast", t)
                if (smsConsentState.onBroadcastTerminal()) {
                    unregisterSmsReceiver()
                    notifySmsConsentEnded("error")
                }
            }
        }
    }

    /**
     * Reads a parcelable from the bundle without ever throwing.
     *
     * Wrong ClassLoaders and unexpected types surface as BadParcelableException or
     * ClassCastException, both of which must not escape a broadcast receiver.
     */
    private inline fun <reified T : android.os.Parcelable> Bundle.safeParcelable(
        key: String,
    ): T? = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            getParcelable(key, T::class.java)
        } else {
            @Suppress("DEPRECATION")
            getParcelable(key)
        }
    } catch (_: Throwable) {
        null
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val notifier = ReminderNotifier(this)
        val alarms = AlarmScheduler(this)
        this.notifier = notifier
        this.alarms = alarms

        val initialDeepLink = intent.getStringExtra(ReminderNotifier.EXTRA_DEEP_LINK)
        if (initialDeepLink != null) {
            pendingInitialDeepLink = initialDeepLink
            intent.removeExtra(ReminderNotifier.EXTRA_DEEP_LINK)
        }

        channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL_NAME,
        ).also { methodChannel ->
            methodChannel.setMethodCallHandler(
                PlatformChannel(this, notifier, alarms),
            )
        }

        PlatformChannelMessenger.attach(channel!!, notifier, alarms)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        // A notification tap arrives here when the activity is already running.
        val deepLink = intent.getStringExtra(ReminderNotifier.EXTRA_DEEP_LINK)
        if (deepLink != null) {
            channel?.invokeMethod("deepLink", deepLink)
        }
    }

    override fun onResume() {
        super.onResume()
        isActivityResumed = true
    }

    override fun onPostResume() {
        super.onPostResume()
        isActivityResumed = true
        if (maybeLaunchDeferredConsent()) {
            return
        }
        if (smsConsentState.isDialogOpen && dialogPausedActivity) {
            // Consent dialog paused us and returned without calling onActivityResult.
            cancelDialogLaunchWatchdog()
            dialogPausedActivity = false
            val abandonedGen = activeDialogGeneration
            activeDialogGeneration = 0L
            smsConsentState.onDialogAbandoned(abandonedGen)
            notifySmsConsentEnded("abandoned")
        }
        schedulePendingOtpDispatch()
    }

    override fun onPause() {
        isActivityResumed = false
        if (smsConsentState.isDialogOpen && activeDialogGeneration != 0L) {
            dialogPausedActivity = true
            cancelDialogLaunchWatchdog()
        }
        super.onPause()
    }

    private fun maybeLaunchDeferredConsent(): Boolean {
        val deferredIntent = pendingConsentIntent ?: return false
        val deferredGeneration = pendingConsentGeneration
        pendingConsentIntent = null
        pendingConsentGeneration = 0L
        if (smsConsentState.tryClaimDeferredDialogLaunch(deferredGeneration)) {
            mainHandler.post {
                launchConsentDialog(deferredIntent, deferredGeneration)
            }
            return true
        }
        return false
    }

    private fun cancelDialogLaunchWatchdog() {
        dialogLaunchWatchdog?.let { mainHandler.removeCallbacks(it) }
        dialogLaunchWatchdog = null
    }

    private fun scheduleDialogLaunchWatchdog(expectedGeneration: Long) {
        cancelDialogLaunchWatchdog()
        val watchdog = Runnable {
            dialogLaunchWatchdog = null
            if (smsConsentState.isCurrent(expectedGeneration) &&
                smsConsentState.isDialogOpen &&
                !dialogPausedActivity &&
                isActivityResumed &&
                hasWindowFocus() &&
                !isFinishing &&
                !isDestroyed
            ) {
                Log.w(TAG, "SMS consent dialog never took focus; recovering session")
                activeDialogGeneration = 0L
                smsConsentState.onDialogAbandoned(expectedGeneration)
                notifySmsConsentEnded("launch_failed")
            }
        }
        dialogLaunchWatchdog = watchdog
        mainHandler.postDelayed(watchdog, DIALOG_LAUNCH_WATCHDOG_MS)
    }

    fun protectAttachedWebViews(): Int =
        WebViewGuard.protectAttachedWebViews(window?.decorView) { didCrash ->
            mainHandler.post {
                if (!isFinishing && !isDestroyed) {
                    try {
                        channel?.invokeMethod("onWebViewRendererGone", didCrash)
                    } catch (e: Exception) {
                        Log.w("MainActivity", "Failed to dispatch onWebViewRendererGone", e)
                    }
                }
            }
        }

    fun cleanupPaymentWebViews() {
        WebViewGuard.cleanupPaymentWebViews(this)
    }

    private fun launchConsentDialog(consentIntent: Intent, claimedGeneration: Long) {
        if (!smsConsentState.isCurrent(claimedGeneration) ||
            isFinishing ||
            isDestroyed
        ) {
            smsConsentState.onDialogLaunchFailed(claimedGeneration)
            return
        }
        if (!isActivityResumed) {
            if (smsConsentState.deferActiveLaunch(claimedGeneration)) {
                pendingConsentIntent = consentIntent
                pendingConsentGeneration = claimedGeneration
            }
            return
        }
        try {
            protectAttachedWebViews()
            WebViewGuard.cancelAutofillAndIme(this)
            val uriGrants = Intent.FLAG_GRANT_READ_URI_PERMISSION or
                Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            consentIntent.flags = consentIntent.flags and uriGrants.inv()
            activeDialogGeneration = claimedGeneration
            dialogPausedActivity = false
            startActivityForResult(consentIntent, SMS_CONSENT_REQUEST)
            scheduleDialogLaunchWatchdog(claimedGeneration)
        } catch (e: Throwable) {
            Log.w(TAG, "Failed to launch SMS consent dialog", e)
            cancelDialogLaunchWatchdog()
            activeDialogGeneration = 0L
            dialogPausedActivity = false
            smsConsentState.onDialogLaunchFailed(claimedGeneration)
            notifySmsConsentEnded("launch_failed")
        }
    }

    private fun notifySmsConsentEnded(reason: String) {
        mainHandler.post {
            if (isFinishing || isDestroyed) return@post
            try {
                channel?.invokeMethod("onSmsConsentEnded", reason)
            } catch (e: Exception) {
                Log.w("MainActivity", "Failed to dispatch onSmsConsentEnded", e)
            }
        }
    }

    private fun schedulePendingOtpDispatch() {
        mainHandler.post {
            if (!isActivityResumed || isFinishing || isDestroyed) {
                return@post
            }
            val message = smsConsentState.consumePendingOtp() ?: return@post
            try {
                channel?.invokeMethod("onOtpSmsReceived", message)
            } catch (e: Exception) {
                Log.w("MainActivity", "Failed to dispatch onOtpSmsReceived", e)
            }
        }
    }

    fun registerSmsReceiver(): Boolean {
        if (isSmsReceiverRegistered) return true
        val intentFilter = IntentFilter(SmsRetriever.SMS_RETRIEVED_ACTION)
        return try {
            ContextCompat.registerReceiver(
                this,
                smsVerificationReceiver,
                intentFilter,
                SmsRetriever.SEND_PERMISSION,
                null,
                ContextCompat.RECEIVER_EXPORTED,
            )
            isSmsReceiverRegistered = true
            true
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to register SMS receiver", t)
            isSmsReceiverRegistered = false
            false
        }
    }

    fun unregisterSmsReceiver() {
        if (!isSmsReceiverRegistered) return
        try {
            unregisterReceiver(smsVerificationReceiver)
        } catch (_: Throwable) {}
        isSmsReceiverRegistered = false
    }

    fun stopSmsUserConsent() {
        cancelDialogLaunchWatchdog()
        pendingConsentIntent = null
        pendingConsentGeneration = 0L
        dialogPausedActivity = false
        smsConsentState.stop()
        activeDialogGeneration = 0L
        unregisterSmsReceiver()
    }

    fun startSmsUserConsent(rawResult: MethodChannel.Result, force: Boolean = false) {
        // The Dart side may call this concurrently (e.g. screen rebuilt while a previous
        // request is in flight) and Play Services may answer late. Replying twice to a
        // MethodChannel.Result throws `IllegalStateException: Reply already submitted`
        // on the main thread and crashes the app, so every reply goes through a claim.
        val result = SingleReplyResult(rawResult)
        val decision = smsConsentState.beginStart(force = force)
        when (decision.action) {
            SmsConsentState.StartAction.IGNORE_DIALOG_OPEN -> {
                result.success(true)
                return
            }
            SmsConsentState.StartAction.IGNORE_PENDING_CONSENT -> {
                if (isActivityResumed) {
                    maybeLaunchDeferredConsent()
                }
                result.success(true)
                return
            }
            SmsConsentState.StartAction.IGNORE_PENDING_OTP -> {
                if (isActivityResumed) {
                    schedulePendingOtpDispatch()
                }
                result.success(true)
                return
            }
            SmsConsentState.StartAction.REUSE_ACTIVE -> {
                if (!registerSmsReceiver()) {
                    smsConsentState.onStartFailed(decision.generation)
                    result.error("SMS_RETRIEVER_ERROR", "Failed to register SMS receiver", null)
                    return
                }
                result.success(true)
                return
            }
            SmsConsentState.StartAction.START_NEW -> {
                cancelDialogLaunchWatchdog()
                pendingConsentIntent = null
                pendingConsentGeneration = 0L
                dialogPausedActivity = false
            }
        }
        if (!registerSmsReceiver()) {
            smsConsentState.onStartFailed(decision.generation)
            result.error("SMS_RETRIEVER_ERROR", "Failed to register SMS receiver", null)
            return
        }
        try {
            // Use applicationContext so GoogleApi does not attach redundant Activity
            // lifecycle hooks across repeated payment sessions.
            SmsRetriever.getClient(applicationContext).startSmsUserConsent(null)
                .addOnSuccessListener {
                    if (smsConsentState.onStartConfirmed(decision.generation)) {
                        registerSmsReceiver()
                    }
                    result.success(true)
                }
                .addOnFailureListener { e ->
                    Log.w(TAG, "startSmsUserConsent failed (gen=${decision.generation})", e)
                    val wasCurrent = smsConsentState.isCurrent(decision.generation)
                    smsConsentState.onStartFailed(decision.generation)
                    if (wasCurrent) {
                        unregisterSmsReceiver()
                    }
                    result.error("SMS_RETRIEVER_ERROR", e.message, null)
                }
        } catch (e: Exception) {
            Log.w(TAG, "startSmsUserConsent threw (gen=${decision.generation})", e)
            val wasCurrent = smsConsentState.isCurrent(decision.generation)
            smsConsentState.onStartFailed(decision.generation)
            if (wasCurrent) {
                unregisterSmsReceiver()
            }
            result.error("SMS_RETRIEVER_ERROR", e.message, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == SMS_CONSENT_REQUEST) {
            val dialogGen = activeDialogGeneration
            val wasCurrent = dialogGen != 0L && smsConsentState.isCurrent(dialogGen)
            if (wasCurrent) {
                cancelDialogLaunchWatchdog()
                dialogPausedActivity = false
                activeDialogGeneration = 0L
                unregisterSmsReceiver()
            }
            val message = try {
                if (resultCode == Activity.RESULT_OK && data != null) {
                    // getStringExtra itself can throw for a malformed/hostile intent,
                    // so it stays inside its own guard as well.
                    data.getStringExtra(SmsRetriever.EXTRA_SMS_MESSAGE)
                } else {
                    null
                }
            } catch (_: Throwable) {
                null
            }
            if (!wasCurrent) {
                return
            }
            smsConsentState.onDialogResult(dialogGen, message)
            if (message.isNullOrEmpty()) {
                notifySmsConsentEnded("cancelled")
            } else if (isActivityResumed) {
                schedulePendingOtpDispatch()
            }
        }
    }

    override fun onDestroy() {
        isActivityResumed = false
        cancelDialogLaunchWatchdog()
        pendingConsentIntent = null
        pendingConsentGeneration = 0L
        dialogPausedActivity = false
        smsConsentState.stop()
        activeDialogGeneration = 0L
        unregisterSmsReceiver()
        mainHandler.removeCallbacksAndMessages(null)
        super.onDestroy()
    }

    /**
     * Tells the Dart side that a permission request has been answered.
     *
     * The request itself returns before the dialog is answered — the system
     * dialog is asynchronous — so a Dart side that re-reads the permission
     * straight after asking reads the *old* answer and reports the grant as
     * still missing. The app would then keep showing a warning for a
     * permission the student has already given.
     *
     * So the answer is announced here, when it is actually known.
     */
    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        channel?.invokeMethod("permissionChanged", requestCode)
    }

    companion object {
        private const val TAG = "MainActivity"
        private const val DIALOG_LAUNCH_WATCHDOG_MS = 4_000L
        const val CHANNEL_NAME = "ir.ac.uk.bahonar_nut/platform"
        const val SMS_CONSENT_REQUEST = 1002
        var pendingInitialDeepLink: String? = null
        fun consumeInitialDeepLink(): String? {
            val link = pendingInitialDeepLink
            pendingInitialDeepLink = null
            return link
        }
    }
}
