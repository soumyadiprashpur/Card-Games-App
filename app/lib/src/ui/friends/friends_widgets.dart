/// Widgets shared by the hub and the lobby: the connection status line and
/// the cream message banner.
library;

import 'package:material_ui/material_ui.dart';

import '../../online/room_socket.dart';
import '../theme.dart';

/// Connected / problem colours for status dots (always paired with text).
const onlineGreen = Color(0xFF7CC37F);
const warnAmber = Color(0xFFF2B54A);
const offGrey = Color(0xFFB0A090);

/// Text and dot colour for a connection status (never colour alone).
(String, Color) connectionText(ConnectionStatus s) => switch (s) {
  ConnectionStatus.online => ('Online', onlineGreen),
  ConnectionStatus.connecting => ('Connecting…', warnAmber),
  ConnectionStatus.reconnecting => (
    "Can't reach the game server. Check your internet.",
    warnAmber,
  ),
  ConnectionStatus.upgradeRequired => (
    'Update the app to play online.',
    offGrey,
  ),
  ConnectionStatus.authFailed => ('Sign-in problem. Try again.', offGrey),
  ConnectionStatus.replaced => (
    'You opened this game on another device.',
    offGrey,
  ),
  ConnectionStatus.idle ||
  ConnectionStatus.stopped => ('Not connected', offGrey),
};

/// A dot. Hollow for "not connected", so it differs by shape, not only by
/// colour.
class StatusDot extends StatelessWidget {
  const StatusDot({super.key, required this.color, this.filled = true});
  final Color color;
  final bool filled;

  @override
  Widget build(BuildContext context) => Container(
    width: 10,
    height: 10,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: filled ? color : null,
      border: Border.all(color: color, width: 2),
    ),
  );
}

/// "● Online" / "Can't reach the game server…" [Retry].
class ConnectionLine extends StatelessWidget {
  const ConnectionLine({
    super.key,
    required this.status,
    this.onRetry,
    this.text,
  });
  final ConnectionStatus status;

  /// Replaces the status's own text (e.g. "Reconnecting… attempt 3 ·
  /// retrying in 4 s").
  final String? text;

  /// Shown as a Retry button when the connection is down.
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final (statusText, color) = connectionText(status);
    final text = this.text ?? statusText;
    final down =
        status != ConnectionStatus.online &&
        status != ConnectionStatus.connecting &&
        status != ConnectionStatus.upgradeRequired;
    return Semantics(
      liveRegion: true,
      container: true,
      child: Row(
        children: [
          StatusDot(color: color, filled: status == ConnectionStatus.online),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              key: const ValueKey('connection-text'),
              style: const TextStyle(fontSize: 14, color: Royal.textSoft),
            ),
          ),
          if (down && onRetry != null)
            TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}

/// A cream banner with a message (errors, "you were removed", …).
class NoticeBanner extends StatelessWidget {
  const NoticeBanner({super.key, required this.text, this.onClose});
  final String text;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    container: true,
    child: Container(
      key: const ValueKey('notice-banner'),
      padding: const EdgeInsets.only(left: 14),
      decoration: BoxDecoration(
        color: Royal.cream,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Royal.trim, width: 1.5),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_outline, color: Royal.velvetDark, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                text,
                style: const TextStyle(
                  color: Royal.velvetDark,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          if (onClose != null)
            IconButton(
              tooltip: 'Dismiss',
              icon: const Icon(Icons.close, color: Royal.velvetDark),
              onPressed: onClose,
            )
          else
            const SizedBox(width: 14),
        ],
      ),
    ),
  );
}

/// Inline error text under a field (read out when it appears).
class InlineError extends StatelessWidget {
  const InlineError(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 1),
          child: Icon(Icons.error_outline, size: 18, color: Royal.cream),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            key: const ValueKey('inline-error'),
            style: const TextStyle(
              color: Royal.cream,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );
}
