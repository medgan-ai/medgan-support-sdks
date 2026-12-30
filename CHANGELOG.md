# Changelog

All notable changes to the MedGAN Support mobile SDKs. Versions follow semver; iOS and
Android are released together under the same tag.

## 1.0.0

First release of the iOS (`MedGANSupport`, Swift Package), Android (`ai.medgan:support`),
Flutter (`medgan_support`) and React Native (`@medgan/support-react-native`) SDKs.

- The chat is the website widget's own page (`{widgetBase}/v1/app.html`) in a WebView, so the
  apps and the web show the same chat.
- `configure(widgetBase, appKey, language)` with https and `mk_` key validation; no URL or key
  is built in. `identify(token)`, `logout()`, `setLanguage`, `send(text)` and `onEvent`
  (ready, unavailable, close, message, escalated, identified). Calls made while the chat is
  closed are applied when it opens; at most 5 texts wait, and `logout()` drops them.
- Calling `configure` with a different `appKey` drops the customer token: call
  `identify(token)` again after switching workspaces.
- iOS: `SupportChatView` (SwiftUI) and `SupportChatViewController` (UIKit) on WKWebView.
  Android: `SupportChat()` (Compose) and `SupportChatActivity`, with `minSdk` 24 and Android
  System WebView 74 or newer. Flutter and React Native: the same chat with the same rules.
- Hardened WebViews: only the widget host over https, other links in the system browser, no
  file or content access, messages accepted only from the widget page, JSON-encoded messages
  to the page, debugging only in debug builds.
- When the chat cannot load, or the page is not ready after 20 s, a native message with Try
  again is shown. A web process that dies is reloaded up to 3 times first.
- The anonymous id (32 lowercase hex) is kept in the Keychain (iOS) or in Keystore-encrypted
  preferences (Android) and passed to the page; the customer token is never stored.
- Sample apps: full-screen chat, language toggle, sign in with a token.
