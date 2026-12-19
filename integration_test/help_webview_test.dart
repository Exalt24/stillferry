import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stillferry/ui/help_page.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// The help screen is a real Android WebView inside a Flutter route. These tests run on the emulator
/// and read the page back through its own JavaScript, because Flutter's finders cannot see into a
/// platform view.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<String> js(WebViewController c, String code) async {
    final raw = await c.runJavaScriptReturningResult(code);
    // Android returns a JSON encoded value, so a string comes back wrapped in quotes.
    return raw.toString().replaceAll('"', '');
  }

  Future<void> loaded(WidgetTester tester, WebViewController c) async {
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      try {
        if (await js(c, 'document.readyState') == 'complete') return;
      } catch (_) {
        // The platform view is not attached yet.
      }
    }
    fail('the help page did not finish loading in ten seconds');
  }

  testWidgets('the help page loads in the WebView with its title and heading', (
    tester,
  ) async {
    late WebViewController web;
    await tester.pumpWidget(
      MaterialApp(home: HelpPage(onController: (c) => web = c)),
    );
    await loaded(tester, web);

    expect(await js(web, 'document.title'), 'How Stillferry works');
    expect(
      await js(web, "document.getElementById('heading').textContent"),
      'How Stillferry works',
    );
    expect(find.byKey(const ValueKey<String>('help-webview')), findsOneWidget);
  });

  testWidgets('a tap inside the page reveals the hidden details', (
    tester,
  ) async {
    late WebViewController web;
    await tester.pumpWidget(
      MaterialApp(home: HelpPage(onController: (c) => web = c)),
    );
    await loaded(tester, web);

    expect(
      await js(
        web,
        "document.getElementById('more').classList.contains('hidden')",
      ),
      'true',
    );
    await web.runJavaScript("document.getElementById('more-button').click()");
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      await js(
        web,
        "document.getElementById('more').classList.contains('hidden')",
      ),
      'false',
    );
    expect(
      await js(web, "document.getElementById('more-button').textContent"),
      'Hide details',
    );
  });
}
