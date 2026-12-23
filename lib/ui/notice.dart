import 'package:material_ui/material_ui.dart';

/// A sentence with at most one button under it, so the sentence keeps the whole width at any text
/// size. [live] has a screen reader say it when it changes; counts that tick are not live.
class Notice extends StatelessWidget {
  const Notice({
    super.key,
    required this.text,
    this.textKey,
    this.action,
    this.onAction,
    this.live = false,
  });

  final String text;
  final Key? textKey;
  final String? action;
  final VoidCallback? onAction;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label = action;
    return Material(
      color: colors.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Semantics(
              liveRegion: live,
              child: Text(
                text,
                key: textKey,
                style: TextStyle(color: colors.onTertiaryContainer),
              ),
            ),
            if (label == null)
              const SizedBox(height: 8)
            else
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(onPressed: onAction, child: Text(label)),
              ),
          ],
        ),
      ),
    );
  }
}
