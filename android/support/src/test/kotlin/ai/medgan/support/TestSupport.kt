package ai.medgan.support

import ai.medgan.support.internal.HostMessage
import ai.medgan.support.internal.PageState
import ai.medgan.support.internal.SecureStore
import ai.medgan.support.internal.SupportConfiguration
import ai.medgan.support.internal.SupportPage
import org.json.JSONObject
import org.json.JSONTokener

internal val TEST_ANONYMOUS = "c".repeat(32)
internal const val TEST_KEY = "mk_test1234567890"
internal const val PREFIX = "window.MedGANApp&&window.MedGANApp.receive("

internal fun testConfiguration(base: String = "https://widget.example.test") = SupportConfiguration.validated(base, TEST_KEY)

/** Decodes the argument of a `window.MedGANApp.receive("...")` script: a JS string holding JSON. */
internal fun payloadOf(script: String): JSONObject {
    require(script.startsWith(PREFIX) && script.endsWith(");")) { "not a receive call: $script" }
    val literal = script.substring(PREFIX.length, script.length - 2)
    val text = JSONTokener(literal).nextValue() as String
    return JSONObject(text)
}

/** A store whose every call fails, like a Keystore that is unavailable. */
internal class FailingStore : SecureStore {
    override fun read(name: String): String? = throw IllegalStateException("no keystore")
    override fun write(name: String, value: String?) = throw IllegalStateException("no keystore")
}

/** A page that records what the core sends it. */
internal class FakePage : SupportPage {
    override var state = PageState()
    val sent = mutableListOf<HostMessage>()
    override fun post(message: HostMessage) {
        sent += message
    }
}
