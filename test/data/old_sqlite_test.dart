import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Android 10, the oldest supported, has SQLite 3.22. The tests here run on a newer one, so syntax it
/// does not know is refused by reading the source.
void main() {
  test('no SQL needs a newer SQLite than Android 10 has', () {
    final newer = RegExp(
      r'ON CONFLICT\s*\(|DO UPDATE|RETURNING\b|\bOVER\s*\(|NULLS (FIRST|LAST)|DROP COLUMN|\bIIF\s*\(',
    );
    final found = <String>[
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File && f.path.endsWith('.dart'))
          for (final line in f.readAsLinesSync())
            if (!line.trimLeft().startsWith('//') && newer.hasMatch(line))
              '${f.path}: ${line.trim()}',
    ];
    expect(found, isEmpty);
  });
}
