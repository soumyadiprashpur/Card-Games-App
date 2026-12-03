import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'src/app.dart';
import 'src/game/providers.dart';
import 'src/persistence/local_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Everything is local: no login and no network needed.
  final store = FileLocalStore(await getApplicationSupportDirectory());
  final match = await store.loadMatch();
  final stats = await store.loadStats();
  final settings = await store.loadSettings();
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
