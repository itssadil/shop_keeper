import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Listens for a physical (USB / Bluetooth "keyboard wedge") barcode
/// scanner while [child] is shown, and reports each scanned code.
///
/// Such scanners type the code very fast and press Enter. Keys are
/// collected while they arrive less than [maxGap] apart; Enter after at
/// least [minLength] characters is a scan. Slower, human typing never
/// builds up a code. While a text field has focus the keys go to that
/// field instead (the field handles Enter itself, e.g. the search bar).
class PosScannerListener extends StatefulWidget {
  const PosScannerListener({
    super.key,
    required this.onScan,
    required this.child,
    this.maxGap = const Duration(milliseconds: 100),
    this.minLength = 3,
  });

  final ValueChanged<String> onScan;
  final Widget child;
  final Duration maxGap;
  final int minLength;

  /// Test hook: the clock used to time keystrokes.
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  @override
  State<PosScannerListener> createState() => _PosScannerListenerState();
}

class _PosScannerListenerState extends State<PosScannerListener> {
  final StringBuffer _buffer = StringBuffer();
  DateTime? _last;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  static bool get _textFieldFocused {
    final BuildContext? focused = FocusManager.instance.primaryFocus?.context;
    return focused != null &&
        (focused.widget is EditableText ||
            focused.findAncestorWidgetOfExactType<EditableText>() != null);
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted || _textFieldFocused) return false;
    final DateTime now = PosScannerListener.clock();
    final DateTime? last = _last;
    if (last != null && now.difference(last) > widget.maxGap) {
      _buffer.clear();
    }
    _last = now;

    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      final String code = _buffer.toString().trim();
      _buffer.clear();
      if (code.length < widget.minLength) return false;
      widget.onScan(code);
      return true;
    }
    final String? ch = event.character;
    if (ch != null && ch.isNotEmpty && ch.codeUnitAt(0) >= 32) {
      _buffer.write(ch);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
