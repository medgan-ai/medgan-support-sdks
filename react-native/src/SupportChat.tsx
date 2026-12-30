import { forwardRef, useCallback, useEffect, useImperativeHandle, useMemo, useRef, useState } from "react";
import { ActivityIndicator, Linking, Platform, Pressable, Text, View, type StyleProp, type ViewStyle } from "react-native";
import { WebView, type WebViewMessageEvent } from "react-native-webview";
import {
  BRIDGE_SHIM,
  LOAD_TIMEOUT_SECONDS,
  MAX_QUEUED_TEXTS,
  ReloadBudget,
  SDK_VERSION,
  decideNavigation,
  detectLanguage,
  hostScript,
  isAnonymousId,
  isWidgetOrigin,
  newAnonymousId,
  parsePageMessage,
  validateConfiguration,
  type HostMessage,
  type SupportConfiguration,
  type SupportEvent,
  type SupportLanguage,
} from "./core";

/** Where the app keeps the anonymous id. Use secure storage (the Keychain or Keystore, for
 *  example react-native-keychain): with it, the conversation survives the WebView's storage
 *  being cleared. Without one the id lasts until the app closes, and the WebView's own
 *  storage keeps the conversation across launches. `slot` separates workspaces. */
export interface AnonymousIdStore {
  get(slot: string): Promise<string | null | undefined>;
  set(slot: string, id: string): Promise<void>;
}

export interface SupportChatProps {
  /** The widget domain from the Install page, for example https://widget.support.medgan.ai. */
  widgetBase: string;
  /** The app key (mk_...) from the Install page. */
  appKey: string;
  /** Force a language; omit to follow the device. */
  language?: SupportLanguage;
  /** A short-lived customer token from your backend for a signed-in customer; null or omitted
   *  for an anonymous visitor. Changing it signs in or out. */
  customerToken?: string | null;
  anonymousIdStore?: AnonymousIdStore;
  onEvent?: (event: SupportEvent) => void;
  /** The user pressed the chat's close button: dismiss the screen. */
  onClose?: () => void;
  style?: StyleProp<ViewStyle>;
}

export interface SupportChatHandle {
  /** Asks on the user's behalf; waits (at most 5 texts) until the chat is ready. */
  send(text: string): void;
  /** Loads the chat page again. */
  reload(): void;
}

type Status = "loading" | "ready" | "unavailable";

const STRINGS = {
  en: { unavailable: "The chat is not available right now.", retry: "Try again" },
  ar: { unavailable: "المحادثة غير متاحة حالياً.", retry: "إعادة المحاولة" },
};

function deviceLocale(): string | undefined {
  try {
    return Intl.DateTimeFormat().resolvedOptions().locale;
  } catch {
    return undefined;
  }
}

/** The MedGAN Support chat: the same page as the website widget, in a locked-down WebView. */
export const SupportChat = forwardRef<SupportChatHandle, SupportChatProps>(function SupportChat(props, ref) {
  const { widgetBase, appKey, customerToken = null, anonymousIdStore, onEvent, onClose, style } = props;
  const language = props.language ?? detectLanguage(deviceLocale());

  const configured = useMemo(() => {
    try {
      return { configuration: validateConfiguration(widgetBase, appKey) as SupportConfiguration | null };
    } catch {
      return { configuration: null };
    }
  }, [widgetBase, appKey]);
  const configuration = configured.configuration;

  const [status, setStatus] = useState<Status>(configuration ? "loading" : "unavailable");
  const [attempt, setAttempt] = useState(0);
  const web = useRef<WebView>(null);
  const initialized = useRef(false);
  const carriedToken = useRef<string | null>(null);
  const carriedLanguage = useRef<SupportLanguage>(language);
  const queue = useRef<string[]>([]);
  const budget = useRef(new ReloadBudget());
  const anonymousId = useRef<string | null>(null);
  // Latest values for callbacks the WebView holds on to.
  const latest = useRef({ language, customerToken, onEvent, onClose });
  latest.current = { language, customerToken, onEvent, onClose };

  const emit = useCallback((event: SupportEvent) => latest.current.onEvent?.(event), []);
  const run = useCallback((message: HostMessage) => web.current?.injectJavaScript(hostScript(message)), []);

  const fail = useCallback(
    (code: string) => {
      setStatus("unavailable");
      emit({ type: "unavailable", code });
    },
    [emit],
  );

  const reload = useCallback(() => {
    initialized.current = false;
    setStatus("loading");
    setAttempt((n) => n + 1);
  }, []);

  useImperativeHandle(
    ref,
    () => ({
      send(text: string) {
        const trimmed = text.trim();
        if (!trimmed) return;
        if (initialized.current) run({ type: "send", text: trimmed });
        else queue.current = [...queue.current, trimmed].slice(-MAX_QUEUED_TEXTS);
      },
      reload() {
        budget.current.reset();
        reload();
      },
    }),
    [reload, run],
  );

  // The anonymous id: read once per workspace, made and stored when there is none.
  const slot = configuration?.slot;
  const idReady = useRef<Promise<void>>(Promise.resolve());
  useEffect(() => {
    if (!slot) return;
    anonymousId.current = null;
    idReady.current = (async () => {
      try {
        const stored = await anonymousIdStore?.get(slot);
        if (isAnonymousId(stored)) {
          anonymousId.current = stored;
          return;
        }
        const made = newAnonymousId();
        if (made) {
          anonymousId.current = made;
          await anonymousIdStore?.set(slot, made);
        }
      } catch {
        // Without an id the page makes its own; the chat still works.
      }
    })();
  }, [slot, anonymousIdStore]);

  // A page that never says ready ends in the retry message instead of a spinner forever.
  useEffect(() => {
    if (status !== "loading" || !configuration) return;
    const timer = setTimeout(() => fail("timeout"), LOAD_TIMEOUT_SECONDS * 1000);
    return () => clearTimeout(timer);
  }, [status, attempt, configuration, fail]);

  // Texts waiting for a page were written for the customer who signed out: they never reach the next.
  const lastToken = useRef(customerToken);
  useEffect(() => {
    if (lastToken.current && !customerToken) queue.current = [];
    lastToken.current = customerToken;
  }, [customerToken]);

  // The customer signed in or out while the chat was open.
  useEffect(() => {
    if (!initialized.current || carriedToken.current === customerToken) return;
    carriedToken.current = customerToken;
    if (customerToken) run({ type: "identify", token: customerToken });
    else run({ type: "logout" });
  }, [customerToken, run]);

  useEffect(() => {
    if (!initialized.current || carriedLanguage.current === language) return;
    carriedLanguage.current = language;
    run({ type: "language", lang: language });
  }, [language, run]);

  const initialize = useCallback(async () => {
    if (!configuration) return;
    await idReady.current;
    const { language: lang, customerToken: token } = latest.current;
    carriedToken.current = token;
    carriedLanguage.current = lang;
    run({
      type: "init",
      key: configuration.appKey,
      platform: Platform.OS === "ios" ? "ios" : "android",
      version: SDK_VERSION,
      lang,
      ...(anonymousId.current ? { anonymousId: anonymousId.current } : {}),
      ...(token ? { token } : {}),
    });
    initialized.current = true;
    const waiting = queue.current;
    queue.current = [];
    for (const text of waiting) run({ type: "send", text });
  }, [configuration, run]);

  const onMessage = useCallback(
    (event: WebViewMessageEvent) => {
      // Only the widget's own page may talk to the app.
      if (!configuration || !isWidgetOrigin(event.nativeEvent.url ?? "", configuration)) return;
      const message = parsePageMessage(event.nativeEvent.data);
      if (!message) return;
      switch (message.type) {
        case "loaded":
          void initialize();
          break;
        case "ready":
          setStatus("ready");
          emit({ type: "ready" });
          break;
        case "unavailable":
          fail(message.code);
          break;
        case "close":
          emit({ type: "close" });
          latest.current.onClose?.();
          break;
        case "event":
          emit(message.event);
          break;
      }
    },
    [configuration, emit, fail, initialize],
  );

  const onShouldStart = useCallback(
    (request: { url: string; isTopFrame?: boolean; navigationType?: string }) => {
      if (!configuration) return false;
      const decision = decideNavigation(request.url, configuration, {
        // iOS reports a tapped link as "click"; Android reports no type, and a page that is not
        // the widget's own never loads there, so a top-frame request to it is a tapped link.
        userInitiated: request.navigationType === "click" || (Platform.OS === "android" && request.isTopFrame !== false),
        mainFrame: request.isTopFrame !== false,
      });
      if (decision === "openExternally") void Linking.openURL(request.url).catch(() => undefined);
      return decision === "allow";
    },
    [configuration],
  );

  // The web process was killed: reload up to 3 times by itself, then show the retry message.
  const onProcessGone = useCallback(() => {
    if (budget.current.consume()) reload();
    else fail("crash");
  }, [fail, reload]);

  const text = STRINGS[language];
  if (!configuration || status === "unavailable") {
    return (
      <View style={[{ flex: 1, alignItems: "center", justifyContent: "center", padding: 24 }, style]}>
        <Text style={{ textAlign: "center", marginBottom: 12 }}>{text.unavailable}</Text>
        {configuration ? (
          <Pressable
            accessibilityRole="button"
            onPress={() => {
              budget.current.reset();
              reload();
            }}
          >
            <Text style={{ fontWeight: "600" }}>{text.retry}</Text>
          </Pressable>
        ) : null}
      </View>
    );
  }

  return (
    <View style={[{ flex: 1 }, style]}>
      <WebView
        key={attempt}
        ref={web}
        source={{ uri: configuration.pageUrl }}
        originWhitelist={["https://*"]}
        javaScriptEnabled
        domStorageEnabled
        allowFileAccess={false}
        allowFileAccessFromFileURLs={false}
        allowUniversalAccessFromFileURLs={false}
        allowsLinkPreview={false}
        mixedContentMode="never"
        setSupportMultipleWindows={false}
        thirdPartyCookiesEnabled={false}
        sharedCookiesEnabled={false}
        incognito={false}
        webviewDebuggingEnabled={typeof __DEV__ !== "undefined" && __DEV__}
        injectedJavaScriptBeforeContentLoaded={BRIDGE_SHIM}
        onMessage={onMessage}
        onShouldStartLoadWithRequest={onShouldStart}
        onError={() => fail("network")}
        onHttpError={() => fail("network")}
        onContentProcessDidTerminate={onProcessGone}
        onRenderProcessGone={onProcessGone}
      />
      {status === "loading" ? (
        <View pointerEvents="none" style={{ position: "absolute", top: 0, right: 0, bottom: 0, left: 0, alignItems: "center", justifyContent: "center" }}>
          <ActivityIndicator />
        </View>
      ) : null}
    </View>
  );
});

declare const __DEV__: boolean | undefined;
