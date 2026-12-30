# medgan_support (Flutter)

The MedGAN Support chat for Flutter apps. It shows the **same chat as the website widget** (the
widget's page, `{widgetBase}/v1/app.html`) in a locked-down WebView, with the same rules as the
iOS, Android and React Native SDKs in this repository: the chat looks and behaves exactly like
the web widget (streaming answers, the AI-assistant notice, suggestions, confirmations, talking
to a person, Arabic right to left, restored conversations) and gets every widget release without
an app update.

## Before you start

Create an **app key** (`mk_...`) on the Install page (choose **Flutter**) and note the **widget
base** (the widget domain, for example `https://widget.support.medgan.ai`). App keys are public
identifiers, not secrets, but keep both in build configuration (for example `--dart-define`)
rather than in code, so test and production builds use their own workspace.

## Install

```yaml
dependencies:
  medgan_support:
    git:
      url: https://github.com/medgan-ai/medgan-support-sdks
      path: flutter
      ref: main
```

Needs Flutter 3.22 or newer. Android `minSdkVersion` 21 or newer (a requirement of
`webview_flutter`); iOS 13 or newer.

## Use

```dart
import 'package:medgan_support/medgan_support.dart';

class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: SupportChat(
          widgetBase: const String.fromEnvironment('SUPPORT_WIDGET_BASE'),
          appKey: const String.fromEnvironment('SUPPORT_APP_KEY'),
          onClose: () => Navigator.of(context).pop(),
        ),
      ),
    );
  }
}
```

`SupportChat` fills its parent. The chat's own close button calls `onClose`.

| Parameter | |
|---|---|
| `widgetBase`, `appKey` | the two values from the Install page. A widget base that is not https, or a key that does not start with `mk_`, shows the "not available" message and loads nothing |
| `language` | `SupportLanguage.en` or `SupportLanguage.ar`; omit to follow the device |
| `customerToken` | a short-lived customer token from your backend for a signed-in customer; `null` for an anonymous visitor. Changing it signs in (`identify`) or out (`logout`) |
| `anonymousIdStore` | where the app keeps the anonymous id (see below) |
| `controller` | a `SupportChatController`: `send(text)` asks on the user's behalf (waits, at most 5 texts, until the chat is ready), `reload()` loads the page again |
| `onEvent` | `ready`, `unavailable` (with a `code`), `close`, `message`, `escalated`, `identified` |
| `onClose` | the user pressed the close button |

### Signed-in customers

Your backend signs a short-lived JWT for the signed-in customer. In MedGAN Support, open
**Settings > Customer identity** and enter your token **issuer**, **audience** and public keys (a
https JWKS URL, or paste the JWKS). Sign tokens on your server only, never in app code:

- `alg` RS256, RS384, RS512, ES256 or ES384, with a `kid` header that is in your JWKS
- `sub` your customer id; `iss` and `aud` as entered in Settings; `exp` a few minutes ahead
- `email` with `email_verified: true` when the email is verified (records are matched on it)

A token that fails verification is rejected, not treated as anonymous. Pass the token as
`customerToken`, and `null` when the customer signs out. A conversation that started anonymously
goes with the customer who signs in.

### The anonymous id

The page can keep a conversation when the WebView's storage is cleared if the app keeps an
anonymous id for it. Pass an `anonymousIdStore` backed by the Keychain or Keystore, for example
with `flutter_secure_storage`:

```dart
class SecureIdStore implements AnonymousIdStore {
  const SecureIdStore();
  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read(String slot) => _storage.read(key: 'medgan.support.$slot');

  @override
  Future<void> write(String slot, String id) => _storage.write(key: 'medgan.support.$slot', value: id);
}
```

The id is 32 random hex characters from `Random.secure()`. Without a store the conversation
still continues across launches through the WebView's own storage.

## What the WebView does

- JavaScript on. Only `https://{widget domain}` loads in the main frame: any other main-frame
  navigation is cancelled and an http(s) link opens in the system browser; sub-frame
  navigations are cancelled.
- Messages from the page are acted on only while the WebView is on the widget's own origin, and
  only up to 65,536 characters.
- A page that does not say `ready` in 20 s ends in the "Try again" message (`unavailable`, code
  `timeout`); a failed load of the chat page ends in it too (code `network`).

Unlike the native SDKs, the Flutter package cannot see that the web process was killed (the
`webview_flutter` API has no such callback), so there is no automatic reload for it. File access
follows the platform defaults (off for apps targeting Android 11 or newer).

## Develop

```bash
cd flutter
flutter pub get
flutter analyze
flutter test
```
