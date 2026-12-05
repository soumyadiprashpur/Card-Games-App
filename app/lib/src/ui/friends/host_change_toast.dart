/// "Rahul left. Priya is now the host." (app.md §2.3): a themed floating
/// toast in the lobby, and a themed banner in the online table's banner
/// slot (above the table, so it never covers the hand or the actions).
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../online/online_room_controller.dart';
import '../theme.dart';

/// How long the host-change toast / banner stays up.
const hostChangeToastDuration = Duration(seconds: 4);

/// Shows [OnlineRoomState.hostChange] whenever it is set (also if it was
/// already set when this mounts), then clears it with `clearHostChange()`
/// so it shows once.
///
/// [banner] false (the lobby): a themed floating SnackBar.
/// [banner] true (the table): the message is handed down through
/// [HostChangeNotice] for [hostChangeToastDuration]; `OnlineBannerSlot`
/// draws it as a banner above the table.
class HostChangeToast extends ConsumerStatefulWidget {
  const HostChangeToast({super.key, required this.child, this.banner = false});
  final Widget child;
  final bool banner;

  @override
  ConsumerState<HostChangeToast> createState() => _HostChangeToastState();
}

class _HostChangeToastState extends ConsumerState<HostChangeToast> {
  String? _message;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _show(ref.read(onlineRoomProvider).hostChange),
    );
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  void _show(HostChange? change) {
    if (change == null || !mounted) return;
    if (widget.banner) {
      _hide?.cancel();
      setState(() => _message = change.message);
      _hide = Timer(hostChangeToastDuration, () {
        if (mounted) setState(() => _message = null);
      });
    } else {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(hostChangeSnackBar(change.message));
    }
    // Not during a build: clear it right after.
    scheduleMicrotask(() {
      if (!mounted) return;
      if (identical(ref.read(onlineRoomProvider).hostChange, change)) {
        ref.read(onlineRoomProvider.notifier).clearHostChange();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      onlineRoomProvider.select((s) => s.hostChange),
      (_, now) => _show(now),
    );
    if (!widget.banner) return widget.child;
    return HostChangeNotice(message: _message, child: widget.child);
  }
}

/// The lobby's host-change toast: maroon with gold, floating.
SnackBar hostChangeSnackBar(String message) => SnackBar(
  key: const ValueKey('host-change'),
  behavior: SnackBarBehavior.floating,
  backgroundColor: Royal.velvetDark,
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(10),
    side: const BorderSide(color: Royal.trim),
  ),
  content: Row(
    children: [
      const Icon(Icons.workspace_premium, color: Royal.gold, size: 20),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
          message,
          style: const TextStyle(
            color: Royal.gold,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    ],
  ),
  duration: hostChangeToastDuration,
);

/// The host-change message currently on show on the table (or null).
class HostChangeNotice extends InheritedWidget {
  const HostChangeNotice({
    super.key,
    required this.message,
    required super.child,
  });
  final String? message;

  static String? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HostChangeNotice>()?.message;

  @override
  bool updateShouldNotify(HostChangeNotice old) => old.message != message;
}

/// The table's host-change banner: a maroon bar with gold text and a trim
/// line under it, in the banner slot above the table.
class HostChangeBanner extends StatelessWidget {
  const HostChangeBanner({super.key, required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    final short = MediaQuery.sizeOf(context).height < 320;
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        key: const ValueKey('host-change'),
        width: double.infinity,
        decoration: const BoxDecoration(
          color: Royal.velvetDark,
          border: Border(bottom: BorderSide(color: Royal.trim)),
        ),
        padding: EdgeInsets.fromLTRB(12, short ? 3 : 6, 12, short ? 3 : 6),
        child: Row(
          children: [
            const Icon(Icons.workspace_premium, color: Royal.gold, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                // Long names wrap on a narrow phone; a short landscape
                // screen is wide enough for two lines.
                maxLines: short ? 2 : 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Royal.gold,
                  fontWeight: FontWeight.w700,
                  fontSize: short ? 13 : 14,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
