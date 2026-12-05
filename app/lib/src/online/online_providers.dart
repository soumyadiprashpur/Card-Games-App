/// Riverpod wiring for online play: server address, app version, the local
/// online store, the guest identity, the token source and the socket
/// factory. Tests override [roomSocketFactoryProvider] (fast backoff) and
/// [onlineServerUrlProvider] (an in-process server).
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'online_store.dart';
import 'protocol.dart' show supportedGames;
import 'room_socket.dart';

/// `SERVER_URL` from `--dart-define`, else the Android emulator's alias for
/// a server running on this PC (`STORE=memory AUTH_MODE=dev PORT=8080`).
const String defaultServerUrl = String.fromEnvironment(
  'SERVER_URL',
  defaultValue: 'ws://10.0.2.2:8080/ws',
);

final onlineServerUrlProvider = Provider<Uri>(
  (ref) => Uri.parse(defaultServerUrl),
);

/// Sent in `hello`; the server answers `upgrade_required` below its minimum.
final onlineAppVersionProvider = Provider<String>((ref) => '1.0.0+1');

/// Overridden in `main()` with `FileOnlineStore(<app docs>/online)`, and in
/// tests with a [MemoryOnlineStore].
final onlineStoreProvider = Provider<OnlineStore>(
  (ref) => throw UnimplementedError('onlineStoreProvider must be overridden'),
);

/// The active room found on disk at start-up (loaded like the offline
/// match), so the router can open the lobby / table directly.
final initialActiveRoomProvider = Provider<ActiveRoom?>((ref) => null);

/// The guest identity: loaded from the store, created (and saved) on first
/// use. The display name stays null until [IdentityController.setDisplayName].
class IdentityController extends AsyncNotifier<OnlineIdentity> {
  @override
  Future<OnlineIdentity> build() async {
    final store = ref.read(onlineStoreProvider);
    final saved = await store.loadIdentity();
    if (saved != null) return saved;
    final fresh = OnlineIdentity.generate();
    try {
      await store.saveIdentity(fresh);
    } on Object {
      // Still usable for this session; saved again with the name.
    }
    return fresh;
  }

  /// Validates, saves and applies [name]. Returns the problem text, or null.
  Future<String?> setDisplayName(String name) async {
    final problem = validateDisplayName(name);
    if (problem != null) return problem;
    final current = await future;
    final next = current.withName(name.trim());
    try {
      await ref.read(onlineStoreProvider).saveIdentity(next);
    } on Object {
      return 'Could not save your name. Try again.';
    }
    state = AsyncData(next);
    return null;
  }
}

final identityProvider =
    AsyncNotifierProvider<IdentityController, OnlineIdentity>(
      IdentityController.new,
    );

/// `dev:<uid>` today; a Firebase ID-token source with M4.
final tokenSourceProvider = Provider<TokenSource>(
  (ref) =>
      DevTokenSource(() async => (await ref.read(identityProvider.future)).uid),
);

/// Builds the one [RoomSocket] (owned by `OnlineRoomController`). [resume]
/// tells each reconnect `hello` which room to resume.
typedef RoomSocketFactory = RoomSocket Function(ResumeInfo Function() resume);

final roomSocketFactoryProvider = Provider<RoomSocketFactory>((ref) {
  final url = ref.watch(onlineServerUrlProvider);
  final tokens = ref.watch(tokenSourceProvider);
  final version = ref.watch(onlineAppVersionProvider);
  return (resume) => RoomSocket(
    url: url,
    tokens: tokens,
    appVersion: version,
    displayName: () => _nameFor(ref),
    resume: resume,
    games: supportedGames,
  );
});

String _nameFor(Ref ref) {
  final id = ref.read(identityProvider).value;
  if (id == null) return '';
  return id.displayName ?? suggestedDisplayName(id.uid);
}

/// Loads the online records for `main()` overrides (never throws).
Future<ActiveRoom?> loadInitialActiveRoom(OnlineStore store) async {
  try {
    return await store.loadActiveRoom();
  } on Object {
    return null;
  }
}
