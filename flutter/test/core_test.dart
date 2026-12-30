import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:medgan_support/src/core.dart';

const key = 'mk_abcdefghijkl';
SupportConfiguration config() => validateConfiguration('https://widget.example.com', key);
String page(Map<String, Object?> body) => jsonEncode({'v': 1, ...body});

class _Fixed implements Random {
  @override
  bool nextBool() => true;
  @override
  double nextDouble() => 0.5;
  @override
  int nextInt(int max) => 171;
}

void main() {
  group('validateConfiguration', () {
    test('builds the chat page from the widget base', () {
      final c = validateConfiguration('  https://Widget.Example.com/// ', ' $key ');
      expect(c.pageUrl, 'https://Widget.Example.com/v1/app.html');
      expect(c.host, 'widget.example.com');
      expect(c.port, isNull);
      expect(c.slot, 'abcdefghijkl');
    });

    test('treats an explicit :443 as no port and keeps another port', () {
      expect(validateConfiguration('https://w.example.com:443', key).port, isNull);
      expect(validateConfiguration('https://w.example.com:8443', key).port, 8443);
    });

    for (final base in [
      'http://widget.example.com',
      'widget.example.com',
      'https://',
      'https://user@widget.example.com',
      'https://w.example.com?x=1',
      'https://w.example.com#a',
      'ftp://w.example.com',
      'https://w .example.com',
      '',
    ]) {
      test('refuses the widget base "$base"', () {
        expect(
          () => validateConfiguration(base, key),
          throwsA(isA<SupportConfigurationError>().having((e) => e.problem, 'problem', SupportConfigurationProblem.invalidWidgetBase)),
        );
      });
    }

    for (final bad in ['wk_abcdefghijkl', 'mk_short', 'mk_${'a' * 62}', 'mk_bad key!!!', '']) {
      test('refuses the key "$bad"', () {
        expect(
          () => validateConfiguration('https://widget.example.com', bad),
          throwsA(isA<SupportConfigurationError>().having((e) => e.problem, 'problem', SupportConfigurationProblem.invalidAppKey)),
        );
      });
    }
  });

  group('messages to the page', () {
    test('hands the page JSON, never text pasted into the script', () {
      const text = '"); alert(1); // </script> \n';
      final script = hostScript(sendMessage(text));
      const prefix = 'window.MedGANApp&&window.MedGANApp.receive(';
      expect(script.startsWith(prefix), isTrue);
      expect(script.contains('\u2028'), isFalse);
      expect(script.contains('\u2029'), isFalse);
      final json = script.substring(prefix.length, script.lastIndexOf(');'));
      expect(jsonDecode(json), {'v': 1, 'type': 'send', 'text': text});
    });

    test('keeps line and paragraph separators out of the script', () {
      final script = hostScript(sendMessage('a\u2028b\u2029c'));
      expect(script.contains('\u2028'), isFalse);
      expect(script.contains('\u2029'), isFalse);
      expect(script, contains(r'a\u2028b\u2029c'));
    });

    test('init carries the version 1 envelope, the platform and the anonymous id', () {
      final script = hostScript(initMessage(
        key: key,
        platform: SupportPlatform.android,
        language: SupportLanguage.ar,
        anonymousId: 'a' * 32,
        token: 'tok',
      ));
      expect(script, contains('"v":1'));
      expect(script, contains('"platform":"android"'));
      expect(script, contains('"lang":"ar"'));
      expect(script, contains('"version":"$sdkVersion"'));
      expect(script, contains('"token":"tok"'));
    });

    test('init leaves out a missing id and an empty token', () {
      final m = initMessage(key: key, platform: SupportPlatform.ios, language: SupportLanguage.en, token: '');
      expect(m.containsKey('anonymousId'), isFalse);
      expect(m.containsKey('token'), isFalse);
    });
  });

  group('anonymous id', () {
    test('is 32 hex characters', () {
      expect(newAnonymousId(_Fixed()), 'ab' * 16);
      expect(newAnonymousId(), matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(isAnonymousId(newAnonymousId()), isTrue);
      expect(isAnonymousId('short'), isFalse);
      expect(isAnonymousId(null), isFalse);
    });
  });

  group('parsePageMessage', () {
    test("understands the page's messages", () {
      expect(parsePageMessage(page({'type': 'loaded'}))!.kind, PageMessageKind.loaded);
      expect(parsePageMessage(page({'type': 'ready', 'launcher': {'a': 1}}))!.kind, PageMessageKind.ready);
      expect(parsePageMessage(page({'type': 'close'}))!.kind, PageMessageKind.close);
      final unavailable = parsePageMessage(page({'type': 'unavailable', 'code': 'x' * 80}))!;
      expect(unavailable.kind, PageMessageKind.unavailable);
      expect(unavailable.code, 'x' * 40);
      expect(parsePageMessage(page({'type': 'event', 'name': 'escalated'}))!.event, const SupportEvent(SupportEventType.escalated));
    });

    final ignored = <String, Object?>{
      'not json': '{',
      'not a string': {'v': 1, 'type': 'ready'},
      'another version': jsonEncode({'v': 2, 'type': 'ready'}),
      'an unknown type': jsonEncode({'v': 1, 'type': 'boom'}),
      'an unknown event': jsonEncode({'v': 1, 'type': 'event', 'name': 'boom'}),
      'an array': '[]',
      'too long': jsonEncode({'v': 1, 'type': 'ready', 'pad': 'x' * maxBodyLength}),
    };
    ignored.forEach((name, body) {
      test('ignores $name', () => expect(parsePageMessage(body), isNull));
    });
  });

  group('where the WebView may go', () {
    test("knows the widget's own origin: https, same host, same port", () {
      final c = config();
      expect(isWidgetOrigin('https://widget.example.com/v1/app.html', c), isTrue);
      expect(isWidgetOrigin('https://WIDGET.example.com:443/x', c), isTrue);
      expect(isWidgetOrigin('http://widget.example.com/', c), isFalse);
      expect(isWidgetOrigin('https://widget.example.com:8443/', c), isFalse);
      expect(isWidgetOrigin('https://widget.example.com.evil.test/', c), isFalse);
      expect(isWidgetOrigin('https://evil.test/https://widget.example.com/', c), isFalse);
    });

    test('allows the page, opens tapped links in the browser, and cancels the rest', () {
      final c = config();
      expect(decideNavigation('https://widget.example.com/v1/app.html', c, mainFrame: true), NavigationChoice.allow);
      expect(decideNavigation('https://widget.example.com/v1/app.html', c, mainFrame: false), NavigationChoice.cancel);
      expect(decideNavigation('https://example.org/help', c, mainFrame: true), NavigationChoice.openExternally);
      expect(decideNavigation('http://example.org/help', c, mainFrame: true), NavigationChoice.openExternally);
      expect(decideNavigation('https://example.org/help', c, mainFrame: false), NavigationChoice.cancel);
      expect(decideNavigation('javascript:alert(1)', c, mainFrame: true), NavigationChoice.cancel);
      expect(decideNavigation('file:///etc/passwd', c, mainFrame: true), NavigationChoice.cancel);
      expect(decideNavigation('intent://x#Intent;end', c, mainFrame: true), NavigationChoice.cancel);
    });
  });

  test('a sign-out is a customer token that goes away, not one that is refreshed or added', () {
    expect(isSignOut('abc', null), isTrue);
    expect(isSignOut('abc', ''), isTrue);
    expect(isSignOut('abc', 'def'), isFalse);
    expect(isSignOut(null, 'abc'), isFalse);
    expect(isSignOut(null, null), isFalse);
  });

  test('follows an Arabic device', () {
    expect(detectLanguage('ar'), SupportLanguage.ar);
    expect(detectLanguage('ar-SA'), SupportLanguage.ar);
    expect(detectLanguage('en'), SupportLanguage.en);
    expect(detectLanguage(null), SupportLanguage.en);
  });
}
