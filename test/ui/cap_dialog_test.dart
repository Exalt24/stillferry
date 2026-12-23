import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stillferry/ui/cap_dialog.dart';

void main() {
  test('a typed limit is a whole number of MB above 0', () {
    expect(CapDialog.parseMegabytes(' 40 '), 40000000);
    for (final bad in ['', '0', '-3', '1.5', 'ten', '999999999999']) {
      expect(CapDialog.parseMegabytes(bad), isNull, reason: bad);
    }
  });

  testWidgets('the limit in force is the one marked', (tester) async {
    Future<void> show(int? current) async {
      await tester.pumpWidget(
        MaterialApp(
          home: CapDialog(key: UniqueKey(), current: current),
        ),
      );
    }

    Finder markedBeside(String label) => find.descendant(
      of: find.widgetWithText(SimpleDialogOption, label),
      matching: find.byIcon(Icons.radio_button_checked),
    );

    for (final c in <int?, String>{
      null: 'No limit',
      500000000: '500 MB',
      40000000: '40 MB',
    }.entries) {
      await show(c.key);
      expect(markedBeside(c.value), findsOneWidget, reason: c.value);
      expect(find.byIcon(Icons.radio_button_checked), findsOneWidget);
    }
  });

  Future<List<int?>> open(WidgetTester tester) async {
    final answers = <int?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => answers.add(
              await showDialog<int>(
                context: context,
                builder: (_) => const CapDialog(),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return answers;
  }

  testWidgets('a choice, no limit and a typed number answer in bytes', (
    tester,
  ) async {
    var answers = await open(tester);
    await tester.tap(find.text('2.0 GB'));
    await tester.pumpAndSettle();
    expect(answers, [2000000000]);

    answers = await open(tester);
    await tester.tap(find.text('No limit'));
    await tester.pumpAndSettle();
    expect(answers, [0]);

    answers = await open(tester);
    await tester.ensureVisible(find.byKey(const ValueKey<String>('cap-own')));
    await tester.tap(find.byKey(const ValueKey<String>('cap-own-use')));
    await tester.pumpAndSettle();
    expect(find.text('Enter a whole number of MB above 0'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey<String>('cap-own')), '30');
    await tester.tap(find.byKey(const ValueKey<String>('cap-own-use')));
    await tester.pumpAndSettle();
    expect(answers, [30000000]);
  });
}
