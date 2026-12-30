package ai.medgan.support

import ai.medgan.support.internal.KeystoreStore
import ai.medgan.support.internal.SupportConfiguration
import ai.medgan.support.internal.SupportCore
import android.content.Context
import android.os.Handler
import android.os.Looper

/** The interface language of the chat. */
public enum class SupportLanguage(public val code: String) {
    EN("en"),
    AR("ar"),
    ;

    public companion object {
        /** The language for a code such as "ar" or "ar-EG"; English for anything else. */
        public fun fromCode(code: String?): SupportLanguage =
            if (code.orEmpty().lowercase().startsWith("ar")) AR else EN
    }
}

/** What the chat page tells the app. Set [MedGANSupport.onEvent] to receive them. */
public sealed class SupportEvent {
    /** The chat is showing (sent again after a language change). */
    public data object Ready : SupportEvent()

    /** The key was refused or the network failed; the SDK shows a native error. */
    public data class Unavailable(public val code: String) : SupportEvent()

    /** The user pressed the chat's close button. */
    public data object Close : SupportEvent()

    /** The assistant finished a reply. */
    public data object Message : SupportEvent()

    /** The conversation was passed to a person. */
    public data object Escalated : SupportEvent()

    /** An anonymous conversation was handed to the signed-in customer. */
    public data object Identified : SupportEvent()
}

/**
 * The MedGAN Support SDK: the website widget's chat in a WebView, with a small native API.
 * Configure it once (for example in `Application.onCreate`), then show [SupportChat] or start
 * [SupportChatActivity].
 *
 * ```
 * MedGANSupport.configure(context, widgetBase, appKey)
 * MedGANSupport.identify(customerToken) // when a customer signs in
 * MedGANSupport.logout()                // when they sign out
 * ```
 *
 * Every call may be made from any thread; the work happens on the main thread.
 */
public object MedGANSupport {
    /** The SDK version, sent by the page as `X-Client: android/<version>`. Set in gradle.properties. */
    public const val VERSION: String = BuildConfig.SDK_VERSION

    private val main by lazy { Handler(Looper.getMainLooper()) }

    /** Receives the chat's events on the main thread. */
    @JvmStatic
    @Volatile
    public var onEvent: ((SupportEvent) -> Unit)? = null

    @Volatile
    internal var core: SupportCore? = null
        private set

    @Volatile
    private var pendingToken: String? = null

    private fun onMain(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) block() else main.post(block)
    }

    /**
     * Points the SDK at a workspace. [widgetBase] is the widget domain from the Install page (https
     * only, for example `https://widget.support.medgan.ai`) and [appKey] an app key (`mk_...`).
     * [language] forces the interface language; null follows the device. Calling it again with
     * the same values keeps the conversation. Switching to a different [appKey] drops the customer
     * token: call [identify] again for the new workspace.
     *
     * @throws IllegalArgumentException when the widget base or key is not valid.
     */
    @JvmStatic
    @JvmOverloads
    public fun configure(context: Context, widgetBase: String, appKey: String, language: SupportLanguage? = null) {
        val configuration = SupportConfiguration.validated(widgetBase, appKey)
        val appContext = context.applicationContext
        synchronized(this) {
            val current = core
            if (current != null && current.configuration == configuration) {
                onMain { current.setLanguage(language) }
                return
            }
            val fresh = SupportCore(configuration, KeystoreStore(appContext), language, VERSION)
            // A token signed in under another workspace key is not carried over: the app must call
            // identify again for the new workspace. A token passed before configure stays.
            val carried = current?.takeIf { configuration.carriesTokenFrom(it.configuration) }?.token
            (pendingToken ?: carried)?.let { fresh.identify(it) }
            pendingToken = null
            core = fresh
            // The first launch creates a Keystore key and writes it: do that off the main thread.
            Thread({ fresh.warmUp() }, "medgan-support-warmup").apply { isDaemon = true }.start()
        }
    }

    /** Whether [configure] has succeeded. */
    @JvmStatic
    public val isConfigured: Boolean get() = core != null

    /**
     * Signs the customer in with a token from your backend (a short-lived JWT). If an anonymous
     * conversation is in progress it is handed to the customer and continues. The token is kept in
     * memory only.
     */
    @JvmStatic
    public fun identify(token: String) {
        synchronized(this) {
            if (core == null) {
                pendingToken = token
                return
            }
        }
        onMain { core?.identify(token) }
    }

    /** Forgets the customer token; the chat starts a new anonymous conversation. */
    @JvmStatic
    public fun logout() {
        pendingToken = null
        onMain { core?.logout() }
    }

    /** Changes the interface language (null follows the device). */
    @JvmStatic
    public fun setLanguage(language: SupportLanguage?) {
        onMain { core?.setLanguage(language) }
    }

    /**
     * Asks a question on the user's behalf (for example from an "Ask about this order" button).
     * It is sent when the chat is showing; up to 4000 characters.
     */
    @JvmStatic
    public fun send(text: String) {
        onMain { core?.send(text) }
    }

    internal fun emit(event: SupportEvent) {
        onEvent?.invoke(event)
    }
}
