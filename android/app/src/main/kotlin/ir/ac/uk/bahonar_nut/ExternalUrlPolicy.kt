package ir.ac.uk.bahonar_nut

import java.net.URI

/**
 * Strict URL validation policy for outbound external browser launches.
 *
 * Only `http` and `https` URLs with a non-empty host, no userinfo (`@`), and
 * no whitespace, control characters, or shell-breaking characters are allowed.
 */
object ExternalUrlPolicy {
    private val forbiddenChars = setOf('"', '\'', '`', '\\', '<', '>', '|', '^')

    fun isAllowed(rawUrl: String?): Boolean {
        if (rawUrl.isNullOrEmpty()) return false
        for (ch in rawUrl) {
            val code = ch.code
            if (code <= 0x20 || code == 0x7F || ch in forbiddenChars) {
                return false
            }
        }
        val uri = try {
            URI(rawUrl)
        } catch (_: Exception) {
            return false
        }
        val scheme = uri.scheme?.lowercase() ?: return false
        if (scheme != "http" && scheme != "https") return false
        if (uri.host.isNullOrBlank()) return false
        if (uri.rawUserInfo != null) return false
        return true
    }
}
