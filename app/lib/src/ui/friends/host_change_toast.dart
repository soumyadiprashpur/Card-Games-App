/// "Rahul left. Priya is now the host." as a toast, in the lobby and on the
/// online table (app.md §2.3).
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../online/online_room_controller.dart';

/// How long the host-change toast stays up.
const hostChangeToastDuration = Duration(seconds: 4);

/// Shows [OnlineRoomState.hostChange] as a SnackBar whenever it is set
/// (also if it was already set when this mounts), then clears it with
/// `clearHostChange()` so it shows once.
class HostChangeToast extends ConsumerStatefulWidget {
  const HostChangeToast({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<HostChangeToast> createState() => _HostChangeToastState();
}

class _HostChangeToastState extends ConsumerState<HostChangeToast> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _show(ref.read(onlineRoomProvider).hostChange),
    );
  }

  void _show(HostChange? change) {
    if (change == null || !mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const ValueKey('host-change'),
          content: Text(change.message),
          duration: hostChangeToastDuration,
        ),
      );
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
    return widget.child;
  }
}
