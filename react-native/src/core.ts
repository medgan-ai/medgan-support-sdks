// The rules of the chat page contract (docs/install/mobile-bridge.md in mg-support-backend),
// the same as the iOS and Android SDKs: what the configuration may be, what the app says to the
// page, what the page says back, and where the WebView may go. No React Native imports, so it
// is unit tested in Node.

/** Sent by the page as `X-Client: <platform>/<version>`; the backend accepts x.y.z only. */
export const SDK_VERSION = "1.0.0";

export type SupportLanguage = "en" | "ar";
export type SupportPlatform = "ios" | "android";

/** What the chat page tells the app. */
export type SupportEvent =
  | { type: "ready" }
  | { type: "unavailable"; code: string }
  | { type: "close" }
  | { type: "message" }
  | { type: "escalated" }
  | { type: "identified" };

export type ConfigurationProblem = "invalid_widget_base" | "invalid_app_key";

export class SupportConfigurationError extends Error {
  constructor(readonly problem: ConfigurationProblem) {
    super(
      problem === "invalid_widget_base"
        ? "widgetBase must be an https URL, for example https://widget.example.com"
        : "appKey must be an app key that starts with mk_",
    );
    this.name = "SupportConfigurationError";
  }
}

export interface SupportConfiguration {
  /** The widget base without a trailing slash. */
  widgetBase: string;
  appKey: string;
  /** The only host the chat's WebView may load, lowercased. */
  host: string;
  /** The explicit port, or null for the https default (443 is the same as none). */
  port: number | null;
  /** The chat page. */
  pageUrl: string;
  /** Keeps two workspaces in one app apart in storage. The key itself is public. */
  slot: string;
}

// https://host[:port][/path]: no user info, query or fragment. Parsed by hand: React Native's
// URL class does not implement host and port on every engine.
const HTTPS_URL = /^https:\/\/([a-z0-9]([a-z0-9.-]*[a-z0-9])?)(?::(\d{1,5}))?(\/[^\s?#@]*)?$/i;
// The page's own rule: mk_ and 8 to 61 more characters.
const APP_KEY = /^mk_[A-Za-z0-9_-]{8,61}$/;

function normalizedPort(port: string | undefined): number | null {
  const value = port ? Number(port) : NaN;
  return Number.isInteger(value) && value > 0 && value <= 65535 && value !== 443 ? value : null;
}

export function validateConfiguration(widgetBase: string, appKey: string): SupportConfiguration {
  const base = widgetBase.trim().replace(/\/+$/, "");
  const match = HTTPS_URL.exec(base);
  if (!match) throw new SupportConfigurationError("invalid_widget_base");
  const key = appKey.trim();
  if (!APP_KEY.test(key)) throw new SupportConfigurationError("invalid_app_key");
  return {
    widgetBase: base,
    appKey: key,
    host: match[1].toLowerCase(),
    port: normalizedPort(match[3]),
    pageUrl: `${base}/v1/app.html`,
    slot: key.slice(3, 15),
  };
}

/** Arabic when the device's first preferred language is Arabic, otherwise English. */
export function detectLanguage(locale: string | undefined): SupportLanguage {
  return (locale ?? "").toLowerCase().startsWith("ar") ? "ar" : "en";
}

// ── App to page ───────────────────────────────────────────────────────────────

export type HostMessage =
  | { type: "init"; key: string; platform: SupportPlatform; version: string; lang: SupportLanguage; anonymousId?: string; token?: string }
  | { type: "open" }
  | { type: "identify"; token: string }
  | { type: "logout" }
  | { type: "language"; lang: SupportLanguage }
  | { type: "send"; text: string };

/** The JavaScript that hands a message to the page. The payload is JSON, never pasted in as
 *  text, so quotes, newlines and `</script>` stay data. */
export function hostScript(message: HostMessage): string {
  const json = JSON.stringify({ v: 1, ...message })
    // Line and paragraph separators are valid in JSON but end a line in older JavaScript.
    .replace(/\u2028/g, "\\u2028")
    .replace(/\u2029/g, "\\u2029");
  return `window.MedGANApp&&window.MedGANApp.receive(${json});true;`;
}

/** Runs before the page's own scripts. The page posts to `window.MedGANAndroid.postMessage(json)`
 *  when there is no WebKit handler; this hands that to React Native's channel. */
export const BRIDGE_SHIM =
  "window.MedGANAndroid={postMessage:function(m){window.ReactNativeWebView.postMessage(String(m));}};true;";

/** 32 random hex characters, kept by the app so the conversation survives the WebView's
 *  storage being cleared. Null when the device has no secure random source: the id is optional,
 *  and a guessable one would be worse than none. */
export function newAnonymousId(random: (bytes: Uint8Array) => void = defaultRandom): string | null {
  try {
    const bytes = new Uint8Array(16);
    random(bytes);
    return Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
  } catch {
    return null;
  }
}

function defaultRandom(bytes: Uint8Array): void {
  const crypto = (globalThis as { crypto?: { getRandomValues?: (a: Uint8Array) => Uint8Array } }).crypto;
  if (!crypto?.getRandomValues) throw new Error("no secure random source");
  crypto.getRandomValues(bytes);
}

export const isAnonymousId = (value: unknown): value is string => typeof value === "string" && /^[0-9a-f]{32}$/.test(value);

// ── Page to app ───────────────────────────────────────────────────────────────

/** Longest JSON text accepted from the page, in UTF-16 units (as on iOS and Android). */
export const MAX_BODY_LENGTH = 65_536;

export type PageMessage =
  | { type: "loaded" }
  | { type: "ready" }
  | { type: "unavailable"; code: string }
  | { type: "close" }
  | { type: "event"; event: SupportEvent };

export function parsePageMessage(body: unknown): PageMessage | null {
  if (typeof body !== "string" || body.length > MAX_BODY_LENGTH) return null;
  let message: unknown;
  try {
    message = JSON.parse(body);
  } catch {
    return null;
  }
  if (!message || typeof message !== "object") return null;
  const m = message as Record<string, unknown>;
  if (m.v !== 1 || typeof m.type !== "string") return null;
  switch (m.type) {
    case "loaded":
    case "ready":
    case "close":
      return { type: m.type };
    case "unavailable":
      return { type: "unavailable", code: (typeof m.code === "string" ? m.code : "").slice(0, 40) };
    case "event":
      return m.name === "message" || m.name === "escalated" || m.name === "identified" ? { type: "event", event: { type: m.name } } : null;
    default:
      return null;
  }
}

// ── Where the WebView may go ──────────────────────────────────────────────────

function origin(url: string): { scheme: string; host: string; port: number | null } | null {
  const match = /^(https?):\/\/([^/:?#@\s]+)(?::(\d{1,5}))?(?:[/?#]|$)/i.exec(url);
  return match ? { scheme: match[1].toLowerCase(), host: match[2].toLowerCase(), port: normalizedPort(match[3]) } : null;
}

/** Whether `url` is on the widget's own origin: https, the same host and the same port. */
export function isWidgetOrigin(url: string, configuration: SupportConfiguration): boolean {
  const o = origin(url);
  return !!o && o.scheme === "https" && o.host === configuration.host && o.port === configuration.port;
}

export type NavigationDecision = "allow" | "openExternally" | "cancel";

export function decideNavigation(
  url: string,
  configuration: SupportConfiguration,
  { userInitiated, mainFrame }: { userInitiated: boolean; mainFrame: boolean },
): NavigationDecision {
  const o = origin(url);
  if (!o) return "cancel";
  if (mainFrame && isWidgetOrigin(url, configuration)) return "allow";
  // Another http(s) link the user tapped opens in the system browser; anything else is dropped.
  if (userInitiated) return "openExternally";
  return "cancel";
}

// ── Limits for one chat screen ────────────────────────────────────────────────

/** Seconds the page may take to become ready before the screen shows its retry message. */
export const LOAD_TIMEOUT_SECONDS = 20;

/** How many times the screen reloads the page by itself after the web process was killed. */
export class ReloadBudget {
  private used = 0;
  constructor(readonly limit = 3) {}
  /** Takes one automatic reload; false when none is left. */
  consume(): boolean {
    if (this.used >= this.limit) return false;
    this.used += 1;
    return true;
  }
  /** A reload the user asked for starts a fresh budget. */
  reset(): void {
    this.used = 0;
  }
}

/** At most this many texts wait for a page that is not ready. */
export const MAX_QUEUED_TEXTS = 5;
