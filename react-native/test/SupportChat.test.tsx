import { createElement, createRef, forwardRef, useImperativeHandle, useRef, type ReactNode } from "react";
import { act, create, type ReactTestRenderer } from "react-test-renderer";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

// The WebView and React Native are replaced by plain stand-ins that record how they are used.
const webViews: Array<{ props: Record<string, any>; injected: string[] }> = [];
const openURL = vi.fn(async (_url: string) => undefined);

vi.mock("react-native-webview", () => ({
  WebView: forwardRef((props: Record<string, any>, ref) => {
    // One record per mounted WebView (a new key is a new WebView); props are the latest render's.
    const holder = useRef<{ props: Record<string, any>; injected: string[] } | null>(null);
    if (!holder.current) {
      holder.current = { props, injected: [] };
      webViews.push(holder.current);
    }
    holder.current.props = props;
    const record = holder.current;
    useImperativeHandle(ref, () => ({ injectJavaScript: (js: string) => void record.injected.push(js) }));
    return createElement("webview");
  }),
}));
vi.mock("react-native", () => ({
  ActivityIndicator: "ActivityIndicator",
  Linking: { openURL: (url: string) => openURL(url) },
  Platform: { OS: "ios" },
  Pressable: ({ children, ...p }: { children: ReactNode }) => createElement("pressable", p, children),
  Text: ({ children }: { children: ReactNode }) => createElement("text", null, children),
  View: ({ children }: { children: ReactNode }) => createElement("view", null, children),
}));

import { SupportChat, type SupportChatHandle, type SupportChatProps } from "../src/SupportChat";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const BASE = "https://widget.example.com";
const KEY = "mk_abcdefghijkl";
const PAGE = `${BASE}/v1/app.html`;
const post = (body: object, url = PAGE) => ({ nativeEvent: { url, data: JSON.stringify({ v: 1, ...body }) } });

let tree: ReactTestRenderer;
const current = () => webViews[webViews.length - 1];
const injected = () => current().injected.map((js) => JSON.parse(js.slice(js.indexOf("receive(") + 8, js.lastIndexOf(");true;"))));
const flush = () => act(async () => void (await Promise.resolve()));

async function mount(props: Partial<SupportChatProps> = {}, ref = createRef<SupportChatHandle>()) {
  await act(async () => {
    tree = create(<SupportChat widgetBase={BASE} appKey={KEY} language="en" {...props} ref={ref} />);
  });
  return ref;
}
const receive = (body: object, url?: string) => act(async () => void current().props.onMessage(post(body, url)));

beforeEach(() => {
  webViews.length = 0;
  openURL.mockClear();
});
afterEach(() => {
  act(() => tree?.unmount());
  vi.useRealTimers();
});

describe("SupportChat", () => {
  it("loads the chat page in a locked-down WebView", async () => {
    await mount();
    const p = current().props;
    expect(p.source).toEqual({ uri: PAGE });
    expect(p.originWhitelist).toEqual(["https://*"]);
    expect(p.javaScriptEnabled).toBe(true);
    expect(p.allowFileAccess).toBe(false);
    expect(p.allowUniversalAccessFromFileURLs).toBe(false);
    expect(p.mixedContentMode).toBe("never");
    expect(p.setSupportMultipleWindows).toBe(false);
    expect(p.thirdPartyCookiesEnabled).toBe(false);
    expect(p.injectedJavaScriptBeforeContentLoaded).toContain("window.MedGANAndroid");
  });

  it("sends init when the page says loaded, with the key, platform, version and an anonymous id", async () => {
    const store = { get: vi.fn(async () => undefined), set: vi.fn(async () => undefined) };
    await mount({ language: "ar", customerToken: "tok", anonymousIdStore: store });
    await receive({ type: "loaded" });
    const [init] = injected();
    expect(init).toMatchObject({ v: 1, type: "init", key: KEY, platform: "ios", version: "1.0.0", lang: "ar", token: "tok" });
    expect(init.anonymousId).toMatch(/^[0-9a-f]{32}$/);
    expect(store.set).toHaveBeenCalledWith("abcdefghijkl", init.anonymousId);
  });

  it("reuses the stored anonymous id", async () => {
    const id = "c".repeat(32);
    const store = { get: vi.fn(async () => id), set: vi.fn(async () => undefined) };
    await mount({ anonymousIdStore: store });
    await receive({ type: "loaded" });
    expect(injected()[0].anonymousId).toBe(id);
    expect(store.set).not.toHaveBeenCalled();
  });

  it("starts without an id when the store fails", async () => {
    await mount({ anonymousIdStore: { get: async () => Promise.reject(new Error("keychain")), set: async () => undefined } });
    await receive({ type: "loaded" });
    expect(injected()[0]).toMatchObject({ type: "init", key: KEY });
  });

  it("ignores messages that do not come from the widget's own page", async () => {
    const onEvent = vi.fn();
    await mount({ onEvent });
    await receive({ type: "loaded" }, "https://evil.example.org/");
    await receive({ type: "ready" }, "http://widget.example.com/v1/app.html");
    expect(injected()).toEqual([]);
    expect(onEvent).not.toHaveBeenCalled();
  });

  it("queues texts for a chat that is not ready, at most five, and sends them after init", async () => {
    const ref = await mount();
    act(() => {
      for (let i = 1; i <= 7; i++) ref.current!.send(`q${i}`);
      ref.current!.send("   ");
    });
    expect(injected()).toEqual([]);
    await receive({ type: "loaded" });
    expect(injected().map((m) => m.type === "send" && m.text)).toEqual([false, "q3", "q4", "q5", "q6", "q7"]);
    act(() => ref.current!.send("after"));
    expect(injected().at(-1)).toMatchObject({ type: "send", text: "after" });
  });

  it("signs in and out when the customer token changes, and drops queued texts on logout", async () => {
    const ref = createRef<SupportChatHandle>();
    await mount({ customerToken: null }, ref);
    act(() => ref.current!.send("for the old customer"));
    await receive({ type: "loaded" });
    const before = injected().length;
    await act(async () => tree.update(<SupportChat widgetBase={BASE} appKey={KEY} language="en" customerToken="abc" ref={ref} />));
    expect(injected().slice(before)).toEqual([{ v: 1, type: "identify", token: "abc" }]);
    await act(async () => tree.update(<SupportChat widgetBase={BASE} appKey={KEY} language="en" customerToken={null} ref={ref} />));
    expect(injected().at(-1)).toEqual({ v: 1, type: "logout" });
  });

  it("drops queued texts when the customer signs out before the page is ready", async () => {
    const ref = createRef<SupportChatHandle>();
    await mount({ customerToken: "abc" }, ref);
    act(() => ref.current!.send("typed by the customer who signed out"));
    await act(async () => tree.update(<SupportChat widgetBase={BASE} appKey={KEY} language="en" customerToken={null} ref={ref} />));
    await receive({ type: "loaded" });
    expect(injected().map((m) => m.type)).toEqual(["init"]);
  });

  it("follows a language change", async () => {
    await mount({ language: "en" });
    await receive({ type: "loaded" });
    await act(async () => tree.update(<SupportChat widgetBase={BASE} appKey={KEY} language="ar" />));
    expect(injected().at(-1)).toEqual({ v: 1, type: "language", lang: "ar" });
  });

  it("reports ready, close and conversation events to the app", async () => {
    const onEvent = vi.fn();
    const onClose = vi.fn();
    await mount({ onEvent, onClose });
    await receive({ type: "ready" });
    await receive({ type: "event", name: "message" });
    await receive({ type: "event", name: "escalated" });
    await receive({ type: "close" });
    expect(onEvent.mock.calls.map(([e]) => e.type)).toEqual(["ready", "message", "escalated", "close"]);
    expect(onClose).toHaveBeenCalledTimes(1);
  });

  it("shows the retry message when the page is unavailable, in the visitor's language, and retries", async () => {
    const onEvent = vi.fn();
    await mount({ language: "ar", onEvent });
    await receive({ type: "unavailable", code: "key_invalid" });
    expect(onEvent).toHaveBeenCalledWith({ type: "unavailable", code: "key_invalid" });
    expect(JSON.stringify(tree.toJSON())).toContain("المحادثة غير متاحة حالياً.");
    const before = webViews.length;
    await act(async () => void tree.root.findByType("pressable" as never).props.onPress());
    expect(webViews.length).toBeGreaterThan(before);
  });

  it("does not load anything for a configuration the SDKs would refuse", async () => {
    await mount({ widgetBase: "http://widget.example.com" });
    expect(webViews).toHaveLength(0);
    expect(JSON.stringify(tree.toJSON())).toContain("The chat is not available right now.");
    await mount({ appKey: "wk_abcdefghijkl" });
    expect(webViews).toHaveLength(0);
  });

  it("ends a page that never says ready in the retry message after 20 seconds", async () => {
    vi.useFakeTimers();
    const onEvent = vi.fn();
    await mount({ onEvent });
    act(() => void vi.advanceTimersByTime(19_000));
    expect(onEvent).not.toHaveBeenCalled();
    act(() => void vi.advanceTimersByTime(1_500));
    expect(onEvent).toHaveBeenCalledWith({ type: "unavailable", code: "timeout" });
  });

  it("keeps navigation on the widget's page and opens tapped links in the system browser", async () => {
    await mount();
    const should = current().props.onShouldStartLoadWithRequest;
    expect(should({ url: PAGE, isTopFrame: true })).toBe(true);
    expect(should({ url: "https://example.org/help", isTopFrame: true, navigationType: "click" })).toBe(false);
    expect(openURL).toHaveBeenCalledWith("https://example.org/help");
    openURL.mockClear();
    expect(should({ url: "https://tracker.example.org/", isTopFrame: false, navigationType: "other" })).toBe(false);
    expect(should({ url: "javascript:alert(1)", isTopFrame: true, navigationType: "click" })).toBe(false);
    expect(openURL).not.toHaveBeenCalled();
  });

  it("reloads a page whose web process was killed three times, then shows the retry message", async () => {
    const onEvent = vi.fn();
    await mount({ onEvent });
    for (let i = 0; i < 3; i++) await act(async () => void current().props.onContentProcessDidTerminate());
    expect(onEvent).not.toHaveBeenCalled();
    expect(webViews.filter((w, i, all) => all.indexOf(w) === i).length).toBeGreaterThanOrEqual(4);
    await act(async () => void current().props.onContentProcessDidTerminate());
    expect(onEvent).toHaveBeenCalledWith({ type: "unavailable", code: "crash" });
  });

  it("stops reloading a page that gets ready and is killed again every time", async () => {
    const onEvent = vi.fn();
    await mount({ onEvent });
    for (let i = 0; i < 4; i++) {
      await receive({ type: "ready" });
      await act(async () => void current().props.onContentProcessDidTerminate());
    }
    expect(onEvent).toHaveBeenLastCalledWith({ type: "unavailable", code: "crash" });
  });
});
