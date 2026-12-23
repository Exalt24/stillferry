import 'package:flutter/widgets.dart';
import 'package:stillferry_media/stillferry_media.dart';

import 'app_controller.dart';
import 'background/background.dart';
import 'config.dart';
import 'data/app_db.dart';
import 'ui/app.dart';

// The Kotlin side starts `backlogMain` by library name. Nothing else imports that library, so without
// this line a release build leaves it out and the run never starts.
export 'background/backlog.dart' show backlogMain;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initBackground();
  final db = await AppDb.open();
  final media = MediaStoreClient(onMainThread: BuildConfig.mediaOnMainThread);
  runApp(
    StillferryApp(
      controller: AppController(db: db, media: media),
      media: media,
    ),
  );
}
