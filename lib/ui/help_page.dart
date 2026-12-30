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
<li>Open an album and switch on "Keep on this phone".</li>
<li>The files arrive in Pictures/Stillferry, where every app can use them. On Android 10, videos arrive in Movies/Stillferry.</li>
<li>It looks for changes about every 15 minutes. Android can make it wait longer.</li>
</ol>
<h2>Without your server</h2>
<p>Kept albums still open here, with their photos and videos.</p>
<h2>Attach from another app</h2>
<p>Choose "Attach" or "Choose file" in the other app, open the file picker and pick Stillferry. Every album is there, kept or not. You can switch this off in Settings.</p>
<h2>Favourites, recent months and people</h2>
<p>Under Albums, the Rules tab keeps your favourites, the last few months or one person. People need the person.read permission on your key.</p>
<h2>Storage limit</h2>
<p>In Settings you can cap the space kept files take. The newest that fit are kept.</p>
<h2>What gets removed</h2>
<p id="removals">Items removed from an album leave this phone too, and so do items that stop matching a rule: no longer a favourite, or older than the months you chose. A large removal asks you first.</p>
<p>If your server does not answer, or refuses the key, nothing is removed.</p>
<h2>Beside the Immich app</h2>
<p>You can keep both. Before using its Free Up Space, add your kept folders under "Keep on device".</p>
<button id="more-button" aria-expanded="false" aria-controls="more" onclick="var closed = document.getElementById('more').classList.toggle('hidden'); this.textContent = closed ? 'Show details' : 'Hide details'; this.setAttribute('data-open', closed ? 'no' : 'yes'); this.setAttribute('aria-expanded', String(!closed));">Show details</button>
<div id="more" class="hidden">
<p>Only files Stillferry saved, and that you have not edited, are ever deleted.</p>
<p>A photo in two kept albums is saved once.</p>
<p>A file you delete from this phone is not downloaded again until you ask.</p>
<p>Back up this phone is in Settings and starts off. It does not upload the copies Stillferry keeps. A file you chose to keep after it left an album, or one you edited, counts as yours and is backed up.</p>
<p>A server on plain http gets your key only on networks you have called yours, or through a VPN. Elsewhere Stillferry waits and offers "This is my home network".</p>
</div>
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
