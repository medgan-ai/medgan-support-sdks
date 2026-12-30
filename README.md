# MedGAN Support mobile SDKs

iOS and Android SDKs for MedGAN Support. They show the **same chat as the website widget**
(the widget's TypeScript page, `{widgetBase}/v1/app.html`) in a WebView, behind a small native
API: configure, sign in and out, language, ask on the user's behalf, and events. The chat looks
and behaves exactly like the web widget (streaming answers, the AI-assistant notice,
suggestions, confirmations, talking to a person, Arabic right to left, restored conversations)
and gets every widget release without an app update.

| | iOS | Android |
|---|---|---|
| Package | Swift Package `MedGANSupport` (repo root) | `ai.medgan:support` (`android/support`) |
| Minimum | iOS 15, Swift 5.9 | API 24, Kotlin 2.x, compileSdk 35 |
| UI | `SupportChatView` (SwiftUI), `SupportChatViewController` (UIKit) | `SupportChat()` (Jetpack Compose), `SupportChatActivity` |
| Sample | `Samples/iOS` (XcodeGen) | `android/sample` |

Before you start, create an **app key** (`mk_...`) on the Install page (choose iOS or Android)
and note the **widget base** (the widget domain, for example `https://widget.support.medgan.ai`).
App keys are public identifiers, not secrets, but keep both in build configuration rather than
in code so test and production builds use their own workspace. The SDKs contain no URL or key
of their own.

## iOS

### Install

In Xcode, File > Add Package Dependencies, enter
`https://github.com/medgan-ai/medgan-support-sdks` and choose the `MedGANSupport` library. Or in
`Package.swift`:

```swift
.package(url: "https://github.com/medgan-ai/medgan-support-sdks", from: "1.0.0"),
// target dependency:
.product(name: "MedGANSupport", package: "medgan-support-sdks"),
```

### Use

```swift
import MedGANSupport

// At launch. Values from your build configuration (for example an xcconfig into Info.plist).
try MedGANSupport.configure(widgetBase: widgetBase, appKey: appKey)   // language: .ar to force Arabic

// SwiftUI: full screen. The chat's close button calls onClose (or dismisses the presentation).
.fullScreenCover(isPresented: $chatOpen) { SupportChatView(onClose: { chatOpen = false }) }

// UIKit
present(SupportChatViewController(), animated: true)

// When a customer signs in (a short-lived JWT from your backend) and out:
MedGANSupport.identify(token: customerToken)
MedGANSupport.logout()

MedGANSupport.setLanguage(.ar)                      // nil follows the device
MedGANSupport.send("Where is my order 4471?")        // asks on the user's behalf when the chat shows
MedGANSupport.onEvent = { event in                   // .ready, .unavailable(code:), .close, .message, .escalated, .identified
    print(event)
}
```

`configure` throws `SupportConfigurationError` when the widget base is not https or the key is
not an `mk_` key. Call everything on the main thread.

## Android

### Install

```kotlin
dependencies {
    implementation("ai.medgan:support:1.0.0")
}
```

Until the artifact is on Maven Central, build it locally with
`gradle :support:publishToMavenLocal` (in `android/`) and add `mavenLocal()` to your
repositories.

### Use

```kotlin
import ai.medgan.support.MedGANSupport
import ai.medgan.support.SupportChat
import ai.medgan.support.SupportChatActivity

// In Application.onCreate, with values from BuildConfig (for example from gradle properties).
MedGANSupport.configure(context, BuildConfig.SUPPORT_WIDGET_BASE, BuildConfig.SUPPORT_APP_KEY)

// In a Compose screen, full screen (the chat's close button calls onClose, or finishes the activity):
SupportChat(Modifier.fillMaxSize().safeDrawingPadding(), onClose = { showChat = false })
// Or without Compose:
startActivity(SupportChatActivity.intent(context))

// When a customer signs in and out:
MedGANSupport.identify(customerToken)
MedGANSupport.logout()

MedGANSupport.setLanguage(SupportLanguage.AR)        // null follows the device
MedGANSupport.send("Where is my order 4471?")
MedGANSupport.onEvent = { event -> Log.d("support", event.toString()) }   // SupportEvent.Ready, Unavailable(code), Close, Message, Escalated, Identified
```

`configure` throws `IllegalArgumentException` for an invalid widget base or key. The calls may
be made from any thread; events arrive on the main thread. If your app minifies, the SDK's
consumer rules keep the JavaScript interface.

## Behaviour

- The SDK loads `{widgetBase}/v1/app.html`, waits for the page's `loaded` message, then sends
  `init` with the app key, `platform` (`ios` or `android`), the SDK version (the page sends it as
  `X-Client: ios/1.0.0` or `android/1.0.0`), the language, the anonymous id and the customer
  token if signed in. After `ready` it sends `open`, then anything waiting: `identify`,
  `logout`, `language` and `send`. Calls made while no chat is showing are applied when it
  next opens (a sign-in in between still hands the anonymous conversation over; after a
  sign-out the next page starts anonymous and a new conversation).
- `identify(token)`: the page hands an anonymous conversation in progress to the customer.
  `logout()`: the page starts a new anonymous conversation.
- Messages from the page are only accepted from the widget's own https page in the main frame.
  Messages to the page are JSON-encoded (never pasted into the script as text).
- `unavailable` (a refused key, a network failure, the page not loading) shows a native message
  with Try again. If the WebView's web process dies, the page is loaded again.
- The page's close button raises `close` and dismisses the screen.

## WebView security settings

| Setting | iOS (WKWebView) | Android (WebView) |
|---|---|---|
| JavaScript | on | on |
| What may load | only `https://{widget host}` in the main frame; other http(s) links the user taps open in the system browser (`UIApplication.open`); everything else is cancelled; no pop-up windows | the same with `shouldOverrideUrlLoading` and an `ACTION_VIEW` intent; no multiple windows |
| Files | no file URLs are ever loaded | `allowFileAccess`, `allowContentAccess`, file-URL access off; mixed content never |
| Bridge | a `WKScriptMessageHandler` named `medgan`, held through a weak proxy; messages only from the widget's https main frame | `MedGANAndroid` as an androidx.webkit web message listener for exactly `https://{widget host}`, main frame only; on WebViews without that feature the chat shows the unavailable message (no `addJavascriptInterface` fallback, which would be open to every frame). Parsed with `org.json`, handled on the main thread |
| Storage | the default persistent `WKWebsiteDataStore` | DOM storage on (persistent) |
| User agent | the system one | the system one |
| Debugging | Web Inspector (`isInspectable`) in DEBUG builds of the SDK only | `WebView.setWebContentsDebuggingEnabled` only when the app is debuggable |

## Privacy: what is stored where

| What | Where |
|---|---|
| Anonymous visitor id (random, 32 lowercase hex), passed to the page as `anonymousId` | Native: iOS Keychain (generic password, `AfterFirstUnlockThisDeviceOnly`); Android SharedPreferences `ai.medgan.support`, AES-256-GCM encrypted with a key in the Android Keystore |
| Customer token | Native memory only, never stored; given to the page, which keeps it in memory |
| Current session id | The WebView's storage (the page's `localStorage` on the widget domain), as on the website |
| Messages | Not stored on the device; the page restores them from the API |

Because the anonymous id is kept natively, the conversation survives the WebView's storage
being cleared. If secure storage is unavailable, the id is kept in memory for that launch only.
On Android, values restored from a backup onto another device cannot be decrypted and are
ignored, so the visitor starts fresh; the SDK does not need to be in your backup rules.

## Sample apps

Both read the workspace from build configuration and show how to set it when it is empty. Each
has a home screen (open the chat full screen, ask a prepared question with `send`, a language
toggle, "Sign in with a token" calling `identify`, and the last event) and the chat full screen.

- iOS: `brew install xcodegen`, then `cd Samples/iOS && xcodegen generate` and open
  `SupportSample.xcodeproj`. Put `SUPPORT_WIDGET_BASE = https:/$()/your-widget-domain` and
  `SUPPORT_APP_KEY = mk_...` in `Samples/iOS/Config/Local.xcconfig` (git-ignored), or pass
  them to `xcodebuild` as build settings.
- Android: in `android/`, `gradle :sample:installDebug -PsupportWidgetBase=https://your-widget-domain -PsupportAppKey=mk_...`
  (or put the two properties in `~/.gradle/gradle.properties`).

The repository has no `gradle-wrapper.jar` yet (`gradlew` and `gradle-wrapper.properties` are
in place). Run `gradle wrapper --gradle-version 8.11.1` once in `android/` with a local Gradle
and commit the jar to use `./gradlew`; until then use `gradle` 8.11.1 directly, as CI does.

