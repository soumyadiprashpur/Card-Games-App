/// Every timer and limit of the server (server.md §5.1, §8.2, §3.2), with
/// production defaults. Tests build a [ServerConfig] with their own values;
/// `bin/server.dart` (S2) uses [ServerConfig.fromEnv].
library;

enum StoreKind { memory, sqlite }

enum AuthMode { dev, firebase }

class ServerConfig {
  const ServerConfig({
    this.port = 8080,
    this.store = StoreKind.memory,
    this.sqlitePath = 'cardgame.db',
    this.authMode = AuthMode.dev,
    this.firebaseProjectId,
    this.minAppVersion = '0.0.0',
    this.protocolVersion = 1,
    // Timers (server.md §5.1).
    this.turnTimeout = const Duration(seconds: 30),
    this.trumpTurnTimeout = const Duration(seconds: 45),
    this.disconnectGrace = const Duration(seconds: 60),
    this.awayAfterTimeouts = 2,
    this.botDelay = const Duration(milliseconds: 700),
    this.botJitter = const Duration(milliseconds: 300),
    this.trickHold = const Duration(milliseconds: 1200),
    this.revealPause = const Duration(milliseconds: 1200),
    this.handPause = const Duration(seconds: 15),
    this.pokerHandPause = const Duration(seconds: 6),
    this.roomIdleClose = const Duration(minutes: 15),
    this.postMatchIdleClose = const Duration(minutes: 15),
    this.roomMaxAge = const Duration(hours: 12),
    this.closedRetention = const Duration(hours: 24),
    this.hostDisconnectMigration = const Duration(seconds: 60),
    this.sweepInterval = const Duration(seconds: 60),
    this.helloDeadline = const Duration(seconds: 10),
    this.idleSocketClose = const Duration(minutes: 5),
    this.pingTimeout = const Duration(seconds: 30),
    this.botBudget = const Duration(seconds: 3),
    // Limits (server.md §3.3, §6, §8).
    this.maxOpenRooms = 200,
    this.createsPerUidPerHour = 5,
    this.dedupePerSeat = 32,
    this.rejectedCacheSize = 64,
    this.maxEventsPerState = 20,
    this.commitAttempts = 3,
    this.codeAttempts = 50,
    this.maxFrameBytes = 8 * 1024,
    this.maxJsonDepth = 8,
    this.nameMinLength = 2,
    this.nameMaxLength = 16,
  });

  final int port;
  final StoreKind store;
  final String sqlitePath;
  final AuthMode authMode;
  final String? firebaseProjectId;

  /// Clients with a lower `appVersion` get `upgrade_required`.
  final String minAppVersion;
  final int protocolVersion;

  /// Human on turn (auction, doubling, play). S3.
  final Duration turnTimeout;

  /// Human choosing trump. S3.
  final Duration trumpTurnTimeout;

  /// After a disconnect, the seat goes to the bot. S3.
  final Duration disconnectGrace;

  /// Timeouts in a row before a seat is marked away. S3.
  final int awayAfterTimeouts;

  /// Bot pacing: [botDelay] plus 0..[botJitter] (random).
  final Duration botDelay;
  final Duration botJitter;

  /// Extra wait before the next bot move after a trick completes.
  final Duration trickHold;

  /// Extra wait before the next bot move after trump is revealed.
  final Duration revealPause;

  /// Maximum hand-end pause (ends early when every connected human acks).
  final Duration handPause;

  /// Poker: the pause after each hand (results on screen); ends early when
  /// every connected human sends `handAck`.
  final Duration pokerHandPause;

  /// Close when no seated human is connected for this long. S3.
  final Duration roomIdleClose;

  /// Close a post-match lobby idle for this long. S3.
  final Duration postMatchIdleClose;

  /// Close rooms older than this. S3.
  final Duration roomMaxAge;

  /// How long a closed room stays in the store before purge.
  final Duration closedRetention;

  /// Host disconnected in the lobby this long → host migrates. S3.
  final Duration hostDisconnectMigration;

  /// Registry sweep period. S3.
  final Duration sweepInterval;

  /// Transport limits. S2.
  final Duration helloDeadline;
  final Duration idleSocketClose;
  final Duration pingTimeout;

  /// Bot decision budget (isolate pool, later).
  final Duration botBudget;

  /// `server_full` beyond this many open rooms.
  final int maxOpenRooms;

  /// Rate limit on createRoom. S2 (rate limiter).
  final int createsPerUidPerHour;

  /// Accepted action ids remembered per seat.
  final int dedupePerSeat;

  /// Rejected results remembered (in memory only) per room.
  final int rejectedCacheSize;

  final int maxEventsPerState;

  /// Store commit attempts on a transient failure before
  /// `storage_unavailable`.
  final int commitAttempts;

  /// Attempts to find a free 6-digit room code.
  final int codeAttempts;

  final int maxFrameBytes;
  final int maxJsonDepth;
  final int nameMinLength;
  final int nameMaxLength;

  /// Turn timeout for [phaseName] (`trumpSelect` gets the longer one).
  Duration turnTimeoutFor(String phaseName) =>
      phaseName == 'trumpSelect' ? trumpTurnTimeout : turnTimeout;

  /// Reads `PORT`, `STORE`, `SQLITE_PATH`, `AUTH_MODE`,
  /// `FIREBASE_PROJECT_ID`, `MIN_APP_VERSION`, and optional `*_MS` timer
  /// overrides (`TURN_TIMEOUT_MS`, `TRUMP_TURN_TIMEOUT_MS`,
  /// `DISCONNECT_GRACE_MS`, `BOT_DELAY_MS`, `BOT_JITTER_MS`,
  /// `TRICK_HOLD_MS`, `REVEAL_PAUSE_MS`, `HAND_PAUSE_MS`,
  /// `POKER_HAND_PAUSE_MS`,
  /// `ROOM_IDLE_CLOSE_MS`), plus `MAX_OPEN_ROOMS`.
  factory ServerConfig.fromEnv(Map<String, String> env) {
    const d = ServerConfig();
    int intOr(String k, int def) {
      final v = env[k];
      if (v == null || v.isEmpty) return def;
      return int.tryParse(v) ?? (throw FormatException('Bad $k: $v'));
    }

    Duration ms(String k, Duration def) =>
        Duration(milliseconds: intOr(k, def.inMilliseconds));
    final store = switch (env['STORE'] ?? 'memory') {
      'memory' => StoreKind.memory,
      'sqlite' => StoreKind.sqlite,
      final v => throw FormatException('Bad STORE: $v'),
    };
    final auth = switch (env['AUTH_MODE'] ?? 'dev') {
      'dev' => AuthMode.dev,
      'firebase' => AuthMode.firebase,
      final v => throw FormatException('Bad AUTH_MODE: $v'),
    };
    return ServerConfig(
      port: intOr('PORT', d.port),
      store: store,
      sqlitePath: env['SQLITE_PATH'] ?? d.sqlitePath,
      authMode: auth,
      firebaseProjectId: env['FIREBASE_PROJECT_ID'],
      minAppVersion: env['MIN_APP_VERSION'] ?? d.minAppVersion,
      turnTimeout: ms('TURN_TIMEOUT_MS', d.turnTimeout),
      trumpTurnTimeout: ms('TRUMP_TURN_TIMEOUT_MS', d.trumpTurnTimeout),
      disconnectGrace: ms('DISCONNECT_GRACE_MS', d.disconnectGrace),
      botDelay: ms('BOT_DELAY_MS', d.botDelay),
      botJitter: ms('BOT_JITTER_MS', d.botJitter),
      trickHold: ms('TRICK_HOLD_MS', d.trickHold),
      revealPause: ms('REVEAL_PAUSE_MS', d.revealPause),
      handPause: ms('HAND_PAUSE_MS', d.handPause),
      pokerHandPause: ms('POKER_HAND_PAUSE_MS', d.pokerHandPause),
      roomIdleClose: ms('ROOM_IDLE_CLOSE_MS', d.roomIdleClose),
      maxOpenRooms: intOr('MAX_OPEN_ROOMS', d.maxOpenRooms),
    );
  }

  /// A config for fast deterministic tests: no jitter, short pacing.
  static const ServerConfig test = ServerConfig(
    botDelay: Duration(milliseconds: 10),
    botJitter: Duration.zero,
    trickHold: Duration(milliseconds: 5),
    revealPause: Duration(milliseconds: 5),
    handPause: Duration(milliseconds: 100),
    pokerHandPause: Duration(milliseconds: 100),
  );
}
