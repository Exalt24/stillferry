import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/sizes.dart';

/// Asks for the most the kept files may take. Answers in bytes, 0 for no limit, null when dismissed.
class CapDialog extends StatefulWidget {
  const CapDialog({super.key, this.current});

  /// The limit in force, which the list marks. Null for none.
  final int? current;

  static const List<int> choices = <int>[
    500000000,
    1000000000,
    2000000000,
    5000000000,
    10000000000,
    20000000000,
    50000000000,
  ];

  /// A typed number of megabytes as bytes, or null when it is not a whole number above 0.
  static int? parseMegabytes(String text) {
    final n = int.tryParse(text.trim());
    return n == null || n <= 0 || n > 100000000 ? null : n * 1000000;
  }

  @override
  State<CapDialog> createState() => _CapDialogState();
}

class _CapDialogState extends State<CapDialog> {
  final TextEditingController _own = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _own.dispose();
    super.dispose();
  }

  void _useOwn() {
    final bytes = CapDialog.parseMegabytes(_own.text);
    if (bytes == null) {
      setState(() => _error = 'Enter a whole number of MB above 0');
    } else {
      Navigator.of(context).pop(bytes);
    }
  }

  Widget _choice(String label, int bytes) {
    final on = bytes == (widget.current ?? 0);
    return SimpleDialogOption(
      onPressed: () => Navigator.of(context).pop(bytes),
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Semantics(
        selected: on,
        child: ConstrainedBox(
          // Big enough to touch.
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: <Widget>[
              Expanded(child: Text(label)),
              if (on) const Icon(Icons.radio_button_checked, size: 20),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.current;
    return SimpleDialog(
      title: const Text('Storage limit'),
      children: <Widget>[
        const Padding(
          padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(
            'When kept files would take more than this, the newest that fit are kept.',
          ),
        ),
        _choice('No limit', 0),
        for (final bytes in CapDialog.choices)
          _choice(formatBytes(bytes), bytes),
        // A typed limit is not in the list above, so it gets its own marked line.
        if (current != null && !CapDialog.choices.contains(current))
          _choice(formatBytes(current), current),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
          child: TextField(
            key: const ValueKey<String>('cap-own'),
            controller: _own,
            keyboardType: TextInputType.number,
            inputFormatters: <TextInputFormatter>[
              FilteringTextInputFormatter.digitsOnly,
            ],
            onSubmitted: (_) => _useOwn(),
            decoration: InputDecoration(
              labelText: 'Other, in MB',
              errorText: _error,
              suffixIcon: IconButton(
                key: const ValueKey<String>('cap-own-use'),
                tooltip: 'Use this limit',
                icon: const Icon(Icons.check),
                onPressed: _useOwn,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
