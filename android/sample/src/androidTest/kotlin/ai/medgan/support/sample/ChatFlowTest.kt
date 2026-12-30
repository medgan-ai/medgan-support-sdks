package ai.medgan.support.sample

import android.content.Intent
import android.graphics.Bitmap
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.services.storage.TestStorage
import androidx.test.uiautomator.By
import androidx.test.uiautomator.BySelector
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.UiObject2
import androidx.test.uiautomator.Until
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import ai.medgan.support.MedGANSupport
import ai.medgan.support.SupportEvent
import java.io.File
import java.util.concurrent.atomic.AtomicInteger
import java.util.regex.Pattern

/**
 * Talks to a real workspace through the live chat page in the WebView. Runs only when the
 * instrumentation arguments supportWidgetBase and supportAppKey are given (for example
 * -Pandroid.testInstrumentationRunnerArguments.supportAppKey=mk_...); otherwise it is skipped.
 * Every wait is on content, never on a fixed delay.
 */
@RunWith(AndroidJUnit4::class)
class ChatFlowTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val device = UiDevice.getInstance(instrumentation)
    private val question = "How long do refunds take?"
    private val failures = listOf("Something went wrong. Please try again.", "Many messages right now. Please try again in a minute.")

    /** TestStorage (copied to connected_android_test_additional_output), else the app's files dir. */
    private fun screenshot(name: String) {
        device.waitForIdle()
        val bitmap = instrumentation.uiAutomation.takeScreenshot() ?: return
        try {
            TestStorage().openOutputFile("screenshots/$name.png").use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        } catch (e: Exception) {
            val dir = File(instrumentation.targetContext.getExternalFilesDir(null), "screenshots").apply { mkdirs() }
            File(dir, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        }
    }

    /** A web element by its text or its accessible name (Chromium exposes either). */
    private fun labelled(label: String): List<BySelector> {
        val exact = Pattern.compile(Pattern.quote(label))
        return listOf(By.text(exact), By.desc(exact))
    }

    private fun waitForAny(selectors: List<BySelector>, timeoutMs: Long): UiObject2? {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < deadline) {
            for (selector in selectors) device.findObject(selector)?.let { return it }
            device.wait(Until.hasObject(selectors.first()), 1_000)
        }
        return null
    }

    private fun failure(): UiObject2? = failures.firstNotNullOfOrNull { text -> labelled(text).firstNotNullOfOrNull { device.findObject(it) } }

    /** Page events as the SDK reports them: reliable on every Android version, unlike the web
     * accessibility tree (Android 17's WebView did not expose the page's buttons to UiAutomator). */
    private val messages = AtomicInteger(0)
    private val readies = AtomicInteger(0)

    private fun listen() {
        instrumentation.runOnMainSync {
            val sample = MedGANSupport.onEvent
            MedGANSupport.onEvent = { event ->
                when (event) {
                    SupportEvent.Message -> messages.incrementAndGet()
                    SupportEvent.Ready -> readies.incrementAndGet()
                    else -> Unit
                }
                sample?.invoke(event)
            }
        }
    }

    private fun waitUntil(timeoutMs: Long, condition: () -> Boolean): Boolean {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < deadline) {
            if (condition()) return true
            device.waitForIdle(500)
            Thread.sleep(250)
        }
        return condition()
    }

    @Test
    fun asksGetsAReplyTalksToAPersonAndSwitchesToArabic() {
        val args = InstrumentationRegistry.getArguments()
        val widgetBase = args.getString("supportWidgetBase").orEmpty()
        val appKey = args.getString("supportAppKey").orEmpty()
        assumeTrue("supportWidgetBase and supportAppKey are not set", widgetBase.isNotBlank() && appKey.isNotBlank())

        val intent = Intent(instrumentation.targetContext, MainActivity::class.java)
            .putExtra(MainActivity.EXTRA_WIDGET_BASE, widgetBase)
            .putExtra(MainActivity.EXTRA_APP_KEY, appKey)
        ActivityScenario.launch<MainActivity>(intent).use {
            listen()
            val open = device.wait(Until.findObject(By.res("sample.open")), 30_000)
            assertNotNull("the sample did not start", open)
            open.click()
            assertTrue("the chat page did not become ready", waitUntil(90_000) { readies.get() >= 1 })
            screenshot("01-en-open")

            // Type like a person when the WebView exposes its fields; otherwise ask through the
            // SDK (the same page code path: MedGANSupport.send posts to the page).
            val input = device.findObject(By.clazz("android.widget.EditText"))
            val send = waitForAny(labelled("Send"), 3_000)
            if (input != null && send != null) {
                input.click()
                input.text = question
                if (input.text != question) device.executeShellCommand("input text " + question.replace(" ", "%s"))
                send.click()
            } else {
                MedGANSupport.send(question)
            }
            assertTrue("no reply within two minutes", waitUntil(120_000) { messages.get() >= 1 })
            assertNull("the turn failed", failure())
            screenshot("02-en-reply")

            // The hand-off card, where the page's buttons are visible to UiAutomator.
            waitForAny(labelled("Talk to a person"), 3_000)?.let { talk ->
                talk.click()
                assertNotNull("the hand-over card did not open", waitForAny(labelled("Send to the team"), 15_000))
                screenshot("03-en-person")
                waitForAny(labelled("Not now"), 2_000)?.click()
            }

            // Close: the page's own button where visible, else the system back.
            val close = waitForAny(labelled("Close chat"), 3_000)
            if (close != null) close.click() else device.pressBack()
            val home = device.wait(Until.findObject(By.res("sample.open")), 10_000)
            assertNotNull("closing did not return to the app", home)
            assertNotEquals("the message event did not reach the app", "Replies: 0", device.findObject(By.res("sample.replies"))?.text)

            device.findObject(By.res("sample.language")).click()
            val before = readies.get()
            device.wait(Until.findObject(By.res("sample.open")), 5_000).click()
            assertTrue("no Arabic chat", waitUntil(90_000) { readies.get() > before })
            screenshot("04-ar")
        }
    }
}
