import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../config.dart';

/// Server address, key, and the two upload switches.
class SignInPage extends StatefulWidget {
  const SignInPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends State<SignInPage> {
  late final TextEditingController _url = TextEditingController(
    text: widget.controller.server?.url ?? 'http://10.0.2.2:2283',
  );
  late final TextEditingController _key = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _url.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    setState(() => _busy = true);
    final ok = await widget.controller.connect(_url.text, _key.text);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Scaffold(
      appBar: AppBar(title: const Text('Server')),
      body: ListenableBuilder(
        listenable: c,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.all(20),
          children: <Widget>[
            TextField(
              key: const ValueKey<String>('server-url'),
              controller: _url,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Server address',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey<String>('server-key'),
              controller: _key,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: c.server == null ? 'Key' : 'New key',
                errorText: c.connectError,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              key: const ValueKey<String>('connect-button'),
              onPressed: _busy ? null : _connect,
              child: Text(_busy ? 'Connecting' : 'Connect'),
            ),
            const SizedBox(height: 24),
            SwitchListTile(
              key: const ValueKey<String>('wifi-switch'),
              title: const Text('Wi-Fi only'),
              subtitle: const Text('Upload on networks that are not metered'),
              value: c.wifiOnly,
              onChanged: c.setWifiOnly,
            ),
            SwitchListTile(
              key: const ValueKey<String>('pause-switch'),
              title: const Text('Pause uploads'),
              value: c.paused,
              onChanged: c.setPaused,
            ),
            if (c.server != null)
              TextButton(
                onPressed: () async {
                  await c.signOut();
                },
                child: const Text('Sign out'),
              ),
            const SizedBox(height: 24),
            Text(
              'Build: cache ${BuildConfig.cacheMode}, listing on ${BuildConfig.mediaThread}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
