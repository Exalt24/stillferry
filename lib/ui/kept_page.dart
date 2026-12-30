import 'package:material_ui/material_ui.dart';
import 'package:stillferry_media/stillferry_media.dart';

import '../core/albums.dart';
import '../core/keep_engine.dart';
import '../core/sizes.dart';
import '../keep_controller.dart';
import 'album_page.dart';
import 'notice.dart';
import 'thumbnail_cache.dart';

/// What holds the downloads up, in a sentence and the button that deals with it.
({String text, String? action})? keptNotice(KeepController k) {
  final waiting = k.kept.fold<int>(0, (n, v) => n + v.waiting);
  if (k.keyRefused) {
    return (text: 'The server refused your key.', action: 'Try again');
  }
  if (k.paused) return (text: 'Downloads are paused.', action: 'Resume');
  if (k.kept.any((v) => v.album.problem == AlbumProblem.unreachable)) {
    return (
      text: 'Server not reachable. Your kept files are still here.',
      action: 'Check now',
    );
  }
  if (waiting == 0) return null;
  if (k.stopped) return (text: 'Downloads stopped.', action: 'Resume');
  if (!k.charging) return (text: 'Waiting for the charger.', action: null);
  if (k.offWifi) return (text: 'Waiting for Wi-Fi.', action: null);
  if (k.away) return (text: 'Waiting for your home network.', action: null);
  if (k.noRoom > 0 && k.running != BacklogState.running) {
    return (
      text:
          'Not enough free space on this phone for ${itemCount(k.noRoom)}. Free up some space.',
      action: 'Try again',
    );
  }
  return switch (k.running) {
    BacklogState.running => (
      text: '${itemCount(waiting)} left to download. You can close the app.',
      action: null,
    ),
    BacklogState.waiting => (text: 'Waiting for the network.', action: null),
    BacklogState.idle => (
      text: '${itemCount(waiting)} waiting.',
      action: 'Download now',
    ),
  };
}

/// "Check now" with a word on what came of it, since often nothing on screen changes.
Future<void> checkAndSay(BuildContext context, KeepController keep) async {
  final messenger = ScaffoldMessenger.of(context);
  final said = await keep.checkNow();
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(said)));
}

/// [keptNotice] as a banner, on the Kept tab and on an album that is still coming in.
class KeptNotice extends StatelessWidget {
  const KeptNotice({super.key, required this.keep});

  final KeepController keep;

  @override
  Widget build(BuildContext context) {
    final notice = keptNotice(keep);
    if (notice == null) return const SizedBox.shrink();
    final action = notice.action;
    return Notice(
      text: notice.text,
      textKey: const ValueKey<String>('kept-notice'),
      // The count of what is left changes with every file.
      live: action != null || keep.running != BacklogState.running,
      action: action,
      onAction: action == 'Resume' || action == 'Download now'
          ? keep.resumeDownloads
          : () => checkAndSay(context, keep),
    );
  }
}

/// Space used and where each kept album stands.
class KeptPage extends StatelessWidget {
  const KeptPage({super.key, required this.keep, required this.cache});

  final KeepController keep;
  final ThumbnailCache cache;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Kept'),
        actions: <Widget>[
          Builder(
            builder: (context) => IconButton(
              key: const ValueKey<String>('check-now'),
              tooltip: 'Check now',
              icon: const Icon(Icons.sync),
              onPressed: () => checkAndSay(context, keep),
            ),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: keep,
        builder: (context, _) {
          if (keep.kept.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'Nothing kept yet. Open an album and switch on "Keep on this phone".',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: <Widget>[
              ListTile(
                key: const ValueKey<String>('kept-total'),
                leading: const Icon(Icons.sd_storage_outlined),
                title: Text(
                  keep.cap == null
                      ? '${formatBytes(keep.bytes)} used'
                      : '${formatBytes(keep.bytes)} used of ${formatBytes(keep.cap!)}',
                ),
              ),
              KeptNotice(keep: keep),
              for (final v in keep.kept)
                _KeptCard(keep: keep, cache: cache, view: v),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'Using Free Up Space in the Immich app? Add these folders under its "Keep on device" first.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _KeptCard extends StatelessWidget {
  const _KeptCard({
    required this.keep,
    required this.cache,
    required this.view,
  });

  final KeepController keep;
  final ThumbnailCache cache;
  final KeptView view;

  Widget _problem(
    BuildContext context,
    String text, [
    List<Widget> actions = const <Widget>[],
  ]) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(text),
        if (actions.isNotEmpty)
          Wrap(alignment: WrapAlignment.end, spacing: 8, children: actions),
      ],
    ),
  );

  static String _goneText(KeptAlbum album) {
    if (rulePerson(album.id) != null) {
      return 'This person is no longer on your server.';
    }
    if (isRule(album.id)) return 'Your server no longer answers for this rule.';
    return album.owned
        ? 'No longer on your server.'
        : 'No longer shared with you.';
  }

  /// Held items may be gone from the server, so taking them off the phone is asked about.
  Future<void> _removeHeld(BuildContext context) async {
    final album = view.album;
    final shown = <String>{...album.held};
    final count = itemCount(shown.length);
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove from this phone?'),
        scrollable: true,
        content: Text(
          view.agedOut
              ? '$count no longer match this rule, which happens as they get older than the months it covers. It was not checked that your server still has them.'
              : isRule(album.id)
              ? '$count no longer match this rule. Your server may not have them any more, so this phone may be the only place left.'
              : '$count left this album on your server and may have been deleted there. This phone may be the only place left with them.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey<String>('held-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (yes == true) await keep.approveRemoval(album.id, shown);
  }

  @override
  Widget build(BuildContext context) {
    final album = view.album;
    final held = album.held.length;
    return Card(
      key: ValueKey<String>('kept-${album.name}'),
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          ListTile(
            onTap: () => openAlbum(context, keep, cache, albumOf(view)),
            title: Text(album.name),
            subtitle: Text(
              '${view.onPhone} of ${view.total} on this phone, ${formatBytes(view.bytes)}'
              // With everything saved in another album's folder there is no folder of its own.
              '${view.total > 0 && view.inOtherFolder == view.total ? '' : '\nFolder: Pictures/Stillferry/${album.folder}'
                        '${keep.videosUnderMovies ? ', videos in Movies/Stillferry/${album.folder}' : ''}'}',
            ),
            isThreeLine: !(view.total > 0 && view.inOtherFolder == view.total),
            trailing: IconButton(
              key: ValueKey<String>('remove-${album.name}'),
              tooltip: 'Stop keeping',
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                if (await confirmStopKeeping(context, view)) {
                  await keep.remove(album.id);
                }
              },
            ),
          ),
          if (view.waiting > 0)
            LinearProgressIndicator(
              value: view.total == 0 ? null : view.onPhone / view.total,
            ),
          if (view.inOtherFolder > 0)
            _problem(
              context,
              '${itemCount(view.inOtherFolder)} also in another kept album, saved once in that folder.',
            ),
          if (view.capped > 0)
            _problem(
              context,
              '${itemCount(view.capped)} left out by the storage limit. The newest that fit are kept.',
            ),
          if (album.problem == AlbumProblem.gone)
            _problem(
              context,
              '${_goneText(album)} The files stay until you stop keeping it.',
            ),
          if (album.problem == AlbumProblem.incomplete)
            _problem(
              context,
              'The server sent part of the list, so nothing was removed.',
            ),
          if (held > 0)
            _problem(
              context,
              isRule(album.id)
                  ? '${itemCount(held)} no longer match this rule.'
                  : '${itemCount(held)} left this album on your server.',
              <Widget>[
                TextButton(
                  key: const ValueKey<String>('held-keep'),
                  onPressed: () => keep.keepRemoved(album.id),
                  child: const Text('Keep the files'),
                ),
                FilledButton.tonal(
                  key: const ValueKey<String>('held-remove'),
                  onPressed: () => _removeHeld(context),
                  child: const Text('Remove from phone'),
                ),
              ],
            ),
          if (view.lost > 0 || view.failed > 0)
            _problem(
              context,
              view.lost > 0
                  ? '${itemCount(view.lost)} removed from this phone.'
                  : '${itemCount(view.failed)} could not be downloaded.',
              <Widget>[
                TextButton(
                  key: const ValueKey<String>('download-again'),
                  onPressed: () => keep.downloadAgain(album.id),
                  child: const Text('Download again'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
