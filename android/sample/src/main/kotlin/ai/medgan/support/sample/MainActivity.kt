package ai.medgan.support.sample

import ai.medgan.support.MedGANSupport
import ai.medgan.support.SupportChat
import ai.medgan.support.SupportChatActivity
import ai.medgan.support.SupportEvent
import ai.medgan.support.SupportLanguage
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp

/**
 * The sample app: a home screen, and the chat full screen. The workspace comes from the launch
 * intent (used by the instrumented test) or from BuildConfig, which Gradle fills from
 * -PsupportWidgetBase and -PsupportAppKey.
 */
class MainActivity : ComponentActivity() {
    companion object {
        const val EXTRA_WIDGET_BASE = "supportWidgetBase"
        const val EXTRA_APP_KEY = "supportAppKey"
    }

    private var lastEvent by mutableStateOf("none")
    private var replies by mutableIntStateOf(0)

    @OptIn(ExperimentalComposeUiApi::class)
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val widgetBase = intent.getStringExtra(EXTRA_WIDGET_BASE)?.trim().orEmpty().ifEmpty { BuildConfig.SUPPORT_WIDGET_BASE.trim() }
        val appKey = intent.getStringExtra(EXTRA_APP_KEY)?.trim().orEmpty().ifEmpty { BuildConfig.SUPPORT_APP_KEY.trim() }
        val problem: String? = when {
            widgetBase.isEmpty() || appKey.isEmpty() ->
                "Set the workspace to try the chat: build with " +
                    "-PsupportWidgetBase=https://your-widget-domain -PsupportAppKey=mk_your_key " +
                    "(or put them in ~/.gradle/gradle.properties), then install again."
            else -> try {
                MedGANSupport.configure(this, widgetBase, appKey, SupportLanguage.EN)
                null
            } catch (e: IllegalArgumentException) {
                "The sample's configuration was refused: ${e.message}"
            }
        }
        MedGANSupport.onEvent = { event ->
            lastEvent = when (event) {
                SupportEvent.Ready -> "ready"
                is SupportEvent.Unavailable -> "unavailable ${event.code}"
                SupportEvent.Close -> "close"
                SupportEvent.Message -> "message".also { replies += 1 }
                SupportEvent.Escalated -> "escalated"
                SupportEvent.Identified -> "identified"
            }
        }

        setContent {
            MaterialTheme {
                // testTagsAsResourceId lets UiAutomator find the sample's controls by tag.
                Surface(Modifier.fillMaxSize().semantics { testTagsAsResourceId = true }) {
                    if (problem != null) {
                        Box(Modifier.fillMaxSize().safeDrawingPadding().padding(24.dp), contentAlignment = Alignment.Center) {
                            Text(problem, Modifier.testTag("sample.unconfigured"), textAlign = TextAlign.Center)
                        }
                    } else {
                        var chatOpen by rememberSaveable { mutableStateOf(false) }
                        if (chatOpen) {
                            BackHandler { chatOpen = false }
                            // The website widget's chat page, full screen. Its close button calls onClose.
                            SupportChat(Modifier.fillMaxSize().safeDrawingPadding(), onClose = { chatOpen = false })
                        } else {
                            Home(openChat = { chatOpen = true }, lastEvent = lastEvent, replies = replies)
                        }
                    }
                }
            }
        }
    }

    @Composable
    private fun Home(openChat: () -> Unit, lastEvent: String, replies: Int) {
        var arabic by rememberSaveable { mutableStateOf(false) }
        Column(
            Modifier.fillMaxSize().safeDrawingPadding().verticalScroll(rememberScrollState()).padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text("Support sample", style = MaterialTheme.typography.headlineSmall)
            Button(onClick = openChat, modifier = Modifier.fillMaxWidth().testTag("sample.open")) { Text("Open chat") }
            OutlinedButton(
                onClick = {
                    MedGANSupport.send("How long do refunds take?")
                    openChat()
                },
                modifier = Modifier.fillMaxWidth().testTag("sample.ask"),
            ) { Text("Ask \"How long do refunds take?\"") }
            OutlinedButton(
                onClick = { startActivity(SupportChatActivity.intent(this@MainActivity)) },
                modifier = Modifier.fillMaxWidth().testTag("sample.activity"),
            ) { Text("Open as an activity") }
            HorizontalDivider()
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Language", Modifier.weight(1f))
                TextButton(
                    onClick = {
                        arabic = !arabic
                        MedGANSupport.setLanguage(if (arabic) SupportLanguage.AR else SupportLanguage.EN)
                    },
                    modifier = Modifier.testTag("sample.language"),
                ) { Text(if (arabic) "English" else "العربية") }
            }
            HorizontalDivider()
            Account()
            HorizontalDivider()
            Text("Last event: $lastEvent", Modifier.testTag("sample.event"))
            Text("Replies: $replies", Modifier.testTag("sample.replies"))
        }
    }
}

/**
 * Signing in with a customer token from your backend (a short-lived JWT) hands an anonymous
 * conversation over. A real app gets the token from its own backend.
 */
@Composable
private fun Account() {
    var signingIn by rememberSaveable { mutableStateOf(false) }
    var signedIn by rememberSaveable { mutableStateOf(false) }
    var token by rememberSaveable { mutableStateOf("") }
    when {
        signedIn -> Row(verticalAlignment = Alignment.CenterVertically) {
            Text("Signed in", Modifier.weight(1f).testTag("sample.signedIn"))
            TextButton(
                onClick = {
                    MedGANSupport.logout()
                    signedIn = false
                    token = ""
                },
                modifier = Modifier.testTag("sample.logout"),
            ) { Text("Sign out") }
        }
        signingIn -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedTextField(
                value = token,
                onValueChange = { token = it.trim() },
                label = { Text("Customer token (JWT)") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth().testTag("sample.token"),
            )
            Button(
                onClick = {
                    if (token.isNotEmpty()) {
                        MedGANSupport.identify(token)
                        signedIn = true
                        signingIn = false
                    }
                },
                modifier = Modifier.testTag("sample.identify"),
            ) { Text("Use") }
        }
        else -> TextButton(onClick = { signingIn = true }, modifier = Modifier.testTag("sample.signin")) {
            Text("Sign in with a token")
        }
    }
}
