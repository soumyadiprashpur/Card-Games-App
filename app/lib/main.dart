import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'src/app.dart';
import 'src/game/providers.dart';
import 'src/persistence/local_store.dart';

/// Runs [load]; if it fails for any reason, logs it and returns [fallback]
/// so a damaged file can never stop the app from starting.
Future<T> _orDefault<T>(
  String what,
  Future<T> Function() load,
  T fallback,
) async {
  try {
    return await load();
  } catch (e, st) {
    debugPrint('Could not load $what: $e\n$st');
    return fallback;
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Everything is local: no login and no network needed.
  final LocalStore store = await _orDefault<LocalStore>(
    'the app folder',
    () async => FileLocalStore(await getApplicationSupportDirectory()),
    // Without a folder the app still works; nothing is kept between runs.
    MemoryLocalStore(),
  );
  final match = await _orDefault('the saved match', store.loadMatch, null);
  final stats = await _orDefault('stats', store.loadStats, const LocalStats());
  final settings = await _orDefault(
    'settings',
    store.loadSettings,
    const AppSettings(),
  );
  runApp(
    ProviderScope(
      overrides: [
        localStoreProvider.overrideWithValue(store),
        initialMatchProvider.overrideWithValue(match),
        initialStatsProvider.overrideWithValue(stats),
        initialSettingsProvider.overrideWithValue(settings),
      ],
      child: const TwentyNineApp(),
    ),
  );
}
