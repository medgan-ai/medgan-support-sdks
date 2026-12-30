package ai.medgan.support.internal

import ai.medgan.support.SupportEvent
import ai.medgan.support.SupportLanguage
import org.json.JSONException
import org.json.JSONObject
import java.net.URI

/** A message from the app to the page (docs/install/mobile-bridge.md in mg-support-backend). */
internal sealed class HostMessage {
    data class Init(val key: String, val version: String, val lang: SupportLanguage, val anonymousId: String, val token: String?) : HostMessage()
    data object Open : HostMessage()
    data class Identify(val token: String) : HostMessage()
    data object Logout : HostMessage()
    data class Language(val lang: SupportLanguage) : HostMessage()
    data class Send(val text: String) : HostMessage()

    fun payload(): JSONObject {
        val json = JSONObject().put("v", 1)
        when (this) {
            is Init -> {
                json.put("type", "init").put("key", key).put("platform", "android").put("version", version)
                    .put("lang", lang.code).put("anonymousId", anonymousId)
                if (token != null) json.put("token", token)
            }
            Open -> json.put("type", "open")
            is Identify -> json.put("type", "identify").put("token", token)
            Logout -> json.put("type", "logout")
            is Language -> json.put("type", "language").put("lang", lang.code)
            is Send -> json.put("type", "send").put("text", text)
        }
        return json
    }

    /**
     * The JavaScript that hands this message to the page: the JSON text as a quoted JavaScript
     * string, never pasted into the script as code, so quotes, newlines and `</script>` stay data.
     */
    fun script(): String {
        val literal = JSONObject.quote(payload().toString())
            // Line and paragraph separators end a line in older JavaScript.
            .replace(" ", "\\u2028")
            .replace(" ", "\\u2029")
        return "window.MedGANApp&&window.MedGANApp.receive($literal);"
    }
}

/** A message from the page to the app. */
internal sealed class PageMessage {
    data object Loaded : PageMessage()
    data object Ready : PageMessage()
    data class Unavailable(val code: String) : PageMessage()
    data object Close : PageMessage()
    data class Event(val event: SupportEvent) : PageMessage()

    companion object {
        /** The page posts `JSON.stringify(message)`; anything else reads as null. */
        fun parse(json: String?): PageMessage? {
            if (json == null || json.length > 65_536) return null
            val message = try {
                JSONObject(json)
            } catch (e: JSONException) {
                return null
            }
            if (message.optInt("v", 0) != 1 || message.opt("v") !is Number) return null
            return when (message.optString("type")) {
                "loaded" -> Loaded
                "ready" -> Ready
                "close" -> Close
                "unavailable" -> Unavailable(message.optString("code").take(40))
                "event" -> when (message.optString("name")) {
                    "message" -> Event(SupportEvent.Message)
                    "escalated" -> Event(SupportEvent.Escalated)
                    "identified" -> Event(SupportEvent.Identified)
                    else -> null
                }
                else -> null
            }
        }
    }
}

/** What the chat's WebView does with a navigation. */
internal enum class NavigationDecision {
    /** The widget's own page over https. */
    ALLOW,

    /** Another http(s) link the user tapped: cancel it and open it in the browser. */
    OPEN_EXTERNALLY,
    CANCEL,
    ;

    companion object {
        fun decide(url: String?, configuration: SupportConfiguration, userInitiated: Boolean, mainFrame: Boolean): NavigationDecision {
            val uri = url?.let { runCatching { URI(it) }.getOrNull() } ?: return CANCEL
            val scheme = uri.scheme?.lowercase() ?: return CANCEL
            val host = uri.host?.lowercase()
            if (mainFrame && scheme == "https" && host == configuration.host && SupportConfiguration.normalizedPort(uri.port) == configuration.port) return ALLOW
            if (userInitiated && (scheme == "https" || scheme == "http") && !host.isNullOrEmpty()) return OPEN_EXTERNALLY
            return CANCEL
        }

        /** Whether a page at [url] is the widget's own (checked before trusting its messages). */
        fun isWidgetPage(url: String?, configuration: SupportConfiguration): Boolean =
            decide(url, configuration, userInitiated = false, mainFrame = true) == ALLOW
    }
}
