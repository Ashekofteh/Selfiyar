package ir.ac.uk.bahonar_nut

import android.app.Activity
import android.content.Context
import android.graphics.Bitmap
import android.net.http.SslError
import android.os.Build
import android.os.Message
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.autofill.AutofillManager
import android.view.inputmethod.InputMethodManager
import android.webkit.ClientCertRequest
import android.webkit.HttpAuthHandler
import android.webkit.RenderProcessGoneDetail
import android.webkit.SafeBrowsingResponse
import android.webkit.SslErrorHandler
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.annotation.RequiresApi

private val ALLOWED_WEB_SCHEMES = setOf("http", "https", "about", "javascript")

internal fun isBlockedNavigationScheme(url: String?): Boolean {
    val trimmed = url?.trim() ?: return false
    if (trimmed.isEmpty()) return false
    val colonIndex = trimmed.indexOf(':')
    if (colonIndex <= 0) return false
    for (i in 0 until colonIndex) {
        val c = trimmed[i]
        if (i == 0) {
            if (c !in 'a'..'z' && c !in 'A'..'Z') return false
        } else {
            val isSchemeChar = c in 'a'..'z' ||
                c in 'A'..'Z' ||
                c in '0'..'9' ||
                c == '+' ||
                c == '-' ||
                c == '.'
            if (!isSchemeChar) return false
        }
    }
    val scheme = trimmed.substring(0, colonIndex).lowercase()
    return scheme !in ALLOWED_WEB_SCHEMES
}

/**
 * Delegating [WebViewClient] that catches Chromium renderer exits on Android O+
 * so a transient WebView renderer crash does not terminate the entire app.
 */
class SafeRenderProcessWebViewClient(
    private val delegate: WebViewClient,
    private val onRendererGone: (Boolean) -> Unit,
) : WebViewClient() {

    private var handledRenderProcessGone = false

    override fun onPageStarted(view: WebView?, url: String?, favicon: Bitmap?) {
        delegate.onPageStarted(view, url, favicon)
    }

    override fun onPageFinished(view: WebView?, url: String?) {
        delegate.onPageFinished(view, url)
    }

    @RequiresApi(Build.VERSION_CODES.M)
    override fun onReceivedHttpError(
        view: WebView?,
        request: WebResourceRequest?,
        errorResponse: WebResourceResponse?,
    ) {
        delegate.onReceivedHttpError(view, request, errorResponse)
    }

    @RequiresApi(Build.VERSION_CODES.M)
    override fun onReceivedError(
        view: WebView?,
        request: WebResourceRequest?,
        error: WebResourceError?,
    ) {
        delegate.onReceivedError(view, request, error)
    }

    @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
    override fun onReceivedError(
        view: WebView?,
        errorCode: Int,
        description: String?,
        failingUrl: String?,
    ) {
        delegate.onReceivedError(view, errorCode, description, failingUrl)
    }

    @RequiresApi(Build.VERSION_CODES.N)
    override fun shouldOverrideUrlLoading(
        view: WebView?,
        request: WebResourceRequest?,
    ): Boolean {
        if (isBlockedNavigationScheme(request?.url?.toString())) {
            return true
        }
        return delegate.shouldOverrideUrlLoading(view, request)
    }

    @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
    override fun shouldOverrideUrlLoading(view: WebView?, url: String?): Boolean {
        if (isBlockedNavigationScheme(url)) {
            return true
        }
        return delegate.shouldOverrideUrlLoading(view, url)
    }

    override fun doUpdateVisitedHistory(view: WebView?, url: String?, isReload: Boolean) {
        delegate.doUpdateVisitedHistory(view, url, isReload)
    }

    override fun onReceivedHttpAuthRequest(
        view: WebView?,
        handler: HttpAuthHandler?,
        host: String?,
        realm: String?,
    ) {
        delegate.onReceivedHttpAuthRequest(view, handler, host, realm)
    }

    override fun onFormResubmission(
        view: WebView?,
        dontResend: Message?,
        resend: Message?,
    ) {
        delegate.onFormResubmission(view, dontResend, resend)
    }

    override fun onLoadResource(view: WebView?, url: String?) {
        delegate.onLoadResource(view, url)
    }

    @RequiresApi(Build.VERSION_CODES.M)
    override fun onPageCommitVisible(view: WebView?, url: String?) {
        delegate.onPageCommitVisible(view, url)
    }

    override fun onReceivedClientCertRequest(view: WebView?, request: ClientCertRequest?) {
        delegate.onReceivedClientCertRequest(view, request)
    }

    override fun onReceivedLoginRequest(
        view: WebView?,
        realm: String?,
        account: String?,
        args: String?,
    ) {
        delegate.onReceivedLoginRequest(view, realm, account, args)
    }

    override fun onReceivedSslError(
        view: WebView?,
        handler: SslErrorHandler?,
        error: SslError?,
    ) {
        delegate.onReceivedSslError(view, handler, error)
    }

    override fun onScaleChanged(view: WebView?, oldScale: Float, newScale: Float) {
        delegate.onScaleChanged(view, oldScale, newScale)
    }

    override fun onUnhandledKeyEvent(view: WebView?, event: KeyEvent?) {
        delegate.onUnhandledKeyEvent(view, event)
    }

    override fun shouldInterceptRequest(
        view: WebView?,
        request: WebResourceRequest?,
    ): WebResourceResponse? = delegate.shouldInterceptRequest(view, request)

    @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
    override fun shouldInterceptRequest(view: WebView?, url: String?): WebResourceResponse? =
        delegate.shouldInterceptRequest(view, url)

    override fun shouldOverrideKeyEvent(view: WebView?, event: KeyEvent?): Boolean =
        delegate.shouldOverrideKeyEvent(view, event)

    @RequiresApi(Build.VERSION_CODES.O_MR1)
    override fun onSafeBrowsingHit(
        view: WebView?,
        request: WebResourceRequest?,
        threatType: Int,
        callback: SafeBrowsingResponse?,
    ) {
        delegate.onSafeBrowsingHit(view, request, threatType, callback)
    }

    @RequiresApi(Build.VERSION_CODES.O)
    override fun onRenderProcessGone(
        view: WebView?,
        detail: RenderProcessGoneDetail?,
    ): Boolean {
        if (!handledRenderProcessGone) {
            handledRenderProcessGone = true
            val didCrash = detail?.didCrash() ?: true
            try {
                view?.stopLoading()
            } catch (_: Throwable) {}
            try {
                (view?.parent as? ViewGroup)?.removeView(view)
            } catch (_: Throwable) {}
            try {
                view?.destroy()
            } catch (_: Throwable) {}
            onRendererGone(didCrash)
        }
        return true
    }
}

object WebViewGuard {
    fun protectAttachedWebViews(
        root: View?,
        onRendererGone: (Boolean) -> Unit,
    ): Int {
        if (root == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return 0
        }
        var protectedCount = 0
        collectWebViews(root).forEach { webView ->
            try {
                val currentClient: WebViewClient? = webView.webViewClient
                if (currentClient != null && currentClient !is SafeRenderProcessWebViewClient) {
                    webView.webViewClient = SafeRenderProcessWebViewClient(
                        delegate = currentClient,
                        onRendererGone = onRendererGone,
                    )
                }
                if (currentClient != null) {
                    protectedCount += 1
                }
            } catch (_: Throwable) {}
        }
        return protectedCount
    }

    fun cancelAutofillAndIme(activity: Activity) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                val autofillManager = activity.getSystemService(AutofillManager::class.java)
                autofillManager?.cancel()
            } catch (_: Throwable) {}
        }
        try {
            val currentFocus = activity.currentFocus
            val windowToken = currentFocus?.windowToken ?: activity.window?.decorView?.windowToken
            val imm = activity.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
            if (windowToken != null) {
                imm?.hideSoftInputFromWindow(windowToken, 0)
            }
            currentFocus?.clearFocus()
        } catch (_: Throwable) {}
    }

    fun cleanupPaymentWebViews(activity: Activity) {
        cancelAutofillAndIme(activity)
        val root = activity.window?.decorView ?: return
        collectWebViews(root).forEach { webView ->
            try {
                webView.clearFocus()
                webView.stopLoading()
            } catch (_: Throwable) {}
        }
    }

    private fun collectWebViews(root: View): List<WebView> {
        val result = mutableListOf<WebView>()
        if (root is WebView) {
            result.add(root)
        } else if (root is ViewGroup) {
            for (i in 0 until root.childCount) {
                result.addAll(collectWebViews(root.getChildAt(i)))
            }
        }
        return result
    }
}
