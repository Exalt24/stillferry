import 'package:material_ui/material_ui.dart';
import 'package:stillferry_media/stillferry_media.dart';

import '../app_controller.dart';
import '../config.dart';
import '../core/sizes.dart';
import '../keep_controller.dart';
import 'backup_page.dart';
import 'cap_dialog.dart';
import 'connect_page.dart';
import 'help_page.dart';
import 'thumbnail_cache.dart';

const String privacyPolicyUrl =
    'https://exalt24.github.io/stillferry/privacy.html';

/// The policy in the phone's browser, or its address on screen when there is no browser.
Future<void> openPrivacyPolicy(
  BuildContext context,
  MediaStoreClient media,
) async {
  final messenger = ScaffoldMessenger.of(context);
  if (await media.openUrl(privacyPolicyUrl)) return;
  messenger.showSnackBar(const SnackBar(content: Text(privacyPolicyUrl)));
}

/// The question before a storage limit takes files off the phone. It says only what was checked.
String capWarning(
  ({int files, int bytes}) lost, {
  required bool unchecked,
  required int stays,
}) {
  final leave = lost.files == 1 ? 'leaves' : 'leave';
  final server = unchecked
      ? 'Your server could not be checked just now, so make sure it still has ${lost.files == 1 ? 'it' : 'them'}.'
      : 'Your server had ${lost.files == 1 ? 'it' : 'them'} when it was last checked.';
  final rest = stays == 0
      ? ''
      : ' ${itemCount(stays)} your server may not have ${stays == 1 ? 'stays' : 'stay'}.';
  return '${itemCount(lost.files)}, ${formatBytes(lost.bytes)}, $leave this phone. $server$rest';
}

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

class _SettingsPageState extends State<SettingsPage>
    with WidgetsBindingObserver {
  MediaPermission? _photos;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lookAtPermission();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Access can be given or taken in the phone settings while the app is away.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _lookAtPermission();
  }

  Future<void> _lookAtPermission() async {
    final p = await widget.controller.media.permissionStatus();
    if (!mounted) return;
    setState(() => _photos = p);
  }

  /// Photo access is only for leaving out what the phone already has, so it is asked here.
  Future<void> _askPhotos() async {
    final media = widget.controller.media;
    // Once Android shows no dialog any more, the phone settings are the only way. A refusal given
    // just now is left alone.
    if (await media.permissionStatus() == MediaPermission.permanentlyDenied) {
      await widget.controller.openSettings();
    } else {
      await media.requestPermission();
    }
    await _lookAtPermission();
  }

  Future<void> _signOut() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign out?'),
        scrollable: true,
        content: const Text(
          'Downloads and backup stop, and Stillferry forgets which albums and rules you keep. Files on this phone and your server stay.',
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

  Future<void> _chooseCap() async {
    final keep = widget.keep;
    final chosen = await showDialog<int>(
      context: context,
      builder: (context) => CapDialog(current: keep.cap),
    );
    if (chosen == null || !mounted) return;
    final limit = chosen == 0 ? null : chosen;
    if (limit != null) {
      final lost = await keep.capPreview(limit);
      if (!mounted) return;
      if (lost.files > 0) {
        final caveats = await keep.capCaveats(limit);
        if (!mounted) return;
        final yes = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Remove older files?'),
            scrollable: true,
            content: Text(
              capWarning(
                lost,
                unchecked: caveats.unchecked,
                stays: caveats.stays,
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const ValueKey<String>('cap-confirm'),
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Remove'),
              ),
            ],
          ),
        );
        if (yes != true) return;
      }
    }
    await keep.setCap(limit);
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
            _heading('Network'),
            SwitchListTile(
              key: const ValueKey<String>('wifi-switch'),
              title: const Text('Wi-Fi only'),
              subtitle: const Text(
                'Downloads and backup do not use mobile data',
              ),
              value: c.wifiOnly,
              onChanged: c.setWifiOnly,
            ),
            _heading('Downloads'),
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
              subtitle: Text(switch (_photos) {
                MediaPermission.granted => 'On',
                MediaPermission.limited =>
                  'Only the photos you picked are checked. Tap to change.',
                _ => 'Needs access to your photos',
              }),
              onTap: _photos == MediaPermission.granted ? null : _askPhotos,
            ),
            ListTile(
              key: const ValueKey<String>('storage-cap'),
              leading: const Icon(Icons.data_usage),
              title: const Text('Storage limit'),
              subtitle: Text(
                k.cap == null
                    ? 'None'
                    : '${formatBytes(k.cap!)}, newest files first',
              ),
              onTap: _chooseCap,
            ),
            _heading('Other apps'),
            SwitchListTile(
              key: const ValueKey<String>('attach-switch'),
              title: const Text('Attach from Immich'),
              subtitle: const Text(
                'Your albums show in the file picker of other apps',
              ),
              value: k.attach,
              onChanged: k.setAttach,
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
              onTap: () => openPrivacyPolicy(context, widget.controller.media),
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
