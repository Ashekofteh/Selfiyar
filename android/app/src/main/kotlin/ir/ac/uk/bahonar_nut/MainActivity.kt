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
    private val smsConsentState = SmsConsentState()
    private var activeDialogGeneration: Long = 0L
    private var pendingConsentIntent: Intent? = null
    private var pendingConsentGeneration: Long = 0L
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
                    smsConsentState.onBroadcastTerminal()
                    unregisterSmsReceiver()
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
                            smsConsentState.onBroadcastTerminal()
                            unregisterSmsReceiver()
                            notifySmsConsentEnded("error")
                            return
                        }
                        val uriGrants = Intent.FLAG_GRANT_READ_URI_PERMISSION or
                            Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                        consentIntent.flags = consentIntent.flags and uriGrants.inv()

                        // Unregister receiver immediately to prevent duplicate broadcasts across retries.
                        unregisterSmsReceiver()

                        if (!isActivityResumed) {
                            val deferredGen = smsConsentState.tryDeferConsentLaunch()
                            if (deferredGen != null) {
                                pendingConsentIntent = consentIntent
                                pendingConsentGeneration = deferredGen
                            }
                            return
                        }

                        val claimedGeneration = smsConsentState.tryClaimDialogLaunch()
                            ?: return
                        mainHandler.post {
                            if (!smsConsentState.isCurrent(claimedGeneration) ||
                                isFinishing ||
                                isDestroyed
                            ) {
                                smsConsentState.onDialogLaunchFailed(claimedGeneration)
                                return@post
                            }
                            if (!isActivityResumed) {
                                if (smsConsentState.deferActiveLaunch(claimedGeneration)) {
                                    pendingConsentIntent = consentIntent
                                    pendingConsentGeneration = claimedGeneration
                                }
                                return@post
                            }
                            launchConsentDialog(consentIntent, claimedGeneration)
                        }
                    }
                    CommonStatusCodes.TIMEOUT -> {
                        smsConsentState.onBroadcastTerminal()
                        unregisterSmsReceiver()
                        notifySmsConsentEnded("timeout")
                    }
                    else -> {
                        smsConsentState.onBroadcastTerminal()
                        unregisterSmsReceiver()
                        notifySmsConsentEnded("error")
                    }
                }
            } catch (_: Throwable) {
                smsConsentState.onBroadcastTerminal()
                unregisterSmsReceiver()
                notifySmsConsentEnded("error")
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
        val deferredIntent = pendingConsentIntent
        val deferredGeneration = pendingConsentGeneration
        if (deferredIntent != null) {
            pendingConsentIntent = null
            pendingConsentGeneration = 0L
            if (smsConsentState.tryClaimDeferredDialogLaunch(deferredGeneration)) {
                mainHandler.post {
                    launchConsentDialog(deferredIntent, deferredGeneration)
                }
                return
            }
        }
        if (smsConsentState.isDialogOpen && dialogPausedActivity) {
            // Consent dialog paused us and returned without calling onActivityResult.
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
        if (smsConsentState.isDialogOpen) {
            dialogPausedActivity = true
        }
        super.onPause()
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
        try {
            protectAttachedWebViews()
            WebViewGuard.cancelAutofillAndIme(this)
            val uriGrants = Intent.FLAG_GRANT_READ_URI_PERMISSION or
                Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            consentIntent.flags = consentIntent.flags and uriGrants.inv()
            activeDialogGeneration = claimedGeneration
            dialogPausedActivity = false
            startActivityForResult(consentIntent, SMS_CONSENT_REQUEST)
        } catch (e: Throwable) {
            Log.w("MainActivity", "Failed to launch SMS consent dialog", e)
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
        } catch (_: Throwable) {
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
            SmsRetriever.getClient(this).startSmsUserConsent(null)
                .addOnSuccessListener {
                    result.success(true)
                }
                .addOnFailureListener { e ->
                    smsConsentState.onStartFailed(decision.generation)
                    if (smsConsentState.isCurrent(decision.generation)) {
                        unregisterSmsReceiver()
                    }
                    result.error("SMS_RETRIEVER_ERROR", e.message, null)
                }
        } catch (e: Exception) {
            smsConsentState.onStartFailed(decision.generation)
            if (smsConsentState.isCurrent(decision.generation)) {
                unregisterSmsReceiver()
            }
            result.error("SMS_RETRIEVER_ERROR", e.message, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == SMS_CONSENT_REQUEST) {
            dialogPausedActivity = false
            val dialogGen = activeDialogGeneration
            activeDialogGeneration = 0L
            unregisterSmsReceiver()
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
            val wasCurrent = smsConsentState.isCurrent(dialogGen)
            smsConsentState.onDialogResult(dialogGen, message)
            if (message.isNullOrEmpty()) {
                if (wasCurrent) {
                    notifySmsConsentEnded("cancelled")
                }
            } else if (isActivityResumed) {
                schedulePendingOtpDispatch()
            }
        }
    }

    override fun onDestroy() {
        isActivityResumed = false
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
