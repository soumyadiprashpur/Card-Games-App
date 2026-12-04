/// The 6-digit room code field: six boxes (3 + 3) over one real text field,
/// so the numeric keyboard, paste ("482 913" or "482913") and screen readers
/// all work. It calls [onComplete] once all six digits are in.
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Keeps digits only, at most six (so a pasted "482 913" becomes "482913").
class _DigitsOnly extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var digits = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length > 6) digits = digits.substring(0, 6);
    return TextEditingValue(
      text: digits,
      selection: TextSelection.collapsed(offset: digits.length),
    );
  }
}

class CodeEntry extends StatefulWidget {
  const CodeEntry({
    super.key,
    required this.controller,
    required this.onComplete,
    this.enabled = true,
    this.hasError = false,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final ValueChanged<String> onComplete;
  final bool enabled;
  final bool hasError;
  final bool autofocus;

  @override
  State<CodeEntry> createState() => _CodeEntryState();
}

class _CodeEntryState extends State<CodeEntry> {
  final _focus = FocusNode();
  String _last = '';

  @override
  void initState() {
    super.initState();
    _last = widget.controller.text;
    widget.controller.addListener(_changed);
    _focus.addListener(_refresh);
  }

  @override
  void didUpdateWidget(CodeEntry old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    _focus.dispose();
    super.dispose();
  }

  void _refresh() => setState(() {});

  void _changed() {
    final text = widget.controller.text;
    if (text == _last) return;
    _last = text;
    setState(() {});
    if (text.length == 6 && widget.enabled) widget.onComplete(text);
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.controller.text;
    return LayoutBuilder(
      builder: (context, c) {
        // 6 boxes, 5 gaps of 6 and one extra 10 between the groups.
        const gap = 6.0, groupGap = 16.0;
        final avail = c.maxWidth.isFinite ? c.maxWidth : 340;
        final box = ((avail - 4 * gap - groupGap) / 6).clamp(36.0, 48.0);
        final boxes = <Widget>[];
        for (var i = 0; i < 6; i++) {
          if (i > 0) boxes.add(SizedBox(width: i == 3 ? groupGap : gap));
          final filled = i < text.length;
          final current =
              _focus.hasFocus &&
              (i == text.length || (i == 5 && text.length == 6));
          boxes.add(
            Container(
              width: box,
              height: 56,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Royal.velvetDark,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: widget.hasError
                      ? Royal.cream
                      : current
                      ? Royal.gold
                      : Royal.trim,
                  width: current || widget.hasError ? 2.5 : 1.5,
                ),
              ),
              child: Text(
                filled ? text[i] : '',
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ),
          );
        }
        return SizedBox(
          height: 56,
          child: Stack(
            alignment: Alignment.center,
            children: [
              ExcludeSemantics(
                child: Row(mainAxisSize: MainAxisSize.min, children: boxes),
              ),
              // The real field: invisible text, full size, so a tap focuses
              // it and a long-press offers Paste.
              Positioned.fill(
                child: TextField(
                  key: const ValueKey('code-field'),
                  controller: widget.controller,
                  focusNode: _focus,
                  enabled: widget.enabled,
                  autofocus: widget.autofocus,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.go,
                  inputFormatters: [_DigitsOnly()],
                  showCursor: false,
                  enableInteractiveSelection: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: const TextStyle(
                    color: Colors.transparent,
                    fontSize: 1,
                  ),
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    counterText: '',
                    contentPadding: EdgeInsets.zero,
                    labelText: 'Room code, 6 digits',
                    labelStyle: TextStyle(
                      color: Colors.transparent,
                      fontSize: 1,
                    ),
                    floatingLabelBehavior: FloatingLabelBehavior.never,
                  ),
                  onSubmitted: (v) {
                    if (v.length == 6) widget.onComplete(v);
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
