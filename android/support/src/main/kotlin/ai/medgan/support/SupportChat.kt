package ai.medgan.support

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.viewinterop.AndroidView

/**
 * The chat screen for Jetpack Compose: the website widget's chat in a WebView. Give it the whole
 * screen (for example `Modifier.fillMaxSize().safeDrawingPadding()`). The chat's close button
 * calls [onClose]; without one it finishes the activity.
 *
 * Call [MedGANSupport.configure] first; otherwise it says the chat is not set up.
 */
@Composable
public fun SupportChat(modifier: Modifier = Modifier, onClose: (() -> Unit)? = null) {
    val close by rememberUpdatedState(onClose)
    AndroidView(
        factory = { context ->
            ChatView(context, MedGANSupport.core) { close?.invoke() ?: context.findActivity()?.finish() }
        },
        modifier = modifier,
        onRelease = { it.destroy() },
    )
}

internal tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}
