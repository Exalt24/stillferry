import 'dart:convert';
import 'dart:io';

import 'package:integration_test/integration_test_driver.dart';

/// Writes whatever a test reports into `docs/test-runs/` under the name the test gives, so every number in the README comes
/// from a saved run file.
Future<void> main() async {
  await integrationDriver(
    responseDataCallback: (data) async {
      if (data == null) return;
      final name = (data['file'] as String?) ?? 'run.json';
      final out = File('docs/test-runs/$name');
      out.parent.createSync(recursive: true);
      out.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(data));
    },
  );
}
