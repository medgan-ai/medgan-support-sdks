// The rules of the chat page contract (docs/install/mobile-bridge.md in mg-support-backend),
// the same as the iOS, Android and React Native SDKs: what the configuration may be, what the
// app says to the page, what the page says back, and where the WebView may go. No Flutter
// imports, so it is unit tested in plain Dart.

import 'dart:convert';
import 'dart:math';

/// Sent by the page as `X-Client: <platform>/<version>`; the backend accepts x.y.z only.
const String sdkVersion = '1.0.0';

enum SupportLanguage { en, ar }

enum SupportPlatform { ios, android }

enum SupportEventType { ready, unavailable, close, message, escalated, identified }

/// What the chat page tells the app.
class SupportEvent {
  const SupportEvent(this.type, {this.code = ''});

  final SupportEventType type;

  /// Why the chat is unavailable (only for [SupportEventType.unavailable]).
  final String code;

  @override
  bool operator ==(Object other) => other is SupportEvent && other.type == type && other.code == code;

  @override
  int get hashCode => Object.hash(type, code);

  @override
  String toString() => code.isEmpty ? 'SupportEvent($type)' : 'SupportEvent($type, $code)';
}

enum SupportConfigurationProblem { invalidWidgetBase, invalidAppKey }

class SupportConfigurationError implements Exception {
  const SupportConfigurationError(this.problem);

  final SupportConfigurationProblem problem;

  String get message => problem == SupportConfigurationProblem.invalidWidgetBase
      ? 'widgetBase must be an https URL, for example https://widget.example.com'
      : 'appKey must be an app key that starts with mk_';

  @override
  String toString() => 'SupportConfigurationError: $message';
}

class SupportConfiguration {
  const SupportConfiguration({
    required this.widgetBase,
    required this.appKey,
    required this.host,
    required this.port,
    required this.pageUrl,
    required this.slot,
  });

  /// The widget base without a trailing slash.
  final String widgetBase;
  final String appKey;

  /// The only host the chat's WebView may load, lowercased.
  final String host;

  /// The explicit port, or null for the https default (443 is the same as none).
  final int? port;

  /// The chat page.
  final String pageUrl;

  /// Keeps two workspaces in one app apart in storage. The key itself is public.
  final String slot;
}

// https://host[:port][/path]: no user info, query or fragment.
final RegExp _httpsUrl = RegExp(r'^https://([a-z0-9]([a-z0-9.-]*[a-z0-9])?)(?::(\d{1,5}))?(/[^\s?#@]*)?$', caseSensitive: false);
// The page's own rule: mk_ and 8 to 61 more characters.
final RegExp _appKey = RegExp(r'^mk_[A-Za-z0-9_-]{8,61}$');

int? _normalizedPort(String? port) {
  final value = port == null ? null : int.tryParse(port);
  return value != null && value > 0 && value <= 65535 && value != 443 ? value : null;
}

SupportConfiguration validateConfiguration(String widgetBase, String appKey) {
  final base = widgetBase.trim().replaceAll(RegExp(r'/+$'), '');
  final match = _httpsUrl.firstMatch(base);
  if (match == null) throw const SupportConfigurationError(SupportConfigurationProblem.invalidWidgetBase);
  final key = appKey.trim();
  if (!_appKey.hasMatch(key)) throw const SupportConfigurationError(SupportConfigurationProblem.invalidAppKey);
  return SupportConfiguration(
    widgetBase: base,
    appKey: key,
    host: match.group(1)!.toLowerCase(),
    port: _normalizedPort(match.group(3)),
    pageUrl: '$base/v1/app.html',
    slot: key.substring(3, 15),
  );
}

/// Arabic when the device's first preferred language is Arabic, otherwise English.
SupportLanguage detectLanguage(String? languageCode) =>
    (languageCode ?? '').toLowerCase().startsWith('ar') ? SupportLanguage.ar : SupportLanguage.en;

// ── App to page ───────────────────────────────────────────────────────────────

/// The JavaScript that hands a message to the page. The payload is JSON, never pasted in as
/// text, so quotes, newlines and `</script>` stay data.
String hostScript(Map<String, Object?> message) {
  final json = jsonEncode({'v': 1, ...message})
      // Line and paragraph separators are valid in JSON but end a line in older JavaScript.
      .replaceAll('\u2028', r'\u2028')
      .replaceAll('\u2029', r'\u2029');
  return 'window.MedGANApp&&window.MedGANApp.receive($json);true;';
}

Map<String, Object?> initMessage({
  required String key,
  required SupportPlatform platform,
  required SupportLanguage language,
  String? anonymousId,
  String? token,
}) =>
    {
      'type': 'init',
      'key': key,
      'platform': platform.name,
      'version': sdkVersion,
      'lang': language.name,
      if (anonymousId != null) 'anonymousId': anonymousId,
      if (token != null && token.isNotEmpty) 'token': token,
    };

Map<String, Object?> identifyMessage(String token) => {'type': 'identify', 'token': token};
Map<String, Object?> logoutMessage() => {'type': 'logout'};
Map<String, Object?> languageMessage(SupportLanguage language) => {'type': 'language', 'lang': language.name};
Map<String, Object?> sendMessage(String text) => {'type': 'send', 'text': text};

/// Whether a change of customer token signs the customer out.
bool isSignOut(String? before, String? after) => (before ?? '').isNotEmpty && (after ?? '').isEmpty;

/// 32 random hex characters, kept by the app so the conversation survives the WebView's storage
/// being cleared. Null when the device has no secure random source: the id is optional, and a
/// guessable one would be worse than none.
String? newAnonymousId([Random? random]) {
  try {
    final source = random ?? Random.secure();
    return List.generate(16, (_) => source.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  } catch (_) {
    return null;
  }
}

bool isAnonymousId(Object? value) => value is String && RegExp(r'^[0-9a-f]{32}$').hasMatch(value);

// ── Page to app ───────────────────────────────────────────────────────────────

/// Longest JSON text accepted from the page, in UTF-16 units (as on iOS and Android).
const int maxBodyLength = 65536;

enum PageMessageKind { loaded, ready, unavailable, close, event }

class PageMessage {
  const PageMessage(this.kind, {this.code = '', this.event});

  final PageMessageKind kind;
  final String code;
  final SupportEvent? event;
}

PageMessage? parsePageMessage(Object? body) {
  if (body is! String || body.length > maxBodyLength) return null;
  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } catch (_) {
    return null;
  }
  if (decoded is! Map<String, Object?> || decoded['v'] != 1) return null;
  switch (decoded['type']) {
    case 'loaded':
      return const PageMessage(PageMessageKind.loaded);
    case 'ready':
      return const PageMessage(PageMessageKind.ready);
    case 'close':
      return const PageMessage(PageMessageKind.close);
    case 'unavailable':
      final code = decoded['code'];
      final text = code is String ? code : '';
      return PageMessage(PageMessageKind.unavailable, code: text.length > 40 ? text.substring(0, 40) : text);
    case 'event':
      switch (decoded['name']) {
        case 'message':
          return const PageMessage(PageMessageKind.event, event: SupportEvent(SupportEventType.message));
        case 'escalated':
          return const PageMessage(PageMessageKind.event, event: SupportEvent(SupportEventType.escalated));
        case 'identified':
          return const PageMessage(PageMessageKind.event, event: SupportEvent(SupportEventType.identified));
      }
      return null;
  }
  return null;
}

// ── Where the WebView may go ──────────────────────────────────────────────────

({String scheme, String host, int? port})? _origin(String url) {
  final match = RegExp(r'^(https?)://([^/:?#@\s]+)(?::(\d{1,5}))?(?:[/?#]|$)', caseSensitive: false).firstMatch(url);
  if (match == null) return null;
  return (scheme: match.group(1)!.toLowerCase(), host: match.group(2)!.toLowerCase(), port: _normalizedPort(match.group(3)));
}

/// Whether [url] is on the widget's own origin: https, the same host and the same port.
bool isWidgetOrigin(String url, SupportConfiguration configuration) {
  final origin = _origin(url);
  return origin != null && origin.scheme == 'https' && origin.host == configuration.host && origin.port == configuration.port;
}

enum NavigationChoice { allow, openExternally, cancel }

NavigationChoice decideNavigation(String url, SupportConfiguration configuration, {required bool mainFrame}) {
  if (_origin(url) == null) return NavigationChoice.cancel;
  if (mainFrame && isWidgetOrigin(url, configuration)) return NavigationChoice.allow;
  // Another http(s) page in the main frame can only be a tapped link (the widget's page is the
  // only page that runs); it opens in the system browser. Anything else is dropped.
  return mainFrame ? NavigationChoice.openExternally : NavigationChoice.cancel;
}

// ── Limits for one chat screen ────────────────────────────────────────────────

/// Seconds the page may take to become ready before the screen shows its retry message.
const int loadTimeoutSeconds = 20;

/// At most this many texts wait for a page that is not ready.
const int maxQueuedTexts = 5;
