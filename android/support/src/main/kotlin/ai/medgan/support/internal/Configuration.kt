package ai.medgan.support.internal

import java.net.URI

internal data class SupportConfiguration(
    /** The widget base without a trailing slash. */
    val widgetBase: String,
    val appKey: String,
    /** The only host the chat's WebView may load, lowercased. */
    val host: String,
    /** -1 when the widget base has no explicit port; `:443` counts as none (see [normalizedPort]). */
    val port: Int,
) {
    /**
     * Whether a customer token signed in under [other] may be carried to this configuration: only
     * when the workspace key is unchanged. A token minted for one workspace must not be sent to
     * another workspace's page, so a changed key needs a new `identify`.
     */
    fun carriesTokenFrom(other: SupportConfiguration): Boolean = appKey == other.appKey

    /** The chat page (docs/install/mobile-bridge.md in mg-support-backend). */
    val pageUrl: String get() = "$widgetBase/v1/app.html"

    /** Keeps two workspaces in one app apart in storage. The key itself is public. */
    val slot: String get() = appKey.drop(3).take(12)

    companion object {
        /** The page's own rule: mk_ and 8 to 61 more characters. */
        private val KEY = Regex("^mk_[A-Za-z0-9_-]{8,61}$")

        /** The WebView reports a URL without its default port, so `:443` is dropped on both sides of every comparison. */
        fun normalizedPort(port: Int): Int = if (port == 443 || port < 0) -1 else port

        /** Accepts an https widget base (a trailing slash is dropped) and an app key (`mk_...`). */
        fun validated(widgetBase: String, appKey: String): SupportConfiguration {
            val base = widgetBase.trim().trimEnd('/')
            val uri = runCatching { URI(base) }.getOrNull()
            val host = uri?.host.orEmpty().lowercase()
            require(
                uri != null && uri.scheme?.lowercase() == "https" && host.isNotEmpty() &&
                    uri.rawUserInfo == null && uri.rawQuery == null && uri.rawFragment == null,
            ) { "widgetBase must be an https URL, for example https://widget.example.com" }
            val key = appKey.trim()
            require(KEY.matches(key)) { "appKey must be an app key that starts with mk_" }
            return SupportConfiguration(base, key, host, normalizedPort(uri.port))
        }
    }
}
