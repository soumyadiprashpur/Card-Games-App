/// Small shared pieces of the "Play with friends" screens: the room code
/// format, the invite text, and app-level state the screens share (the room
/// Home can rejoin, a message to show on the hub after leaving a room).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../online/online_providers.dart';

/// "482913" → "482 913" (grouped 3+3 for reading aloud). Other input is
/// returned unchanged.
String formatRoomCode(String code) {
  final c = code.replaceAll(RegExp(r'\s'), '');
  if (!RegExp(r'^[0-9]{6}$').hasMatch(c)) return code;
  return '${c.substring(0, 3)} ${c.substring(3)}';
}

/// The code read digit by digit by screen readers: "4 8 2, 9 1 3".
String spokenRoomCode(String code) {
  final c = code.replaceAll(RegExp(r'\s'), '');
  if (c.length != 6) return code;
  return '${c.substring(0, 3).split('').join(' ')}, '
      '${c.substring(3).split('').join(' ')}';
}

/// Base of the invite link (`<base>/482913`). Null until the App Links
/// domain exists (docs/friends/app.md §5.1); the share text then explains
/// how to join with the code instead.
const String? inviteLinkBase = null;

/// The share-sheet text for room [code] (docs/friends/app.md §5.2).
String inviteText(String code, {String? linkBase = inviteLinkBase}) {
  final plain = code.replaceAll(RegExp(r'\s'), '');
  final lines = <String>[
    'Join my 29 card game! \u{1F0CF}',
    'Room code: ${formatRoomCode(plain)}',
    if (linkBase != null) ...[
      'Tap to join: $linkBase/$plain',
      "(Don't have the app? The link shows where to get it.)",
    ] else
      'Open the 29 app, tap "Play with friends", then enter the code.',
  ];
  return lines.join('\n');
}

const inviteSubject = 'Join my 29 game';

/// Opens the system share sheet. Tests override it to capture the text.
typedef InviteSharer = Future<void> Function(String text, String subject);

final inviteSharerProvider = Provider<InviteSharer>(
  (ref) => (text, subject) async {
    await SharePlus.instance.share(ShareParams(text: text, subject: subject));
  },
);

/// The room Home offers to rejoin ("Rejoin room 482 913"), or null. Starts
/// from the room saved on disk at launch; the room screens keep it current.
class RejoinCode extends Notifier<String?> {
  @override
  String? build() => ref.read(initialActiveRoomProvider)?.roomCode;

  void set(String? code) {
    if (state != code) state = code;
  }
}

final rejoinCodeProvider = NotifierProvider<RejoinCode, String?>(
  RejoinCode.new,
);

/// A message for the hub after the app left a room (kicked, room closed,
/// opened on another device, …). The hub shows it until dismissed.
class FriendsNotice extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? text) => state = text;
}

final friendsNoticeProvider = NotifierProvider<FriendsNotice, String?>(
  FriendsNotice.new,
);
