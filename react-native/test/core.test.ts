import { describe, expect, it } from "vitest";
import {
  BRIDGE_SHIM,
  MAX_BODY_LENGTH,
  ReloadBudget,
  SupportConfigurationError,
  decideNavigation,
  detectLanguage,
  hostScript,
  isWidgetOrigin,
  newAnonymousId,
  parsePageMessage,
  validateConfiguration,
} from "../src/core";

const KEY = "mk_abcdefghijkl";
const config = () => validateConfiguration("https://widget.example.com", KEY);

describe("validateConfiguration", () => {
  it("builds the chat page from the widget base", () => {
    const c = validateConfiguration("  https://Widget.Example.com/// ", ` ${KEY} `);
    expect(c.pageUrl).toBe("https://Widget.Example.com/v1/app.html");
    expect(c.host).toBe("widget.example.com");
    expect(c.port).toBeNull();
    expect(c.slot).toBe("abcdefghijkl");
  });

  it("treats an explicit :443 as no port and keeps another port", () => {
    expect(validateConfiguration("https://w.example.com:443", KEY).port).toBeNull();
    expect(validateConfiguration("https://w.example.com:8443", KEY).port).toBe(8443);
  });

  it.each(["http://widget.example.com", "widget.example.com", "https://", "https://user@widget.example.com", "https://w.example.com?x=1", "https://w.example.com#a", "ftp://w.example.com", "https://w .example.com", ""])(
    "refuses the widget base %j",
    (base) => {
      expect(() => validateConfiguration(base, KEY)).toThrow(SupportConfigurationError);
      try {
        validateConfiguration(base, KEY);
      } catch (error) {
        expect((error as SupportConfigurationError).problem).toBe("invalid_widget_base");
      }
    },
  );

  it.each(["wk_abcdefghijkl", "mk_short", "mk_" + "a".repeat(62), "mk_bad key!!!", ""])("refuses the key %j", (key) => {
    try {
      validateConfiguration("https://widget.example.com", key);
      throw new Error("accepted");
    } catch (error) {
      expect((error as SupportConfigurationError).problem).toBe("invalid_app_key");
    }
  });
});

describe("messages to the page", () => {
  it("hands the page JSON, never text pasted into the script", () => {
    const script = hostScript({ type: "send", text: `"); alert(1); // </script> \n` });
    expect(script.startsWith("window.MedGANApp&&window.MedGANApp.receive(")).toBe(true);
    expect(script).not.toContain(" ");
    const json = script.slice("window.MedGANApp&&window.MedGANApp.receive(".length, script.lastIndexOf(");"));
    expect(JSON.parse(json)).toEqual({ v: 1, type: "send", text: `"); alert(1); // </script> \n` });
  });

  it("carries the version 1 envelope on every message", () => {
    const init = hostScript({ type: "init", key: KEY, platform: "android", version: "1.0.0", lang: "ar", anonymousId: "a".repeat(32) });
    expect(init).toContain('"v":1');
    expect(init).toContain('"platform":"android"');
    expect(init).toContain('"lang":"ar"');
  });

  it("posts to React Native's channel from the name the page looks for", () => {
    expect(BRIDGE_SHIM).toContain("window.MedGANAndroid");
    expect(BRIDGE_SHIM).toContain("window.ReactNativeWebView.postMessage");
  });
});

describe("anonymous id", () => {
  it("is 32 hex characters", () => {
    expect(newAnonymousId((b) => b.fill(171))).toBe("ab".repeat(16));
    expect(newAnonymousId()).toMatch(/^[0-9a-f]{32}$/);
  });

  it("is none, not a guessable one, when the device has no secure random source", () => {
    expect(
      newAnonymousId(() => {
        throw new Error("none");
      }),
    ).toBeNull();
  });
});

describe("parsePageMessage", () => {
  const msg = (o: object) => JSON.stringify({ v: 1, ...o });

  it("understands the page's messages", () => {
    expect(parsePageMessage(msg({ type: "loaded" }))).toEqual({ type: "loaded" });
    expect(parsePageMessage(msg({ type: "ready", launcher: { a: 1 } }))).toEqual({ type: "ready" });
    expect(parsePageMessage(msg({ type: "close" }))).toEqual({ type: "close" });
    expect(parsePageMessage(msg({ type: "unavailable", code: "x".repeat(80) }))).toEqual({ type: "unavailable", code: "x".repeat(40) });
    expect(parsePageMessage(msg({ type: "event", name: "escalated" }))).toEqual({ type: "event", event: { type: "escalated" } });
  });

  it.each([
    ["not json", "{"],
    ["not a string", { v: 1, type: "ready" }],
    ["another version", JSON.stringify({ v: 2, type: "ready" })],
    ["an unknown type", JSON.stringify({ v: 1, type: "boom" })],
    ["an unknown event", JSON.stringify({ v: 1, type: "event", name: "boom" })],
    ["an array", "[]"],
    ["too long", JSON.stringify({ v: 1, type: "ready", pad: "x".repeat(MAX_BODY_LENGTH) })],
  ])("ignores %s", (_, body) => {
    expect(parsePageMessage(body)).toBeNull();
  });
});

describe("where the WebView may go", () => {
  it("knows the widget's own origin: https, same host, same port", () => {
    const c = config();
    expect(isWidgetOrigin("https://widget.example.com/v1/app.html", c)).toBe(true);
    expect(isWidgetOrigin("https://WIDGET.example.com:443/x", c)).toBe(true);
    expect(isWidgetOrigin("http://widget.example.com/", c)).toBe(false);
    expect(isWidgetOrigin("https://widget.example.com:8443/", c)).toBe(false);
    expect(isWidgetOrigin("https://widget.example.com.evil.test/", c)).toBe(false);
    expect(isWidgetOrigin("https://evil.test/https://widget.example.com/", c)).toBe(false);
  });

  it("allows the page, opens tapped links in the browser, and cancels the rest", () => {
    const c = config();
    const tapped = { userInitiated: true, mainFrame: true };
    const auto = { userInitiated: false, mainFrame: true };
    expect(decideNavigation("https://widget.example.com/v1/app.html", c, auto)).toBe("allow");
    expect(decideNavigation("https://widget.example.com/v1/app.html", c, { userInitiated: false, mainFrame: false })).toBe("cancel");
    expect(decideNavigation("https://example.org/help", c, tapped)).toBe("openExternally");
    expect(decideNavigation("http://example.org/help", c, tapped)).toBe("openExternally");
    expect(decideNavigation("https://example.org/help", c, auto)).toBe("cancel");
    expect(decideNavigation("javascript:alert(1)", c, tapped)).toBe("cancel");
    expect(decideNavigation("file:///etc/passwd", c, tapped)).toBe("cancel");
    expect(decideNavigation("intent://x#Intent;end", c, tapped)).toBe("cancel");
  });
});

describe("limits", () => {
  it("reloads a crashed page three times, then stops until the user asks", () => {
    const budget = new ReloadBudget();
    expect([budget.consume(), budget.consume(), budget.consume(), budget.consume()]).toEqual([true, true, true, false]);
    budget.reset();
    expect(budget.consume()).toBe(true);
  });

  it("follows an Arabic device", () => {
    expect(detectLanguage("ar-SA")).toBe("ar");
    expect(detectLanguage("en-US")).toBe("en");
    expect(detectLanguage(undefined)).toBe("en");
  });
});
