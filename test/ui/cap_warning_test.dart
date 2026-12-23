import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/ui/settings_page.dart';

void main() {
  test('the limit warning promises nothing that was not checked', () {
    expect(
      capWarning((files: 2, bytes: 200), unchecked: false, stays: 0),
      '2 items, 200 B, leave this phone. Your server had them when it was last checked.',
    );
    expect(
      capWarning((files: 1, bytes: 100), unchecked: true, stays: 3),
      '1 item, 100 B, leaves this phone. Your server could not be checked just now, '
      'so make sure it still has it. 3 items your server may not have stay.',
    );
  });
}
