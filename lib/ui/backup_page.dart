import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../core/backup_status.dart';
import 'connect_page.dart';
import 'not_backed_up_page.dart';
import 'notice.dart';
import 'scrubber.dart' show monthDayLabel;
import 'thumbnail_cache.dart';
import 'timeline_view.dart';

/// "Back up this phone": the switch, and while it is on, where the upload stands.
class BackupPage extends StatelessWidget {
  const BackupPage({super.key, required this.controller, required this.cache});

  final AppController controller;
  final ThumbnailCache cache;

  Future<void> _switch(BuildContext context, bool value) async {
    final messenger = ScaffoldMessenger.of(context);
    if (value) {
      // Asked before anything is sent: turning this on must not upload a whole library unasked.
      final range = await showDialog<BackupRange>(
        context: context,
        builder: (_) => FirstBackupDialog(
          since: controller.since,
          chosenBefore: controller.rangeChosen,
        ),
      );
      if (range == null) return;
      if (range != BackupRange.kept) {
        await controller.setSince(
          range == BackupRange.newOnly ? DateTime.now() : null,
        );
      }
    }
    final problem = await controller.setBackupOn(value);
    if (problem != null) {
      messenger.showSnackBar(SnackBar(content: Text(problem)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Back up this phone'),
        actions: <Widget>[
          IconButton(
            key: const ValueKey<String>('backup-options'),
            tooltip: 'Backup options',
            icon: const Icon(Icons.tune),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => BackupOptionsPage(controller: c),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: c,
          builder: (context, _) => Column(
            children: <Widget>[
              SwitchListTile(
                key: const ValueKey<String>('backup-switch'),
                title: const Text('Back up photos and videos'),
                subtitle: const Text('Copies of kept albums are not uploaded'),
                value: c.backupOn,
                onChanged: (v) => _switch(context, v),
              ),
              Expanded(child: _body(context)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final c = controller;
    if (!c.backupOn) {
      return const Padding(
        padding: EdgeInsets.all(32),
        child: Text(
          'Off. Turn it on to copy this phone\'s photos to your server.',
          textAlign: TextAlign.center,
        ),
      );
    }
    switch (c.gate) {
      case Gate.loading:
        return const Center(child: CircularProgressIndicator());
      case Gate.askPermission:
        return PermissionPage(
          title: 'Back up your photos',
          body:
              'Stillferry reads your photos to copy them to your server. '
              'Allow their location too, so the copies keep it.',
          button: 'Allow access',
          onPressed: c.requestPermission,
        );
      case Gate.denied:
        return PermissionPage(
          title: 'Access is off',
          body:
              'Turn on Photos and videos for Stillferry in the phone settings.',
          button: 'Open settings',
          onPressed: c.openSettings,
        );
      case Gate.ready:
        return _timeline(context);
    }
  }

  Widget _timeline(BuildContext context) {
    final c = controller;
    void open(Widget page) =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => page));
    void act(StatusAction action) {
      switch (action) {
        case StatusAction.connect:
        case StatusAction.settings:
          open(ConnectPage(controller: c));
        case StatusAction.backUp:
          c.backUpNow();
        case StatusAction.stop:
          c.stopBackup();
        case StatusAction.resume:
          c.setPaused(false);
        case StatusAction.retry:
          c.refreshAll();
        case StatusAction.none:
          break;
      }
    }

    return LayoutBuilder(
      builder: (context, box) => Column(
        children: <Widget>[
          // At a large font on a short screen the card scrolls instead of pushing the grid away.
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: box.maxHeight * 0.6),
            child: SingleChildScrollView(
              child: Column(
                children: <Widget>[
                  StatusCard(
                    status: c.status,
                    onAction: act,
                    onShowList: () =>
                        open(NotBackedUpPage(controller: c, cache: cache)),
                  ),
                  if (c.limited)
                    NoticeBar(
                      text: 'Only the items you picked are backed up.',
                      onFix: c.fixAccess,
                    )
                  else if (c.locationHidden)
                    NoticeBar(
                      text: 'Copies will lose their location.',
                      onFix: c.fixAccess,
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: c.groups.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: Text(
                        'No photos or videos yet. Take one and it shows up here.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : TimelineView(groups: c.groups, cache: cache),
          ),
        ],
      ),
    );
  }
}

/// The answer to what to send: the date already chosen, only what is new, or all of it.
enum BackupRange { kept, newOnly, all }

/// Asked when backup is turned on, with the earlier answer selected.
class FirstBackupDialog extends StatefulWidget {
  const FirstBackupDialog({super.key, this.since, this.chosenBefore = false});

  final DateTime? since;
  final bool chosenBefore;

  @override
  State<FirstBackupDialog> createState() => _FirstBackupDialogState();
}

class _FirstBackupDialogState extends State<FirstBackupDialog> {
  late BackupRange _range = !widget.chosenBefore
      ? BackupRange.newOnly
      : widget.since == null
      ? BackupRange.all
      : BackupRange.kept;

  Widget _choice(BackupRange range, String key, String title, String detail) =>
      ListTile(
        key: ValueKey<String>(key),
        contentPadding: EdgeInsets.zero,
        leading: Icon(
          _range == range
              ? Icons.radio_button_checked
              : Icons.radio_button_unchecked,
        ),
        title: Text(title),
        subtitle: Text(detail),
        selected: _range == range,
        onTap: () => setState(() => _range = range),
      );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('What to back up'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (widget.since != null)
          _choice(
            BackupRange.kept,
            'first-kept',
            'Taken from ${monthDayLabel(widget.since!)}',
            'The date you chose before',
          ),
        _choice(
          BackupRange.newOnly,
          'first-new',
          'New photos and videos only',
          'Taken from today on',
        ),
        _choice(
          BackupRange.all,
          'first-all',
          'Everything',
          'Every photo and video on this phone',
        ),
      ],
    ),
    actions: <Widget>[
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey<String>('first-confirm'),
        onPressed: () => Navigator.of(context).pop(_range),
        child: const Text('Turn on'),
      ),
    ],
  );
}

/// What to back up, and pausing uploads.
class BackupOptionsPage extends StatelessWidget {
  const BackupOptionsPage({super.key, required this.controller});

  final AppController controller;

  Future<void> _chooseRange(BuildContext context) async {
    final c = controller;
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
    if (onlyFrom == null || !context.mounted) return;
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

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Scaffold(
      appBar: AppBar(title: const Text('Backup options')),
      body: ListenableBuilder(
        listenable: c,
        builder: (context, _) => ListView(
          children: <Widget>[
            ListTile(
              key: const ValueKey<String>('range-tile'),
              leading: const Icon(Icons.event_outlined),
              title: const Text('What to back up'),
              subtitle: Text(
                c.sinceLabel == null
                    ? 'Everything'
                    : 'Taken on or after ${c.sinceLabel}. Older files are left out.',
              ),
              onTap: () => _chooseRange(context),
            ),
            SwitchListTile(
              key: const ValueKey<String>('pause-switch'),
              title: const Text('Pause uploads'),
              value: c.paused,
              onChanged: c.backupOn ? c.setPaused : null,
            ),
          ],
        ),
      ),
    );
  }
}

class PermissionPage extends StatelessWidget {
  const PermissionPage({
    super.key,
    required this.title,
    required this.body,
    required this.button,
    required this.onPressed,
  });

  final String title;
  final String body;
  final String button;
  final Future<void> Function() onPressed;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (box.maxHeight - 64).clamp(0, double.infinity),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Icon(Icons.photo_library_outlined, size: 56),
                  const SizedBox(height: 24),
                  Text(
                    title,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 12),
                  Text(body, style: Theme.of(context).textTheme.bodyLarge),
                  const SizedBox(height: 32),
                  FilledButton(
                    key: const ValueKey<String>('permission-button'),
                    onPressed: onPressed,
                    child: Text(button),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The card above the grid: where the backup stands and the one thing to do about it.
class StatusCard extends StatelessWidget {
  const StatusCard({
    super.key,
    required this.status,
    required this.onAction,
    required this.onShowList,
  });

  final BackupStatus status;
  final void Function(StatusAction action) onAction;
  final VoidCallback onShowList;

  static const Map<StatusAction, String> labels = <StatusAction, String>{
    StatusAction.connect: 'Connect',
    StatusAction.settings: 'Enter key',
    StatusAction.backUp: 'Back up now',
    StatusAction.stop: 'Stop',
    StatusAction.resume: 'Resume',
    StatusAction.retry: 'Check again',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = labels[status.action];
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (status.safe)
                  Padding(
                    padding: const EdgeInsets.only(right: 8, top: 2),
                    child: Icon(
                      Icons.verified_outlined,
                      color: theme.colorScheme.primary,
                      semanticLabel: 'All safe',
                    ),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      // The headline is announced; the counting under it is not.
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          status.headline,
                          key: const ValueKey<String>('status-headline'),
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      Text(
                        status.detail,
                        key: const ValueKey<String>('status-line'),
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (status.busy)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: LinearProgressIndicator(),
              ),
            if (label != null || status.showList)
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: <Widget>[
                  if (status.showList)
                    TextButton(
                      key: const ValueKey<String>('list-button'),
                      onPressed: onShowList,
                      child: const Text('See which'),
                    ),
                  if (label != null)
                    FilledButton.tonal(
                      key: const ValueKey<String>('action-button'),
                      onPressed: () => onAction(status.action),
                      child: Text(label),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class NoticeBar extends StatelessWidget {
  const NoticeBar({super.key, required this.text, required this.onFix});

  final String text;
  final VoidCallback onFix;

  @override
  Widget build(BuildContext context) =>
      Notice(text: text, action: 'Fix', onAction: onFix, live: true);
}
