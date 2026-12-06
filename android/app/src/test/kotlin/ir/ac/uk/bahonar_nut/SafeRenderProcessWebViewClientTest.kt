package ir.ac.uk.bahonar_nut

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SafeRenderProcessWebViewClientTest {

    @Test
    fun allowsStandardWebAndBrowserSchemesAndRelativeUrls() {
        assertFalse(isBlockedNavigationScheme("https://sadad.shaparak.ir/VPG/Purchase?token=abc"))
        assertFalse(isBlockedNavigationScheme("HTTP://nut.uk.ac.ir/ePay/ePay_CallBack.aspx"))
        assertFalse(isBlockedNavigationScheme("about:blank"))
        assertFalse(isBlockedNavigationScheme("javascript:void(0)"))
        assertFalse(isBlockedNavigationScheme("/pay/tok_123"))
        assertFalse(isBlockedNavigationScheme("foo/bar:baz"))
        assertFalse(isBlockedNavigationScheme(""))
        assertFalse(isBlockedNavigationScheme("   "))
        assertFalse(isBlockedNavigationScheme(null))
    }

    @Test
    fun blocksNonWebExternalSchemes() {
        assertTrue(isBlockedNavigationScheme("intent://scan/#Intent;scheme=zxing;end"))
        assertTrue(isBlockedNavigationScheme("INTENT://example"))
        assertTrue(isBlockedNavigationScheme("tel:02142739000"))
        assertTrue(isBlockedNavigationScheme("mailto:support@example.com"))
        assertTrue(isBlockedNavigationScheme("market://details?id=ir.ac.uk.bahonar_nut"))
    }
}
