package ai.medgan.support

import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.ui.Modifier

/**
 * The chat as a full-screen activity, for apps without Compose screens:
 * `startActivity(SupportChatActivity.intent(context))`. The chat's close button finishes it.
 */
public class SupportChatActivity : ComponentActivity() {
    public companion object {
        @JvmStatic
        public fun intent(context: Context): Intent = Intent(context, SupportChatActivity::class.java)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            SupportChat(Modifier.fillMaxSize().safeDrawingPadding(), onClose = { finish() })
        }
    }
}
