import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../game/game_controller.dart';
import 'offline_table_source.dart';
import 'table_model.dart';

export 'table_model.dart';

/// What the table on the current route draws. Defaults to the offline match
/// (`/table`); an online table route overrides it, together with
/// [matchCommandsProvider], in a nested `ProviderScope`:
///
/// ```dart
/// ProviderScope(
///   overrides: [
///     tableModelProvider.overrideWith((ref) => ...online model...),
///     matchCommandsProvider.overrideWith((ref) => ...online commands...),
///   ],
///   child: const TableScreen(),
/// )
/// ```
final tableModelProvider = Provider<TableModel>(
  (ref) => offlineTableModel(
    ref.watch(gameProvider),
    canSkip: ref.read(gameProvider.notifier).canSkip,
  ),
  dependencies: const [],
);

/// How the table on the current route acts (see [tableModelProvider]).
final matchCommandsProvider = Provider<MatchCommands>(
  (ref) => OfflineMatchCommands(
    () => ref.read(gameProvider.notifier),
    () => ref.read(gameProvider),
  ),
  dependencies: const [],
);
