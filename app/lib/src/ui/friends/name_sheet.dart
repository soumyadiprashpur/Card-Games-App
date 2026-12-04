/// The display-name sheet (docs/friends/app.md §1): asked the first time
/// the user opens "Play with friends", editable later from the hub.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../online/online_providers.dart';
import '../../online/online_store.dart';
import '../theme.dart';

/// Makes sure the player has a display name, asking for one if needed.
/// Returns true when a name is set.
Future<bool> ensureDisplayName(BuildContext context, WidgetRef ref) async {
  final OnlineIdentity id;
  try {
    id = await ref.read(identityProvider.future);
  } on Object {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not open your profile. Try again.'),
        ),
      );
    }
    return false;
  }
  if (id.displayName != null) return true;
  if (!context.mounted) return false;
  return showNameSheet(context, firstRun: true);
}

/// Shows the name sheet. Returns true if a name was saved.
Future<bool> showNameSheet(
  BuildContext context, {
  bool firstRun = false,
}) async {
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Royal.velvetDark,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      side: BorderSide(color: Royal.trim, width: 2),
    ),
    builder: (_) => NameSheet(firstRun: firstRun),
  );
  return saved ?? false;
}

class NameSheet extends ConsumerStatefulWidget {
  const NameSheet({super.key, this.firstRun = false});
  final bool firstRun;

  @override
  ConsumerState<NameSheet> createState() => _NameSheetState();
}

class _NameSheetState extends ConsumerState<NameSheet> {
  final _text = TextEditingController();
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final id = ref.read(identityProvider).value;
    if (id != null) {
      _text.text = id.displayName ?? suggestedDisplayName(id.uid);
      _text.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _text.text.length,
      );
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final problem = validateDisplayName(_text.text);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final err = await ref
        .read(identityProvider.notifier)
        .setDisplayName(_text.text);
    if (!mounted) return;
    if (err != null) {
      setState(() {
        _saving = false;
        _error = err;
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final insets = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: insets),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    widget.firstRun
                        ? 'What should friends call you?'
                        : 'Your name',
                    style: Royal.title(20),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('name-field'),
                    controller: _text,
                    autofocus: true,
                    maxLength: maxNameLength,
                    // Our own counter, rebuilt with the text, so what is
                    // read out always matches what is shown ("6/16", "10
                    // characters remaining").
                    buildCounter:
                        (
                          context, {
                          required currentLength,
                          required isFocused,
                          required maxLength,
                        }) => NameCounter(
                          controller: _text,
                          max: maxLength ?? maxNameLength,
                        ),
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _save(),
                    onChanged: (_) {
                      if (_error != null) setState(() => _error = null);
                    },
                    style: const TextStyle(fontSize: 18, color: Colors.white),
                    decoration: InputDecoration(
                      labelText: 'Display name',
                      errorText: _error,
                      errorMaxLines: 2,
                      helperText: 'Shown on the table to others.',
                      helperStyle: const TextStyle(color: Royal.textSoft),
                      border: const OutlineInputBorder(),
                      focusedBorder: const OutlineInputBorder(
                        borderSide: BorderSide(color: Royal.gold, width: 2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(widget.firstRun ? 'Continue' : 'Save'),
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

/// The longest display name the field accepts.
const maxNameLength = 16;

/// "6/16" under the name field, read out as "10 characters remaining". It
/// listens to [controller] itself, so it is never stale.
class NameCounter extends StatelessWidget {
  const NameCounter({super.key, required this.controller, required this.max});
  final TextEditingController controller;
  final int max;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller,
    builder: (context, value, _) {
      final n = value.text.characters.length;
      final left = (max - n).clamp(0, max);
      return Semantics(
        key: const ValueKey('name-counter'),
        container: true,
        label: left == 1
            ? '1 character remaining'
            : '$left characters remaining',
        excludeSemantics: true,
        child: Text(
          '$n/$max',
          style: const TextStyle(color: Royal.textSoft, fontSize: 12),
        ),
      );
    },
  );
}
