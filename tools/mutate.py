"""Mutation pass: remove or flip one guard at a time and require the test suite to go red.

    python tools/mutate.py [--only M01,M02] [--append] [--out docs/test-runs/mutation.json] [--flutter PATH]

Each mutant is an exact text replacement in one source file. The pass first runs the suite on the
untouched code (it must be green), then for every mutant applies it, runs `flutter test`, restores the
file, and records whether the suite failed (the mutant was caught) or passed (it survived). The exit
code is 0 only when every mutant was caught and every pattern was found exactly once.
"""
import argparse
import json
import os
import pathlib
import signal
import subprocess
import sys
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
ENGINE = "lib/core/upload_engine.dart"
GROUP = "lib/core/day_grouping.dart"
LAYOUT = "lib/ui/timeline_layout.dart"
CACHE = "lib/ui/thumbnail_cache.dart"
HTTP = "lib/data/immich_http.dart"
SHA = "lib/core/sha1.dart"
URL = "lib/data/server_url.dart"
STATUS = "lib/core/backup_status.dart"
BACKLOG = "lib/background/backlog_run.dart"
SINCE = "lib/core/since.dart"
KEEP = "lib/core/keep_engine.dart"
APP = "lib/app_controller.dart"
CONTROLLER = "lib/keep_controller.dart"
JOB = "lib/background/upload_job.dart"
KEEPRUN = "lib/background/keep_run.dart"
BACKLOGMAIN = "lib/background/backlog.dart"
KEPTPAGE = "lib/ui/kept_page.dart"
SETTINGSPAGE = "lib/ui/settings_page.dart"
BACKUPPAGE = "lib/ui/backup_page.dart"
SETTINGS = "lib/data/settings.dart"
APPDB = "lib/data/app_db.dart"
KEEPSTORE = "lib/data/keep_store.dart"
VIEWER = "lib/ui/viewer_page.dart"
ALBUMPAGE = "lib/ui/album_page.dart"
ALBUMSPAGE = "lib/ui/albums_page.dart"
SCRUBBER = "lib/ui/scrubber.dart"
TIMELINE = "lib/ui/timeline_view.dart"
HELP = "lib/ui/help_page.dart"

# (id, file, what the guard does, old text, new text)
MUTANTS = [
    ("M01", ENGINE, "queue keeps one entry per checksum",
     "if (queuedById[l.id] == c || knownChecksums.contains(c)) continue;",
     "if (queuedById[l.id] == c) continue;"),
    ("M02", ENGINE, "photos the server already holds are never queued",
     "      if (remoteChecksums.contains(c)) continue;\n", ""),
    ("M03", ENGINE, "recovery after a kill takes in-flight entries back",
     "if (i.status == UploadStatus.inFlight && now - i.leasedMs >= leaseMs) {", "if (false) {"),
    ("M04", ENGINE, "a lease only expires after its time",
     "now - i.leasedMs >= leaseMs", "now - i.leasedMs < leaseMs"),
    ("M05", ENGINE, "a waiting photo is not retried before its time",
     "i.nextAttemptMs <= now)", "i.nextAttemptMs >= now)"),
    ("M06", ENGINE, "the deadline ends a run",
     "      if (deadlineMs != null && now >= deadlineMs) break;\n", ""),
    ("M07", ENGINE, "a closed gate stops the run before the next batch",
     "      if (!await gate.allowed()) {\n        report.block = RunBlock.gate;\n        break;\n      }\n", ""),
    ("M08", ENGINE, "a closed gate stops the run between photos",
     "      if (!await gate.allowed()) {\n        report.block = RunBlock.gate;\n        return true;\n      }\n", ""),
    ("M09", ENGINE, "newest photos go first",
     "b.takenMs.compareTo(a.takenMs)", "a.takenMs.compareTo(b.takenMs)"),
    ("M10", ENGINE, "a refused key on the check call stops the run",
     "      if (e.kind == ApiFailure.auth) {\n        report.block = RunBlock.auth;\n        return true;\n      }\n", ""),
    ("M11", ENGINE, "a refused key on an upload is not charged as an attempt",
     "          await store.put(\n            leased.copyWith(status: UploadStatus.pending, leasedMs: 0),\n          );\n          report.block = e.kind == ApiFailure.auth",
     "          await (e.kind == ApiFailure.auth\n              ? _fail(leased, e, report)\n              : store.put(\n                  leased.copyWith(status: UploadStatus.pending, leasedMs: 0),\n                ));\n          report.block = e.kind == ApiFailure.auth"),
    ("M12", ENGINE, "a rejected file fails for good",
     "if (e.kind == ApiFailure.rejected) {", "if (false) {"),
    ("M13", ENGINE, "a photo fails for good at the maximum attempt count",
     "if (attempts >= policy.maxAttempts) {", "if (attempts > policy.maxAttempts) {"),
    ("M14", ENGINE, "the backoff stops growing at the cap",
     "      if (wait >= capMs) return capMs;\n", ""),
    ("M15", ENGINE, "the backoff doubles",
     "wait *= 2;", "wait += baseMs;"),
    ("M16", ENGINE, "a photo the server already had is marked as found, not uploaded",
     "          duplicate: true,\n", "          duplicate: false,\n"),
    ("M17", ENGINE, "a photo found on the server is reported as settled",
     "        await onSettled?.call(settled);\n        report.duplicates++;", "        report.duplicates++;"),
    ("M18", GROUP, "days run newest first",
     "..sort((a, b) => b.compareTo(a));", "..sort((a, b) => a.compareTo(b));"),
    ("M19", GROUP, "photos inside a day run newest first",
     "final byTime = b.takenMs.compareTo(a.takenMs);", "final byTime = a.takenMs.compareTo(b.takenMs);"),
    ("M20", GROUP, "the key breaks ties so input order never matters",
     "return byTime != 0 ? byTime : a.key.compareTo(b.key);", "return byTime;"),
    ("M21", GROUP, "a server photo with a device twin is not listed twice",
     "    if (localChecksums.contains(r.checksum)) continue;\n", ""),
    ("M22", GROUP, "a device photo the server holds shows as both",
     "state: match == null ? SyncState.localOnly : SyncState.both,", "state: SyncState.localOnly,"),
    ("M23", LAYOUT, "a grid row holds a full set of columns",
     "final rows = (count + columns - 1) ~/ columns;", "final rows = count ~/ columns;"),
    ("M24", LAYOUT, "the section search includes the section that starts at the offset",
     "if (starts[mid] <= offset) {", "if (starts[mid] < offset) {"),
    ("M25", LAYOUT, "the scrubber position is clamped to the track",
     "fraction.clamp(0.0, 1.0) * maxScrollExtent;", "fraction * maxScrollExtent;"),
    ("M26", CACHE, "the cache stays inside its byte budget",
     "while (_held > options.maxBytes && _bytes.length > 1) {", "while (false) {"),
    ("M27", CACHE, "the newest queued request loads first",
     "          ? _queue.removeLast()\n          : _queue.removeAt(0);",
     "          ? _queue.removeAt(0)\n          : _queue.removeAt(0);"),
    ("M28", CACHE, "a used entry moves to the fresh end of the cache",
     "      _bytes[key] = cached;\n", ""),
    ("M29", HTTP, "a 403 is an auth failure like a 401",
     "if (status == 401 || status == 403) return ApiFailure.auth;", "if (status == 401) return ApiFailure.auth;"),
    ("M30", HTTP, "a request timeout and a 429 are retryable",
     "status == 408 || status == 409 || status == 429 || status >= 500", "status >= 500"),
    ("M31", HTTP, "single digit bytes are padded in the hex checksum",
     "padLeft(2, '0')).join();", "padLeft(1, '0')).join();"),
    ("M32", HTTP, "a 200 on upload means the server already had the photo",
     "duplicate: json['status'] == 'duplicate',", "duplicate: false,"),
    ("M33", HTTP, "the checksum header goes with every upload",
     "'x-immich-checksum': request.checksum", "'x-ignored': request.checksum"),
    ("M34", HTTP, "accept means accept",
     "['action'] == 'accept'", "['action'] == 'reject'"),
    ("M35", SHA, "the last short chunk is cut to its real length",
     "input.add(n == buffer.length ? buffer : buffer.sublist(0, n));", "input.add(buffer);"),
    ("M36", ENGINE, "an edited file is queued again",
     "if (queuedById[l.id] == c || knownChecksums.contains(c)) continue;",
     "if (queuedById.containsKey(l.id) || knownChecksums.contains(c)) continue;"),
    ("M37", ENGINE, "the address of a half sent file is stored",
     "              uploadUrl: url,\n", ""),
    ("M38", HTTP, "a dropped upload continues where the server stopped",
     "offset = int.tryParse(status.headers['upload-offset'] ?? '') ?? 0;", "offset = 0;"),
    ("M39", HTTP, "an interim 1xx answer is not the answer",
     "if (status < 200) {", "if (status < 100) {"),
    ("M40", URL, "plain http is refused outside a home network",
     "if (!isLocalHost(uri.host)) {", "if (false) {"),
    ("M41", STATUS, "all safe needs a check against the server",
     "if (!f.verified) {", "if (false) {"),
    ("M42", BACKLOG, "a silent server is given up on in the end",
     "++unreachable > maxUnreachable", "++unreachable < 0"),
    ("M43", HTTP, "an empty list is never sent to the check",
     "    if (requests.isEmpty) return const <CheckVerdict>[];\n", ""),
    ("M44", "lib/main.dart", "the background entry point is part of the release build",
     "export 'background/backlog.dart' show backlogMain;\n", ""),
    ("M45", HTTP, "a chunked answer is complete at its last chunk",
     "headers['transfer-encoding']?.toLowerCase() == 'chunked';", "false;"),
    ("M46", ENGINE, "a file older than the start date is not queued",
     "if (c == null || l.takenMs < from) continue;", "if (c == null) continue;"),
    ("M47", ENGINE, "a row queued before the date was set is not sent",
     "i.takenMs >= from && _due(i, now)", "_due(i, now)"),
    ("M48", ENGINE, "a date set during a run holds back the rest of the batch",
     "      if (i.takenMs < await cutoff()) continue;\n", ""),
    ("M49", ENGINE, "an old waiting copy does not stand in for a newer one",
     "if (i.takenMs >= from || i.status == UploadStatus.done) i.checksum,", "i.checksum,"),
    ("M50", ENGINE, "left out rows are not counted as work still to do",
     "if (i.takenMs >= from) i,", "i,"),
    ("M51", STATUS, "no all safe mark while files are left out",
     "safe: f.leftOut == 0,", "safe: true,"),
    ("M52", SINCE, "an older file the server has is not called left out",
     "(a.checksum == null || !remoteChecksums.contains(a.checksum)),", "true,"),
    ('K01', KEEP, 'a refused key stops the sync instead of marking the album',
     '      if (e.kind == ApiFailure.auth) rethrow;\n      refused = e;', '      refused = e;'),
    ('K02', KEEP, 'a list shorter than the album count removes nothing',
     'final whole = listing.assets.length >= listing.count;', 'final whole = true;'),
    ('K03', KEEP, 'a large removal is held',
     '} else if (unanswered.isNotEmpty || removalAsks(gone.length, had.length)) {', '} else if (false) {'),
    ('K04', KEEP, 'held items stay members until the answer',
     '      keepToo.addAll(gone);\n      held = {for (final a in gone) a.id};', '      held = {for (final a in gone) a.id};'),
    ('K05', KEEP, 'more than half the album asks',
     'removed * 2 > had', 'removed > had'),
    ('K06', KEEP, 'more than twenty asks',
     '(removed > maxSilent || ', '('),
    ('K07', KEEP, 'a yes covers only what was asked about',
     'final agreed = ids.intersection(album.held);', 'final agreed = ids;'),
    ('K08', KEEP, 'an edited file is not deleted',
     'if (await device.sha1(file.path) == row.checksum &&\n            await device.delete(id)) {', 'if (await device.delete(id)) {'),
    ('K09', KEEP, 'a file another album wants is not released',
     'if (!wanted.containsKey(row.checksum)) await _release(row, released);', 'await _release(row, released);'),
    ('K10', KEEP, 'an edited file is not moved',
     '              await device.sha1(file.path) == next.checksum) {', '              file.size >= 0) {'),
    ('K11', KEEP, 'an album removed during the answer stays removed',
     '    if (album == null) return;\n    final listing = answer;', '    final listing = answer;'),
    ('K12', KEEP, 'a removed file is marked, not fetched again',
     '          await store.updateFile(row.copyWith(state: KeptState.lost));', '          await store.updateFile(row.copyWith(state: KeptState.waiting));'),
    ('K13', KEEP, "a changed file is left as the person's",
     'state: same ? KeptState.done : KeptState.changed,', 'state: KeptState.done,'),
    ('K14', KEEP, 'a damaged download is not published',
     'if (await device.sha1(part) != file.checksum) {', 'if (false) {'),
    ('K15', KEEP, 'a file already written is taken back',
     '        if (await _adopt(file, unnamed[file.size])) {', '        if (false) {'),
    ('K17', KEEP, 'no room stops the run',
     'if (await device.freeBytes() < file.size * 2 + spareBytes) {', 'if (false) {'),
    ('K18', KEEP, 'a photo the phone has is not downloaded',
     '            state: others.contains(a.checksum)\n                ? KeptState.elsewhere\n                : over.contains(a.checksum)', '            state: over.contains(a.checksum)'),
    ('K19', KEEP, 'removed files that are kept are never deleted later',
     '      await store.deleteFile(a.checksum);\n    }\n  }', '    }\n  }'),
    ('K20', KEEP, 'a closed gate downloads nothing',
     '      if (!await gate.allowed()) {\n        report.block = KeepBlock.gate;\n        break;\n      }\n', ''),
    ('K21', KEEP, 'the storage limit leaves out what does not fit',
     'if (used + a.size > limit) {', 'if (false) {'),
    ('K22', KEEP, 'the newest files get the room under a limit',
     'final byTime = b.takenMs.compareTo(a.takenMs);\n        return byTime != 0 ? byTime : a.checksum',
     'final byTime = a.takenMs.compareTo(b.takenMs);\n        return byTime != 0 ? byTime : a.checksum'),
    ('K23', KEEP, 'a limit never deletes an edited file',
     '    if (await device.sha1(file.path) != row.checksum) {\n      await store.markOwn(id);\n      return KeptState.changed;\n    }\n', ''),
    ('K24', KEEP, 'what is asked for again still has to fit the limit',
     'if (n > 0 && await cap?.call() != null) await settle();', ''),
    ('K25', KEEP, "a file goes in a real album's folder before a rule's",
     'final byKind = (isRule(a.id) ? 1 : 0) - (isRule(b.id) ? 1 : 0);', 'const byKind = 0;'),
    ('K26', KEEP, 'a file comes back when the limit has room again',
     'next.state == KeptState.capped && !over.contains(entry.key)', 'false'),
    ('K27', KEEP, 'a waiting file over the limit is not downloaded',
     '      } else if (row.state == KeptState.waiting ||\n          row.state == KeptState.retry) {', '      } else if (false) {'),
    ('M53', ENGINE, 'a queued row follows its file',
     '    await _followFiles(files, from);\n', ''),
    ('M54', ENGINE, 'what was sent stays written down',
     '      if (row.status == UploadStatus.done) continue;\n', ''),
    ('M55', ENGINE, 'a file not read this time keeps its row',
     '      if (here != null && here.checksum == null) continue;\n', ''),
    ('M56', ENGINE, 'a row moves to a copy the start date takes in',
     '(have.takenMs < from && f.takenMs >= from)', 'false'),
    ('M57', JOB, 'pause holds uploads',
     'if (await _settings.flag(SettingKeys.paused)) return Hold.paused;', ''),
    ('M58', JOB, 'the card Stop holds uploads',
     'if (await _settings.flag(SettingKeys.backupStopped)) return Hold.stopped;', ''),
    ('M59', JOB, 'the notification Stop holds uploads',
     'if (await media.stopPressed(uploads: true)) return Hold.stopped;', ''),
    ('M60', BACKLOG, 'a moved file is looked for before it is called a problem',
     'if (!looked &&', 'if (false &&'),
    ('M61', BACKLOG, 'an unreachable album is not up to date',
     'if (problems(AlbumProblem.unreachable) > 0) return _serverAway;', ''),
    ('M62', BACKLOG, 'an album that was not checked is not up to date',
     'if (unchecked > 0) {', 'if (false) {'),
    ('M63', BACKLOG, 'an earlier failed download is not up to date',
     "if (failed > 0) {\n    return BacklogResult(\n      'Downloads finished", "if (false) {\n    return BacklogResult(\n      'Downloads finished"),
    ('M64', BACKLOG, 'held items ask for an answer',
     'if (held > 0) {', 'if (false) {'),
    ('M65', BACKLOG, 'removed files are not up to date',
     'if (lost > 0) {', 'if (false) {'),
    ('M66', BACKLOG, 'files left out by the limit are said',
     'if (capped > 0) {', 'if (false) {'),
    ('M67', BACKLOG, 'a success never hides a problem',
     'if (downloads == null || downloads.ok) return backup;', 'if (downloads == null || backup.ok) return backup;'),
    ('M68', BACKLOGMAIN, 'nothing is claimed while another run holds the albums',
     'if (report != null || (await albums.albums()).isEmpty) return report;', 'return report;'),
    ('M69', APP, 'sign out turns backup off',
     '    await _turnOff();\n    stopped = false;\n', ''),
    ('M70', APP, 'backup is not carried to another account',
     'if (turnedOff) await _turnOff();', ''),
    ('M71', APP, 'another account needs no upload right',
     'if (backupOn && !otherAccount) {', 'if (backupOn) {'),
    ('M72', APP, 'connecting lifts no pause',
     'if (await PauseGate(settings, media).hold() == Hold.none) {', 'if (true) {'),
    ('M73', APP, 'a run by itself needs something to send',
     'if (authFailed || !await _sendable()) return;', 'if (authFailed) return;'),
    ('M74', APP, 'a run by itself waits for Wi-Fi',
     'if (hold == Hold.none) await _startRun();', 'await _startRun();'),
    ('M75', APP, 'ending uploads leaves downloads going',
     '    await media.stopBacklog();\n    await continueDownloads();\n', '    await media.stopBacklog();\n'),
    ('M76', APP, 'the card Stop is written down',
     'await settings.setFlag(SettingKeys.backupStopped, true);', ''),
    ('M77', APP, 'Back up now lifts the Stop',
     '    await _liftStop();\n    await retryFailed();', '    await retryFailed();'),
    ('M78', APP, 'mobile data allowed starts what waited',
     '    } else if (!value) {', '    } else if (false) {'),
    ('M79', APP, 'a pause or Stop starts no downloads',
     'if (hold == Hold.paused || hold == Hold.stopped) return;', ''),
    ('M80', APP, 'nothing due starts no run',
     'if (!due) return;', ''),
    ('M81', CONTROLLER, 'download again lifts no pause',
     '    await (await _engine()).fetchAgain(albumId);\n    await reload();\n    await _carryOn();', '    await (await _engine()).fetchAgain(albumId);\n    await resumeDownloads();'),
    ('M82', CONTROLLER, 'a changed key reloads the albums',
     '      unawaited(loadAlbums());\n', ''),
    ('M83', STATUS, 'a stopped backup says so',
     'if (f.stopped && left > 0) {', 'if (false) {'),
    ('M84', KEPTPAGE, 'removing held items asks first',
     'if (yes == true) await keep.approveRemoval(album.id, shown);', 'await keep.approveRemoval(album.id, shown);'),
    ('M85', KEPTPAGE, 'an unshared album is not called gone',
     'return album.owned\n', 'return true\n'),
    ('M86', KEPTPAGE, 'a ticking count is not announced',
     'live: action != null || keep.running != BacklogState.running,', 'live: true,'),
    ('M87', SETTINGSPAGE, 'the limit warning says when nothing was checked',
     'final server = unchecked\n', 'final server = false\n'),
    ('M88', BACKUPPAGE, 'the earlier choice is offered again',
     '!widget.chosenBefore\n', 'true\n'),
    ('K28', KEEP, 'a limit never takes what may be the only copy',
     'unsure.contains(c) && rows[c]?.state == KeptState.done;', 'false;'),
    ('K29', KEEP, 'a gone album is not counted as on the server',
     'album.problem == AlbumProblem.gone || album.held.contains(a.id);\n        (doubt', 'album.held.contains(a.id);\n        (doubt'),
    ('K30', KEEP, 'files already written need no room',
     '    have.addAll(await _alreadyWritten(assets, rows, have));\n', ''),
    ('K31', KEEP, 'a file already written is found in any folder',
     '      ...sameSize.where((f) => f.folder != file.folder),\n', ''),
    ('K32', KEEPRUN, 'off the charger downloads wait',
     'return Hold.charger;', 'return Hold.none;'),
    ('K33', KEEP, 'a held removal stays held until it is answered',
     '} else if (unanswered.isNotEmpty || removalAsks', '} else if (removalAsks'),
    ('K34', KEEP, 'a partial list does not drop the question',
     '      held = unanswered;\n', ''),
    ('K35', KEEP, 'download again is for one album',
     'if (!over || !theirs.contains(row.checksum)) continue;', 'if (!over) continue;'),
    ('K36', KEEP, 'a file dropped during its download is not published',
     'if (!await _asked(file)) {', 'if (false) {'),
    ('K37', KEEP, 'a file dropped just after publishing is taken back',
     '          await device.delete(written.id);\n          await remote.discard(file.checksum);\n          continue;\n        }\n        await remote.discard',
     '          await remote.discard(file.checksum);\n          continue;\n        }\n        await remote.discard'),
    ('K38', KEEPSTORE, 'a row that is gone is not written back',
     'return changed > 0;', 'return true;'),
    ('M89', ENGINE, 'a cut off upload goes behind the others',
     'return last != 0 ? last : b.takenMs', 'return b.takenMs'),
    ('M90', ENGINE, 'a resumable upload keeps its place',
     'i.leasedMs > 0 && i.uploadUrl == null;', 'i.leasedMs > 0;'),
    ('M91', ENGINE, 'a refused key is not a cut off upload',
     'leased.copyWith(status: UploadStatus.pending, leasedMs: 0),', 'leased.copyWith(status: UploadStatus.pending),'),
    ('M92', JOB, 'backup switched off holds uploads',
     'if (!await _settings.flag(SettingKeys.backupOn)) return Hold.off;', ''),
    ('M93', BACKLOG, 'switched off is not called paused',
     'Hold.off => const BacklogResult(', 'Hold.charger => const BacklogResult('),
    ('M94', APPDB, 'what was sent is kept for the same account',
     "where: keepSent ? 'status != ?' : null,\n            whereArgs: keepSent ? <Object>[UploadStatus.done.index] : null,", 'where: null,'),
    ('M95', SETTINGS, 'another account forgets what was sent',
     'await _db.forgetServer(keepSent: same);', 'await _db.forgetServer(keepSent: true);'),
    ('M96', APP, 'the same key is the same account',
     ': !changed || oldKey == config.apiKey;', ': !changed;'),
    ('M97', APP, 'kept albums can prove the account',
     'if (!sameAccount && !named && kept.isNotEmpty) {', 'if (false) {'),
    ('M98', APP, 'mobile data is read for the card',
     'offWifi = wifiOnly && await media.isMetered();', 'offWifi = false;'),
    ('M99', APP, 'Back up now on mobile data is queued for Wi-Fi',
     'if (await PauseGate(settings, media).hold() == Hold.wifi) {', 'if (false) {'),
    ('M100', APP, 'the network choice asks for the run state',
     'if (await media.backlogState() != BacklogState.idle) {\n      // The network', 'if (backlog != BacklogState.idle) {\n      // The network'),
    ('M101', CONTROLLER, 'a busy run is said',
     'if (report == null && (await store.albums()).isNotEmpty) {', 'if (false) {'),
    ('M102', BACKLOGMAIN, 'a broken run names no side',
     "'Something went wrong',", "'Backup stopped',"),
    ('M103', SETTINGSPAGE, 'picked photos are not On',
     "MediaPermission.limited =>\n                  'Only the photos you picked are checked. Tap to change.',", "MediaPermission.limited => 'On',"),
    ('M104', SETTINGSPAGE, 'a refusal opens no settings',
     'if (await media.permissionStatus() == MediaPermission.permanentlyDenied) {', 'if (await media.requestPermission() == MediaPermission.permanentlyDenied) {'),
    ('M105', KEPTPAGE, 'aged out photos are not called lost',
     'view.agedOut\n', 'false\n'),
    ('M106', KEPTPAGE, 'Check now answers',
     '..showSnackBar(SnackBar(content: Text(said)));', ';'),
    ('M107', VIEWER, 'a zoomed photo holds the page',
     'physics: _zoomed ? const NeverScrollableScrollPhysics() : null,', 'physics: null,'),
    ('M108', VIEWER, 'an answered request is not an unreachable server',
     "PreviewRefused(:final status) =>\n    'Your server sent", "PreviewRefused(:final status) when status < 0 =>\n    'Your server sent"),
    ('M109', ALBUMSPAGE, 'refresh reads the people again',
     'if (widget.keep.loads == _loads) return;', 'return;'),
    ('M110', ALBUMPAGE, 'what keeping adds is worked out again',
     '          _detail = null;\n        });\n        await _load();', '        });'),
    ('M111', SCRUBBER, 'the scrubber is named',
     "label: 'Timeline position',", "label: '',"),
    ('M112', TIMELINE, 'a day is a heading',
     'header: true,', 'header: false,'),
    ('M113', HELP, 'the details can be hidden again',
     "classList.toggle('hidden')", "classList.remove('hidden')"),
    ('M114', BACKUPPAGE, 'the new only choice names videos',
     "'New photos and videos only',", "'New photos only',"),
    ('R01', STATUS, 'waiting for Wi-Fi needs something to send',
     'f.sendable && left > f.failed', 'left > f.failed'),
    ('R02', CONTROLLER, 'age explains a question only when every held item is old',
     'return old.containsAll(album.held);', 'return true;'),
]


def _job_for(proc):
    """A Windows job holding the process: ending the job ends every descendant, even an orphaned one."""
    if sys.platform != "win32":
        return None
    import ctypes
    from ctypes import wintypes

    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.CreateJobObjectW.restype = wintypes.HANDLE
    kernel.AssignProcessToJobObject.argtypes = [wintypes.HANDLE, wintypes.HANDLE]
    kernel.TerminateJobObject.argtypes = [wintypes.HANDLE, wintypes.UINT]
    kernel.CloseHandle.argtypes = [wintypes.HANDLE]
    job = kernel.CreateJobObjectW(None, None)
    if not job or not kernel.AssignProcessToJobObject(job, int(proc._handle)):
        raise OSError(ctypes.get_last_error(), "could not put the test run in a job object")
    return kernel, job


def run_suite(flutter, timeout):
    started = time.time()
    # Output goes to a file, not a pipe: a surviving flutter_tester holding a pipe kept the pass from returning.
    with tempfile.TemporaryFile() as log:
        proc = subprocess.Popen([flutter, "test", "--no-pub", "test"], cwd=ROOT, stdout=log, stderr=subprocess.STDOUT,
                                start_new_session=sys.platform != "win32")
        job = _job_for(proc)
        try:
            code = proc.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            # A mutant can make a test loop for ever, so the whole tree is ended.
            if job:
                job[0].TerminateJobObject(job[1], 1)
            else:
                os.killpg(proc.pid, signal.SIGKILL)
            proc.wait(timeout=30)
            return 124, "timed out after %d s" % timeout, time.time() - started
        finally:
            if job:
                job[0].CloseHandle(job[1])
        log.seek(0)
        output = log.read().decode("utf-8", errors="replace")
    return code, output, time.time() - started


def failing_tests(output):
    lines = [ln.strip() for ln in output.splitlines() if "[E]" in ln or ln.strip().startswith("Some tests failed")]
    return lines[:3]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", default="")
    ap.add_argument("--out", default="docs/test-runs/mutation.json")
    ap.add_argument("--flutter", default="C:/Tools/flutter/bin/flutter.bat")
    ap.add_argument("--timeout", type=int, default=120)
    ap.add_argument("--append", action="store_true", help="keep the results already in --out and replace or add the mutants run now (a long pass in chunks)")
    a = ap.parse_args()
    wanted = set(filter(None, a.only.split(",")))
    out = ROOT / a.out
    out.parent.mkdir(parents=True, exist_ok=True)
    code, text, secs = run_suite(a.flutter, a.timeout)
    print("baseline: exit %d in %.0f s" % (code, secs), flush=True)
    if code != 0:
        print(text[-2000:])
        return 2
    results = []
    if a.append and out.exists():
        results = [r for r in json.loads(out.read_text(encoding="utf-8")).get("mutants", []) if r["id"] not in wanted]
    for mid, rel, what, old, new in MUTANTS:
        if wanted and mid not in wanted:
            continue
        path = ROOT / rel
        original = path.read_text(encoding="utf-8")
        count = original.count(old)
        if count != 1:
            results.append({"id": mid, "file": rel, "guard": what, "status": "INVALID", "matches": count})
            print(mid, "INVALID pattern, found %d times" % count, flush=True)
            continue
        try:
            path.write_text(original.replace(old, new, 1), encoding="utf-8", newline="")
            code, text, secs = run_suite(a.flutter, a.timeout)
        finally:
            path.write_text(original, encoding="utf-8", newline="")
        status = "caught" if code != 0 else "SURVIVED"
        entry = {"id": mid, "file": rel, "guard": what, "status": status, "seconds": round(secs)}
        if code != 0:
            entry["first_failures"] = failing_tests(text)
        results.append(entry)
        print(mid, status, "(%s)" % what, flush=True)
        out.write_text(json.dumps({"mutants": results}, indent=2), encoding="utf-8")
    order = {m[0]: i for i, m in enumerate(MUTANTS)}
    results.sort(key=lambda r: order.get(r["id"], 999))
    caught = sum(1 for r in results if r["status"] == "caught")
    summary = {
        "mutants": results,
        "total": len(results),
        "caught": caught,
        "survived": [r["id"] for r in results if r["status"] == "SURVIVED"],
        "invalid": [r["id"] for r in results if r["status"] == "INVALID"],
    }
    out.write_text(json.dumps(summary, indent=2), encoding="utf-8")
    print("caught %d of %d" % (caught, len(results)))
    return 0 if caught == len(results) else 1


if __name__ == "__main__":
    sys.exit(main())
