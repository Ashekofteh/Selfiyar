package ir.ac.uk.bahonar_nut

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ExternalUrlPolicyTest {

    @Test
    fun `allows safe http and https URLs including query parameters`() {
        assertTrue(ExternalUrlPolicy.isAllowed("https://nut.uk.ac.ir/"))
        assertTrue(
            ExternalUrlPolicy.isAllowed(
                "https://sep.shaparak.ir/OnlinePayment?Token=abc&Amount=50000",
            ),
        )
        assertTrue(ExternalUrlPolicy.isAllowed("http://example.com/path"))
    }

    @Test
    fun `rejects non-http schemes, userinfo, whitespace, and shell characters`() {
        val rejected = listOf(
            null,
            "",
            "   ",
            "file:///etc/passwd",
            "javascript:alert(1)",
            "intent://scan/#Intent;scheme=zxing;end",
            "content://media/external/file/1",
            "https://bank.ir@evil.com/pay",
            "https://evil.com & calc",
            "https://evil.com\"calc",
            "https://evil.com'calc",
            "https://evil.com`calc`",
            "https://evil.com|calc",
            "https://evil.com^calc",
            "https://evil.com\ncalc",
        )
        for (url in rejected) {
            assertFalse("Expected rejection for: $url", ExternalUrlPolicy.isAllowed(url))
        }
    }
}
