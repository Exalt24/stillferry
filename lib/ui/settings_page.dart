import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../config.dart';
import '../data/server_url.dart';
import 'help_page.dart';

const String privacyPolicyUrl =
    'https://exalt24.github.io/stillferry/privacy.html';

/// Server address, key, the two upload switches and the privacy policy.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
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

  Future<void> _connect([String? certificate]) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final outcome = await widget.controller.connect(
      _url.text,
      _key.text,
      allowUnencrypted: _allowUnencrypted,
      certificate: certificate,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = outcome.error;
    });
    if (outcome.ok) {
      Navigator.of(context).pop();
      return;
    }
    final print = outcome.certificate;
    if (print != null) {
      final trust = await showDialog<bool>(
        context: context,
        builder: (context) => CertificateDialog(fingerprint: print),
      );
      if (trust == true && mounted) await _connect(print);
    }
  }

  Future<void> _signOut() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign out?'),
        content: const Text(
          'Backups stop. Files already on your server stay there.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey<String>('sign-out-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (yes == true) {
      await widget.controller.signOut();
      if (mounted) setState(() => _key.clear());
    }
  }

  Future<void> _chooseRange() async {
    final c = widget.controller;
    final onlyFrom = await showDialog<bool>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('What to back up'),
        children: <Widget>[
          ListTile(
            key: const ValueKey<String>('range-all'),
            leading: Icon(
              c.since == null
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
            ),
            title: const Text('Everything'),
            selected: c.since == null,
            onTap: () => Navigator.of(context).pop(false),
          ),
          ListTile(
            key: const ValueKey<String>('range-since'),
            leading: Icon(
              c.since != null
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
            ),
            title: const Text('Only from a date'),
            selected: c.since != null,
            onTap: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
    if (onlyFrom == null || !mounted) return;
    if (!onlyFrom) {
      await c.setSince(null);
      return;
    }
    final today = DateTime.now();
    final day = await showDatePicker(
      context: context,
      helpText: 'Back up what was taken from',
      initialDate: c.since ?? DateTime(today.year, today.month, today.day),
      firstDate: DateTime(1970),
      lastDate: today,
    );
    if (day != null) await c.setSince(day);
  }

  Future<void> _openPrivacy() async {
    final opened = await widget.controller.media.openUrl(privacyPolicyUrl);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text(privacyPolicyUrl)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final small = Theme.of(context).textTheme.bodySmall;
    final unencrypted = ServerUrl.parse(_url.text).unencrypted;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: c,
          builder: (context, _) => ListView(
            padding: const EdgeInsets.all(20),
            children: <Widget>[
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
                  // COPY-OK: "API key" is Immich's own name for what goes here
                  labelText: c.server == null ? 'API key' : 'New API key',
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
                'Make one in Immich under Account Settings, API Keys, with: asset.read, asset.view, asset.upload, server.about.',
                style: small,
              ),
              const SizedBox(height: 8),
              // Above Connect, because connecting starts the first backup.
              ListTile(
                key: const ValueKey<String>('range-tile'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event_outlined),
                title: const Text('What to back up'),
                subtitle: Text(
                  c.sinceLabel == null
                      ? 'Everything'
                      : 'Taken on or after ${c.sinceLabel}. Older files are left out.',
                ),
                onTap: _chooseRange,
              ),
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
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                ),
              FilledButton(
                key: const ValueKey<String>('connect-button'),
                onPressed: _busy ? null : _connect,
                child: Text(_busy ? 'Connecting' : 'Connect'),
              ),
              const SizedBox(height: 24),
              SwitchListTile(
                key: const ValueKey<String>('wifi-switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Wi-Fi only'),
                subtitle: const Text('Do not use mobile data'),
                value: c.wifiOnly,
                onChanged: c.setWifiOnly,
              ),
              SwitchListTile(
                key: const ValueKey<String>('pause-switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Pause uploads'),
                value: c.paused,
                onChanged: c.setPaused,
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.help_outline),
                title: const Text('How it works'),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const HelpPage()),
                ),
              ),
              ListTile(
                key: const ValueKey<String>('privacy-link'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.privacy_tip_outlined),
                title: const Text('Privacy policy'),
                onTap: _openPrivacy,
              ),
              if (c.server != null)
                TextButton(
                  key: const ValueKey<String>('sign-out'),
                  onPressed: _signOut,
                  child: const Text('Sign out'),
                ),
              if (BuildConfig.naiveCache || BuildConfig.mediaOnMainThread)
                Text(
                  // COPY-OK: shown only in the measurement builds
                  'Build: cache ${BuildConfig.cacheMode}, listing on ${BuildConfig.mediaThread}',
                  style: small,
                ),
            ],
          ),
        ),
      ),
    );
  }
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
