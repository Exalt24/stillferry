import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// A release build keeps only the libraries `main.dart` reaches. A background entry point in any
/// other library is found by name at run time, fails, and no unit test of its logic notices.
void main() {
  test('every vm:entry-point library is reachable from main.dart', () {
    final directive = RegExp(
      r'''^(?:import|export)\s+['"]([^'"]+)['"]''',
      multiLine: true,
    );
    final reached = <String>{};
    final todo = <String>[p.normalize('lib/main.dart')];
    while (todo.isNotEmpty) {
      final path = todo.removeLast();
      if (!reached.add(path)) continue;
      for (final m in directive.allMatches(File(path).readAsStringSync())) {
        final uri = m.group(1)!;
        if (uri.startsWith('package:stillferry/')) {
          todo.add(p.normalize('lib/${uri.substring(19)}'));
        } else if (!uri.contains(':')) {
          todo.add(p.normalize(p.join(p.dirname(path), uri)));
        }
      }
    }
    final entryLibraries = <String>[
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.dart') &&
            f.readAsStringSync().contains("@pragma('vm:entry-point')"))
          p.normalize(f.path),
    ];
    expect(entryLibraries, isNotEmpty);
    expect(entryLibraries.where((l) => !reached.contains(l)), isEmpty);
  });
}
