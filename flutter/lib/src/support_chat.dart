import 'dart:async';

import 'package:flutter/foundation.dart';
// Material is deprecated on the newest Flutter in favour of material_ui, which older Flutter
// versions do not have; keep the import that works on every version the package supports.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'core.dart';

/// Where the app keeps the anonymous id. Use secure storage (the Keychain or Keystore, for
/// example flutter_secure_storage): with it, the conversation survives the WebView's storage
/// being cleared. Without one the id lasts until the app closes, and the WebView's own storage
/// keeps the conversation across launches. [slot] separates workspaces.
abstract class AnonymousIdStore {
  Future<String?> read(String slot);
  Future<void> write(String slot, String id);
}

/// Lets the app ask on the user's behalf and reload the chat.
class SupportChatController {
  final List<String> _queue = <String>[];
  _SupportChatState? _state;

  /// Asks on the user's behalf. Waits (at most 5 texts) until the chat is ready.
  void send(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final state = _state;
    if (state != null && state._initialized) {
      state._run(sendMessage(trimmed));
    } else {
      _queue.add(trimmed);
      if (_queue.length > maxQueuedTexts) _queue.removeAt(0);
    }
  }

  /// Loads the chat page again.
  void reload() => _state?._reload();
}

enum _Status { loading, ready, unavailable }

/// The MedGAN Support chat: the same page as the website widget, in a locked-down WebView.
/// It fills its parent: put it in a screen or a modal route.
class SupportChat extends StatefulWidget {
  const SupportChat({
    super.key,
    required this.widgetBase,
    required this.appKey,
    this.language,
    this.customerToken,
    this.anonymousIdStore,
    this.controller,
    this.onEvent,
    this.onClose,
  });

  /// The widget domain from the Install page, for example https://widget.support.medgan.ai.
  final String widgetBase;

  /// The app key (mk_...) from the Install page.
  final String appKey;

  /// Force a language; omit to follow the device.
  final SupportLanguage? language;

  /// A short-lived customer token from your backend for a signed-in customer; null for an
  /// anonymous visitor. Changing it signs in or out.
  final String? customerToken;

  final AnonymousIdStore? anonymousIdStore;
  final SupportChatController? controller;
  final void Function(SupportEvent event)? onEvent;

  /// The user pressed the chat's close button: dismiss the screen.
  final VoidCallback? onClose;

  @override
  State<SupportChat> createState() => _SupportChatState();
}

class _SupportChatState extends State<SupportChat> {
  SupportConfiguration? _config;
  WebViewController? _web;
  _Status _status = _Status.loading;
  bool _initialized = false;
  String? _carriedToken;
  SupportLanguage? _carriedLanguage;
  String? _anonymousId;
  Future<void> _idReady = Future<void>.value();
  Timer? _timer;

  SupportLanguage get _language => widget.language ?? detectLanguage(PlatformDispatcher.instance.locale.languageCode);

  @override
  void initState() {
    super.initState();
    widget.controller?._state = this;
    _configure();
  }

  @override
  void didUpdateWidget(SupportChat old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller?._state = null;
      widget.controller?._state = this;
    }
    // Texts waiting for a page were written for the customer who signed out: they never reach the next.
    if (isSignOut(old.customerToken, widget.customerToken)) widget.controller?._queue.clear();
    if (old.widgetBase != widget.widgetBase || old.appKey != widget.appKey) {
      _configure();
      return;
    }
    if (!_initialized) return;
    if (_carriedToken != widget.customerToken) {
      _carriedToken = widget.customerToken;
      final token = widget.customerToken;
      if (token != null && token.isNotEmpty) {
        _run(identifyMessage(token));
      } else {
        _run(logoutMessage());
      }
    }
    if (_carriedLanguage != _language) {
      _carriedLanguage = _language;
      _run(languageMessage(_language));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (widget.controller?._state == this) widget.controller?._state = null;
    super.dispose();
  }

  void _configure() {
    _timer?.cancel();
    _initialized = false;
    _web = null;
    try {
      _config = validateConfiguration(widget.widgetBase, widget.appKey);
    } on SupportConfigurationError {
      _config = null;
      _status = _Status.unavailable;
      return;
    }
    _status = _Status.loading;
    _loadAnonymousId(_config!.slot);
    _web = _buildController(_config!);
    _load();
  }

  // The anonymous id: read once per workspace, made and stored when there is none.
  void _loadAnonymousId(String slot) {
    _anonymousId = null;
    _idReady = () async {
      try {
        final stored = await widget.anonymousIdStore?.read(slot);
        if (isAnonymousId(stored)) {
          _anonymousId = stored;
          return;
        }
        final made = newAnonymousId();
        if (made != null) {
          _anonymousId = made;
          await widget.anonymousIdStore?.write(slot, made);
        }
      } catch (_) {
        // Without an id the page makes its own; the chat still works.
      }
    }();
  }

  WebViewController _buildController(SupportConfiguration config) {
    return WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      // The page posts to window.MedGANAndroid.postMessage(json) when there is no WebKit
      // handler named medgan; this channel is that object, on iOS and on Android.
      ..addJavaScriptChannel('MedGANAndroid', onMessageReceived: (message) => _onMessage(message.message))
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final choice = decideNavigation(request.url, config, mainFrame: request.isMainFrame);
            if (choice == NavigationChoice.openExternally) unawaited(_openExternally(request.url));
            return choice == NavigationChoice.allow ? NavigationDecision.navigate : NavigationDecision.prevent;
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame != false) _fail('network');
          },
          onHttpError: (error) {
            // Only the chat page itself: a failing picture or script inside it is the page's concern.
            if (error.request?.uri.toString() == config.pageUrl) _fail('network');
          },
        ),
      );
  }

  Future<void> _openExternally(String url) async {
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {
      // Nothing can open it; the tap does nothing.
    }
  }

  void _load() {
    final config = _config;
    if (config == null) return;
    _timer?.cancel();
    // A page that never says ready ends in the retry message instead of a spinner forever.
    _timer = Timer(const Duration(seconds: loadTimeoutSeconds), () => _fail('timeout'));
    unawaited(_web?.loadRequest(Uri.parse(config.pageUrl)));
  }

  void _reload() {
    if (_config == null) return;
    setState(() {
      _initialized = false;
      _status = _Status.loading;
    });
    _load();
  }

  void _fail(String code) {
    if (!mounted || _status == _Status.unavailable) return;
    _timer?.cancel();
    setState(() => _status = _Status.unavailable);
    widget.onEvent?.call(SupportEvent(SupportEventType.unavailable, code: code));
  }

  void _run(Map<String, Object?> message) {
    unawaited(_web?.runJavaScript(hostScript(message)).catchError((Object _) {}));
  }

  Future<void> _onMessage(String body) async {
    final config = _config;
    final web = _web;
    if (config == null || web == null) return;
    // Only the widget's own page may talk to the app.
    final current = await web.currentUrl();
    if (!mounted || current == null || !isWidgetOrigin(current, config)) return;
    final message = parsePageMessage(body);
    if (message == null) return;
    switch (message.kind) {
      case PageMessageKind.loaded:
        await _initialize(config);
      case PageMessageKind.ready:
        _timer?.cancel();
        setState(() => _status = _Status.ready);
        widget.onEvent?.call(const SupportEvent(SupportEventType.ready));
      case PageMessageKind.unavailable:
        _fail(message.code);
      case PageMessageKind.close:
        widget.onEvent?.call(const SupportEvent(SupportEventType.close));
        widget.onClose?.call();
      case PageMessageKind.event:
        widget.onEvent?.call(message.event!);
    }
  }

  Future<void> _initialize(SupportConfiguration config) async {
    await _idReady;
    if (!mounted) return;
    _carriedToken = widget.customerToken;
    _carriedLanguage = _language;
    _run(initMessage(
      key: config.appKey,
      platform: defaultTargetPlatform == TargetPlatform.iOS ? SupportPlatform.ios : SupportPlatform.android,
      language: _language,
      anonymousId: _anonymousId,
      token: widget.customerToken,
    ));
    _initialized = true;
    final waiting = List<String>.of(widget.controller?._queue ?? const <String>[]);
    widget.controller?._queue.clear();
    for (final text in waiting) {
      _run(sendMessage(text));
    }
  }

  @override
  Widget build(BuildContext context) {
    final web = _web;
    if (_config == null || web == null || _status == _Status.unavailable) {
      final arabic = _language == SupportLanguage.ar;
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                arabic ? 'المحادثة غير متاحة حالياً.' : 'The chat is not available right now.',
                textAlign: TextAlign.center,
                textDirection: arabic ? TextDirection.rtl : TextDirection.ltr,
              ),
              if (_config != null)
                TextButton(
                  onPressed: _reload,
                  child: Text(arabic ? 'إعادة المحاولة' : 'Try again'),
                ),
            ],
          ),
        ),
      );
    }
    return Stack(
      children: [
        WebViewWidget(controller: web),
        if (_status == _Status.loading) const Center(child: CircularProgressIndicator()),
      ],
    );
  }
}
