# @medgan/support-react-native

The MedGAN Support chat for React Native apps. It shows the **same chat as the website widget**
(the widget's page, `{widgetBase}/v1/app.html`) in a locked-down WebView, with the same rules as
the iOS and Android SDKs in this repository: the chat looks and behaves exactly like the web
widget (streaming answers, the AI-assistant notice, suggestions, confirmations, talking to a
person, Arabic right to left, restored conversations) and gets every widget release without an
app update.

## Before you start

Create an **app key** (`mk_...`) on the Install page (choose **React Native**) and note the
**widget base** (the widget domain, for example `https://widget.support.medgan.ai`). App keys
are public identifiers, not secrets, but keep both in build configuration rather than in code,
so test and production builds use their own workspace.

## Install

```bash
npm install @medgan/support-react-native react-native-webview
cd ios && pod install   # iOS
```

Peer dependencies: `react >= 18`, `react-native >= 0.73`, `react-native-webview >= 13`.

## Use

```tsx
import { SupportChat } from "@medgan/support-react-native";

export function HelpScreen({ navigation }) {
  return (
    <SupportChat
      widgetBase={Config.SUPPORT_WIDGET_BASE}
      appKey={Config.SUPPORT_APP_KEY}
      onClose={() => navigation.goBack()}
    />
  );
}
```

`SupportChat` fills its parent: put it in a screen or a modal. The chat's own close button calls
`onClose`.

| Prop | |
|---|---|
| `widgetBase`, `appKey` | the two values from the Install page. A widget base that is not https, or a key that does not start with `mk_`, shows the "not available" message and loads nothing |
| `language` | `"en"` or `"ar"`; omit to follow the device |
| `customerToken` | a short-lived customer token from your backend for a signed-in customer; `null` (or omitted) for an anonymous visitor. Changing it signs in (`identify`) or out (`logout`) |
| `anonymousIdStore` | where the app keeps the anonymous id (see below) |
| `onEvent` | `ready`, `unavailable` (with a `code`), `close`, `message`, `escalated`, `identified` |
| `onClose` | the user pressed the close button |
| `style` | the container's style |

Ask on the user's behalf with a ref (waits, at most 5 texts, until the chat is ready):

```tsx
const chat = useRef<SupportChatHandle>(null);
<SupportChat ref={chat} ... />;
chat.current?.send("Where is my order 4471?");
```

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
with `react-native-keychain`:

```tsx
import * as Keychain from "react-native-keychain";

const anonymousIdStore = {
  get: async (slot: string) => (await Keychain.getGenericPassword({ service: `medgan.support.${slot}` }))?.password,
  set: async (slot: string, id: string) => void (await Keychain.setGenericPassword("anonymous", id, { service: `medgan.support.${slot}` })),
};
```

The id is 32 random hex characters made from the device's secure random source
(`crypto.getRandomValues`; with Hermes add `react-native-get-random-values`). Without a secure
source no id is made, rather than a guessable one. Without a store the conversation still
continues across launches through the WebView's own storage.

## What the WebView does

- JavaScript on; file access, universal file access, mixed content, third-party cookies and
  extra windows off.
- Only `https://{widget domain}` loads. Any other navigation is cancelled, and an http(s) link
  the user taps opens in the system browser.
- Messages from the page are accepted only from the widget's own origin, capped at 65,536
  characters.
- A page that does not say `ready` in 20 s ends in the "Try again" message (`unavailable`,
  code `timeout`). A page that keeps killing the web process is reloaded 3 times, then the
  message shows (code `crash`).
- Debugging of the WebView is on only in development (`__DEV__`).

## Develop

```bash
npm ci
npm run typecheck
npm test
```
