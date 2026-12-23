import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// The page behind the help button: a small HTML document shown in a WebView, so the app is a hybrid
/// of Flutter screens and one web page. It is bundled as a string, so it needs no network and can be
/// read back from a test through the page's own JavaScript.
const String helpHtml = '''
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>How Stillferry works</title>
<style>
  :root { color-scheme: light dark; }
  body { font-family: sans-serif; font-size: 18px; margin: 20px; line-height: 1.5; }
  h1 { font-size: 24px; }
  h2 { font-size: 20px; margin-top: 24px; }
  .hidden { display: none; }
  button { font-size: 18px; padding: 12px 16px; }
  @media (prefers-color-scheme: dark) { body { background: #111418; color: #e1e2e8; } }
</style>
</head>
<body>
<h1 id="heading">How Stillferry works</h1>
<ol id="intro">
<li>Connect your Immich server with its address and a key.</li>
<li>The first backup starts at once and keeps going with the app closed.</li>
<li>To skip old files, choose "Only from a date" in Settings. The card then says how many older files are left out.</li>
<li>It looks for new photos and videos about every 15 minutes. Android can make it wait longer to save battery.</li>
</ol>
<h2>Is everything safe?</h2>
<p id="uploads">The card at the top says so only after your server confirms every file. "See which" lists what is missing and why.</p>
<h2>Beside the Immich app</h2>
<p>You can keep both. A file your server already has is never sent twice.</p>
<button id="more-button" aria-expanded="false" aria-controls="more" onclick="document.getElementById('more').classList.remove('hidden'); this.textContent = 'Hide details'; this.setAttribute('data-open', 'yes'); this.setAttribute('aria-expanded', 'true');">Show details</button>
<p id="more" class="hidden">Each file is matched by its checksum. Stillferry never deletes or changes anything on this phone. A file you delete on the server is not sent again unless you sign out, or connect with another address or key.</p>
</body>
</html>
''';

class HelpPage extends StatefulWidget {
  const HelpPage({super.key, this.onController});

  /// Hands the controller to a test once it exists, so a test can read the page back.
  final void Function(WebViewController controller)? onController;

  @override
  State<HelpPage> createState() => _HelpPageState();
}

class _HelpPageState extends State<HelpPage> {
  late final WebViewController _controller;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            if (mounted) setState(() => _loaded = true);
          },
        ),
      )
      ..loadHtmlString(helpHtml);
    widget.onController?.call(_controller);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Help')),
      body: Stack(
        children: <Widget>[
          WebViewWidget(
            key: const ValueKey<String>('help-webview'),
            controller: _controller,
          ),
          if (!_loaded) const Center(child: CircularProgressIndicator()),
        ],
      ),
    );
  }
}
