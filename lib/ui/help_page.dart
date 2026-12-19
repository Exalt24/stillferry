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
  body { font-family: sans-serif; margin: 20px; line-height: 1.45; }
  h1 { font-size: 22px; }
  h2 { font-size: 17px; margin-top: 24px; }
  .hidden { display: none; }
  button { font-size: 16px; padding: 10px 16px; }
</style>
</head>
<body>
<h1 id="heading">How Stillferry works</h1>
<p id="intro">Photos on this phone are listed by day. A photo that is also on your server shows a second badge.</p>
<h2>Uploads</h2>
<p id="uploads">Uploads run in the background, one photo at a time, and a killed upload starts again from the queue.</p>
<button id="more-button" onclick="document.getElementById('more').classList.remove('hidden'); this.textContent = 'Hide details'; this.setAttribute('data-open', 'yes');">Show details</button>
<p id="more" class="hidden">A photo is identified by its checksum, so the same file is never stored twice on the server.</p>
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
