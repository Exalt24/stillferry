import 'package:material_ui/material_ui.dart';
import 'package:stillferry_media/stillferry_media.dart';

import '../app_controller.dart';
import '../config.dart';
import '../keep_controller.dart';
import 'backup_page.dart';
import 'connect_page.dart';
import 'help_page.dart';
import 'thumbnail_cache.dart';

const String privacyPolicyUrl =
    'https://exalt24.github.io/stillferry/privacy.html';

/// Server, downloads, backup, help.
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.controller,
    required this.keep,
    required this.cache,
  });

  final AppController controller;
  final KeepController keep;
  final ThumbnailCache cache;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _seesPhotos = false;

  @override
  void initState() {
    super.initState();
    _lookAtPermission();
  }

  Future<void> _lookAtPermission() async {
    final p = await widget.controller.media.permissionStatus();
    if (!mounted) return;
    setState(
      () => _seesPhotos =
          p == MediaPermission.granted || p == MediaPermission.limited,
    );
  }

  /// Photo access is only for leaving out what the phone already has, so it is asked here.
  Future<void> _askPhotos() async {
    final p = await widget.controller.media.requestPermission();
    if (p == MediaPermission.permanentlyDenied) {
      await widget.controller.openSettings();
    }
    await _lookAtPermission();
  }

  Future<void> _signOut() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign out?'),
        content: const Text(
          'Downloads and backup stop. Files on this phone and your server stay.',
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
      widget.keep.forget();
    }
  }

  Future<void> _openPrivacy() async {
    final opened = await widget.controller.media.openUrl(privacyPolicyUrl);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text(privacyPolicyUrl)));
    }
  }

  void _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.labelLarge),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final k = widget.keep;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListenableBuilder(
        listenable: Listenable.merge(<Listenable>[c, k]),
        builder: (context, _) => ListView(
          children: <Widget>[
            ListTile(
              key: const ValueKey<String>('server-tile'),
              leading: const Icon(Icons.dns_outlined),
              title: const Text('Server and key'),
              subtitle: Text(c.server?.url ?? ''),
              onTap: () => _open(ConnectPage(controller: c)),
            ),
            _heading('Downloads'),
            SwitchListTile(
              key: const ValueKey<String>('wifi-switch'),
              title: const Text('Wi-Fi only'),
              subtitle: const Text('Do not use mobile data'),
              value: c.wifiOnly,
              onChanged: c.setWifiOnly,
            ),
            SwitchListTile(
              key: const ValueKey<String>('charging-switch'),
              title: const Text('Only while charging'),
              value: k.chargingOnly,
              onChanged: k.setChargingOnly,
            ),
            SwitchListTile(
              key: const ValueKey<String>('keep-pause-switch'),
              title: const Text('Pause downloads'),
              value: k.paused,
              onChanged: k.setPaused,
            ),
            ListTile(
              key: const ValueKey<String>('photo-access'),
              leading: const Icon(Icons.filter_none),
              title: const Text('Skip photos already on this phone'),
              subtitle: Text(
                _seesPhotos ? 'On' : 'Needs access to your photos',
              ),
              onTap: _seesPhotos ? null : _askPhotos,
            ),
            _heading('Upload'),
            ListTile(
              key: const ValueKey<String>('backup-tile'),
              leading: const Icon(Icons.backup_outlined),
              title: const Text('Back up this phone'),
              subtitle: Text(c.backupOn ? 'On' : 'Off'),
              onTap: () async {
                _open(BackupPage(controller: c, cache: widget.cache));
              },
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.help_outline),
              title: const Text('How it works'),
              onTap: () => _open(const HelpPage()),
            ),
            ListTile(
              key: const ValueKey<String>('privacy-link'),
              leading: const Icon(Icons.privacy_tip_outlined),
              title: const Text('Privacy policy'),
              onTap: _openPrivacy,
            ),
            TextButton(
              key: const ValueKey<String>('sign-out'),
              onPressed: _signOut,
              child: const Text('Sign out'),
            ),
            if (BuildConfig.naiveCache || BuildConfig.mediaOnMainThread)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  // COPY-OK: shown only in the measurement builds
                  'Build: cache ${BuildConfig.cacheMode}, listing on ${BuildConfig.mediaThread}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
