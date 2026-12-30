package ai.medgan.support

import ai.medgan.support.internal.HostMessage
import ai.medgan.support.internal.LoadWatchdog
import ai.medgan.support.internal.NavigationDecision
import ai.medgan.support.internal.PageMessage
import ai.medgan.support.internal.PageState
import ai.medgan.support.internal.ReloadBudget
import ai.medgan.support.internal.SupportCore
import ai.medgan.support.internal.SupportPage
import android.annotation.SuppressLint
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.graphics.Bitmap
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature

/**
 * The chat screen's view: a WebView showing `{widgetBase}/v1/app.html`, a spinner until the chat
 * is ready, and a native message when it is unavailable. Call [destroy] when it is gone.
 */
@SuppressLint("ViewConstructor")
internal class ChatView(
    context: Context,
    private val core: SupportCore?,
    var onClose: (() -> Unit)?,
) : FrameLayout(context), SupportPage {
    private companion object {
        const val BRIDGE_NAME = "MedGANAndroid"
    }

    override var state = PageState()

    private val main = Handler(Looper.getMainLooper())

    // A page that loads but never says `ready` ends in the retry message, not a spinner.
    private val watchdog = LoadWatchdog(schedule = ::scheduleOnMain)
    private val reloads = ReloadBudget()
    private var webView: WebView? = null
    private val spinner = ProgressBar(context).apply { isIndeterminate = true }
    private val problemText = TextView(context).apply {
        gravity = Gravity.CENTER
        textSize = 16f
        tag = "support.unavailable"
    }
    private val retryButton = Button(context).apply {
        setOnClickListener {
            reloads.reset()
            reload()
        }
    }
    private val closeButton = Button(context).apply { setOnClickListener { onClose?.invoke() } }
    private val problem = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        gravity = Gravity.CENTER
        visibility = View.GONE
        val pad = (24 * resources.displayMetrics.density).toInt()
        setPadding(pad, pad, pad, pad)
        addView(problemText)
        addView(retryButton, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { gravity = Gravity.CENTER_HORIZONTAL })
        addView(closeButton, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { gravity = Gravity.CENTER_HORIZONTAL })
    }

    init {
        addView(spinner, LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
        addView(problem, LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        if (core == null) {
            showProblem(R.string.mgs_not_configured, retry = false)
        } else {
            reload()
        }
    }

    // --- the WebView -------------------------------------------------------------------------

    @SuppressLint("SetJavaScriptEnabled")
    private fun makeWebView(core: SupportCore): WebView {
        if (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            WebView.setWebContentsDebuggingEnabled(true)
        }
        return WebView(context).apply {
            settings.apply {
                javaScriptEnabled = true
                domStorageEnabled = true
                allowFileAccess = false
                allowContentAccess = false
                @Suppress("DEPRECATION")
                allowFileAccessFromFileURLs = false
                @Suppress("DEPRECATION")
                allowUniversalAccessFromFileURLs = false
                javaScriptCanOpenWindowsAutomatically = false
                setSupportMultipleWindows(false)
                mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
                setGeolocationEnabled(false)
            }
            // The page posts JSON strings to MedGANAndroid.postMessage. The object exists only for the
            // widget's https origin and the main frame is checked. WebViews without web message
            // listeners are refused in [reload]: a JavaScript interface would reach every frame.
            val origin = "https://" + core.configuration.host + if (core.configuration.port != -1) ":${core.configuration.port}" else ""
            WebViewCompat.addWebMessageListener(this, BRIDGE_NAME, setOf(origin)) { _, message, _, isMainFrame, _ ->
                if (isMainFrame) PageMessage.parse(message.data)?.let { received(it) }
            }
            webViewClient = Client(core)
        }
    }

    private fun scheduleOnMain(delayMs: Long, work: () -> Unit): () -> Unit {
        val runnable = Runnable { work() }
        main.postDelayed(runnable, delayMs)
        return { main.removeCallbacks(runnable) }
    }

    private fun reload() {
        val core = core ?: return
        core.pageGone(this)
        webView?.let { old ->
            removeView(old)
            old.destroy()
        }
        state = PageState()
        hideProblem()
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) {
            // Fail closed: the only other bridge would be open to every frame of every origin.
            watchdog.cancel()
            spinner.visibility = View.GONE
            showProblem(R.string.mgs_unavailable, retry = false)
            MedGANSupport.emit(SupportEvent.Unavailable("webview"))
            return
        }
        spinner.visibility = View.VISIBLE
        val fresh = makeWebView(core)
        webView = fresh
        addView(fresh, 0, LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        watchdog.start { failed("timeout") }
        fresh.loadUrl(core.configuration.pageUrl)
    }

    fun destroy() {
        watchdog.cancel()
        core?.pageGone(this)
        webView?.let {
            removeView(it)
            it.destroy()
        }
        webView = null
    }

    override fun post(message: HostMessage) {
        webView?.evaluateJavascript(message.script(), null)
    }

    private fun received(message: PageMessage) {
        val core = core ?: return
        // Only the widget's own page may talk to the app.
        if (!NavigationDecision.isWidgetPage(webView?.url, core.configuration)) return
        when (message) {
            PageMessage.Loaded -> post(core.initMessage(this))
            PageMessage.Ready -> {
                watchdog.cancel()
                spinner.visibility = View.GONE
                hideProblem()
                core.pageReady(this)
                MedGANSupport.emit(SupportEvent.Ready)
            }
            is PageMessage.Unavailable -> {
                watchdog.cancel()
                spinner.visibility = View.GONE
                showProblem(R.string.mgs_unavailable, retry = true)
                MedGANSupport.emit(SupportEvent.Unavailable(message.code))
            }
            PageMessage.Close -> {
                MedGANSupport.emit(SupportEvent.Close)
                onClose?.invoke()
            }
            is PageMessage.Event -> MedGANSupport.emit(message.event)
        }
    }

    private inner class Client(private val core: SupportCore) : WebViewClient() {
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
            val url = request.url.toString()
            return when (NavigationDecision.decide(url, core.configuration, userInitiated = request.hasGesture(), mainFrame = request.isForMainFrame)) {
                NavigationDecision.ALLOW -> false
                NavigationDecision.OPEN_EXTERNALLY -> {
                    openExternally(url)
                    true
                }
                NavigationDecision.CANCEL -> true
            }
        }

        override fun onPageStarted(view: WebView, url: String?, favicon: Bitmap?) {
            // A redirect away from the widget host is not followed.
            if (url != null && !NavigationDecision.isWidgetPage(url, core.configuration)) view.stopLoading()
        }

        override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
            if (request.isForMainFrame) failed()
        }

        override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, errorResponse: WebResourceResponse) {
            if (request.isForMainFrame) failed()
        }

        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            // The page is gone and this WebView cannot be used again: load the chat in a new one. After
            // a few automatic reloads the retry message takes over, so a page that always kills the
            // process cannot loop.
            if (view === webView) {
                webView = null
                removeView(view)
                view.destroy()
                if (reloads.consume()) main.post { reload() } else main.post { failed("crash") }
            } else {
                view.destroy()
            }
            return true
        }
    }

    private fun failed(code: String = "network") {
        val core = core ?: return
        watchdog.cancel()
        core.pageGone(this)
        spinner.visibility = View.GONE
        showProblem(R.string.mgs_unavailable, retry = true)
        MedGANSupport.emit(SupportEvent.Unavailable(code))
    }

    private fun openExternally(url: String) {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).addCategory(Intent.CATEGORY_BROWSABLE)
        if (context !is android.app.Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            context.startActivity(intent)
        } catch (e: ActivityNotFoundException) {
            // No browser: the link just does nothing.
        }
    }

    // --- the native message ------------------------------------------------------------------

    private fun localized(id: Int): String {
        val language = core?.language ?: SupportLanguage.fromCode(java.util.Locale.getDefault().language)
        val configuration = android.content.res.Configuration(resources.configuration)
        configuration.setLocale(java.util.Locale(language.code))
        return context.createConfigurationContext(configuration).resources.getString(id)
    }

    private fun showProblem(text: Int, retry: Boolean) {
        problemText.text = localized(text)
        retryButton.text = localized(R.string.mgs_retry)
        retryButton.visibility = if (retry) View.VISIBLE else View.GONE
        closeButton.text = localized(R.string.mgs_close)
        closeButton.visibility = if (onClose != null) View.VISIBLE else View.GONE
        val rtl = (core?.language ?: SupportLanguage.EN) == SupportLanguage.AR
        problem.layoutDirection = if (rtl) View.LAYOUT_DIRECTION_RTL else View.LAYOUT_DIRECTION_LTR
        webView?.visibility = View.INVISIBLE
        problem.visibility = View.VISIBLE
    }

    private fun hideProblem() {
        problem.visibility = View.GONE
        webView?.visibility = View.VISIBLE
    }
}
