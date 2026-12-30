import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../data/server_url.dart';
import 'help_page.dart';
import 'settings_page.dart' show openPrivacyPolicy;

/// Server address and key. The first screen on a new install, and "Server and key" in Settings.
class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key, required this.controller, this.first = false});

  final AppController controller;

  /// Shown as the app's first screen: nothing to go back to, so it says what the app is for.
  final bool first;

  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  late final TextEditingController _url = TextEditingController(
    text: widget.controller.server?.url ?? widget.controller.savedUrl ?? '',
  );
  late final TextEditingController _key = TextEditingController();
  bool _busy = false;
  bool _showKey = false;
  // Already given only when the saved server itself is on http: an https server's consent says nothing
  // about an http address typed now.
  late bool _allowUnencrypted = ServerUrl.parse(
    widget.controller.server?.url ?? '',
  ).unencrypted;
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _connect([String? certificate, bool startOver = false]) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final outcome = await widget.controller.connect(
      _url.text,
      _key.text,
      allowUnencrypted: _allowUnencrypted,
      certificate: certificate,
      startOver: startOver,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = outcome.error;
    });
    if (outcome.ok) {
      if (outcome.backupTurnedOff) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Back up this phone is now off, since this may be a different account. Turn it on to send photos here.',
            ),
          ),
        );
      }
      if (!widget.first) Navigator.of(context).pop();
      return;
    }
    final print = outcome.certificate;
    if (print != null) {
      final trust = await showDialog<bool>(
        context: context,
        builder: (context) => CertificateDialog(fingerprint: print),
      );
      if (trust == true && mounted) await _connect(print, startOver);
    }
    if (outcome.otherLibrary && mounted) {
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => const OtherLibraryDialog(),
      );
      if (go == true && mounted) await _connect(certificate, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final unencrypted = ServerUrl.parse(_url.text).unencrypted;
    // COPY-OK: "API key" is Immich's own name for what goes here
    const firstKey = 'API key';
    // COPY-OK: "API key" is Immich's own name for what goes here
    const nextKey = 'New API key';
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.first ? 'Stillferry' : 'Server and key'),
        actions: <Widget>[
          if (widget.first)
            IconButton(
              key: const ValueKey<String>('help-button'),
              tooltip: 'Help',
              icon: const Icon(Icons.help_outline),
              onPressed: () => Navigator.of(
                context,
              ).push(MaterialPageRoute<void>(builder: (_) => const HelpPage())),
            ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: <Widget>[
            if (widget.first) ...<Widget>[
              Text(
                'Keep your Immich albums on this phone.',
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              const Text(
                'Every app can use them, with or without your server.',
              ),
              const SizedBox(height: 24),
            ],
            TextField(
              key: const ValueKey<String>('server-url'),
              controller: _url,
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.next,
              // What was wrong with the last address says nothing about the one being typed.
              onChanged: (_) => setState(() => _error = null),
              decoration: const InputDecoration(
                labelText: 'Server address',
                hintText: 'https://photos.example.com',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey<String>('server-key'),
              controller: _key,
              obscureText: !_showKey,
              autocorrect: false,
              enableSuggestions: false,
              onSubmitted: (_) => _busy ? null : _connect(),
              decoration: InputDecoration(
                labelText: widget.controller.server == null
                    ? firstKey
                    : nextKey,
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: _showKey ? 'Hide key' : 'Show key',
                  icon: Icon(
                    _showKey ? Icons.visibility_off : Icons.visibility,
                  ),
                  onPressed: () => setState(() => _showKey = !_showKey),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              // COPY-OK: the menu and permission names are Immich's, to be matched letter for letter
              'Make one in Immich under Account Settings, API Keys, with: album.read, asset.read, asset.view, asset.download, server.about. Add person.read to keep a person, and user.read so a changed address keeps your kept list.',
              style: small,
            ),
            const SizedBox(height: 8),
            if (unencrypted)
              CheckboxListTile(
                key: const ValueKey<String>('http-consent'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Allow http on my home network'),
                subtitle: const Text(
                  'Others on this network could read the key and photos.',
                ),
                value: _allowUnencrypted,
                onChanged: (v) => setState(() {
                  _allowUnencrypted = v ?? false;
                  _error = null;
                }),
              ),
            const SizedBox(height: 16),
            // Beside the button, since it can be about the address, the key or the box above.
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    key: const ValueKey<String>('connect-error'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              ),
            FilledButton(
              key: const ValueKey<String>('connect-button'),
              onPressed: _busy ? null : _connect,
              child: Text(_busy ? 'Connecting' : 'Connect'),
            ),
            // Readable before anything is typed; after connecting it is in Settings.
            if (widget.first)
              TextButton(
                key: const ValueKey<String>('privacy-link'),
                onPressed: () =>
                    openPrivacyPolicy(context, widget.controller.media),
                child: const Text('Privacy policy'),
              ),
          ],
        ),
      ),
    );
  }
}

/// Asked before the list of kept albums is dropped for a different server or account.
class OtherLibraryDialog extends StatelessWidget {
  const OtherLibraryDialog({super.key});

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Forget the kept list?'),
    scrollable: true,
    content: const Text(
      'This looks like a different server or account. Stillferry will forget which albums are kept '
      'and stop updating them. The files stay on this phone.',
    ),
    actions: <Widget>[
      TextButton(
        onPressed: () => Navigator.of(context).pop(false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey<String>('forget-kept'),
        onPressed: () => Navigator.of(context).pop(true),
        child: const Text('Connect and forget'),
      ),
    ],
  );
}

/// A self signed certificate is accepted only after the person has seen its fingerprint.
class CertificateDialog extends StatelessWidget {
  const CertificateDialog({super.key, required this.fingerprint});

  final String fingerprint;

  /// Pairs of capitals joined by colons, the way browsers and openssl print it.
  static String grouped(String hex) => <String>[
    for (var i = 0; i + 1 < hex.length; i += 2)
      hex.substring(i, i + 2).toUpperCase(),
  ].join(':');

  /// Eight pairs to a line, so the screen never breaks a pair in half while it is being compared.
  static String inLines(String hex) {
    final pairs = grouped(hex).split(':');
    return <String>[
      for (var i = 0; i < pairs.length; i += 8)
        pairs.sublist(i, i + 8 > pairs.length ? pairs.length : i + 8).join(':'),
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Unknown certificate'),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // COPY-OK: SHA-256 is what the person compares against the server
          const Text('Trust it only if this SHA-256 matches your server.'),
          const SizedBox(height: 12),
          SelectableText(
            inLines(fingerprint),
            style: const TextStyle(fontFamily: 'monospace'),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey<String>('trust-certificate'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Trust it'),
        ),
      ],
    );
  }
}
