import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../game/providers.dart';
import '../persistence/local_store.dart';
import 'poker_saved_match.dart';

/// Storage for the offline poker match (its own file, apart from 29's).
///
/// [load] never throws for bad data: an unreadable record loads as `null`.
/// [save] may throw (for example when the disk is full).
abstract class PokerStore {
  Future<PokerSavedMatch?> load();
  Future<void> save(PokerSavedMatch match);
  Future<void> clear();
}

/// `poker.json` in [directory]. Each write goes to a temporary file that is
/// flushed and renamed over the old one; writes run one at a time.
class FilePokerStore implements PokerStore {
  FilePokerStore(this.directory);

  final Directory directory;
  static const fileName = 'poker.json';
  static int _tmpCounter = 0;
  Future<void> _queue = Future<void>.value();

  File get _file => File('${directory.path}${Platform.pathSeparator}$fileName');

  Future<T> _serial<T>(Future<T> Function() op) {
    final result = _queue.then((_) => op());
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  @override
  Future<PokerSavedMatch?> load() => _serial(() async {
    final f = _file;
    try {
      if (!await f.exists()) return null;
      final json = jsonDecode(utf8.decode(await f.readAsBytes()));
      return PokerSavedMatch.fromJson((json as Map).cast<String, Object?>());
    } on FileSystemException {
      return null;
    } catch (e) {
      debugPrint('Unreadable poker save, setting it aside: $e');
      try {
        final bad = File('${f.path}.bad');
        if (await bad.exists()) await bad.delete();
        await f.rename(bad.path);
      } on FileSystemException {
        // Best effort.
      }
      return null;
    }
  });

  @override
  Future<void> save(PokerSavedMatch match) => _serial(() async {
    await directory.create(recursive: true);
    final tmp = File('${_file.path}.$pid.${_tmpCounter++}.tmp');
    try {
      await tmp.writeAsString(jsonEncode(match.toJson()), flush: true);
      await tmp.rename(_file.path);
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } on FileSystemException {
        // The original error matters more.
      }
      rethrow;
    }
  });

  @override
  Future<void> clear() => _serial(() async {
    if (await _file.exists()) await _file.delete();
  });
}

/// In-memory store (no app folder, and tests). Keeps the JSON text so a
/// load is a real round trip.
class MemoryPokerStore implements PokerStore {
  MemoryPokerStore([PokerSavedMatch? initial])
    : _json = initial == null ? null : jsonEncode(initial.toJson());

  String? _json;
  int writes = 0;

  /// While true, [save] throws (tests of the error banner and Retry).
  bool failWrites = false;

  @override
  Future<PokerSavedMatch?> load() async => _json == null
      ? null
      : PokerSavedMatch.fromJson(
          (jsonDecode(_json!) as Map).cast<String, Object?>(),
        );

  @override
  Future<void> save(PokerSavedMatch match) async {
    if (failWrites) {
      throw const FileSystemException('No space left on device');
    }
    writes++;
    _json = jsonEncode(match.toJson());
  }

  @override
  Future<void> clear() async => _json = null;
}

/// The poker save sits next to the 29 save when the app has a folder;
/// otherwise (and in tests using `MemoryLocalStore`) it lives in memory.
final pokerStoreProvider = Provider<PokerStore>((ref) {
  try {
    final local = ref.watch(localStoreProvider);
    if (local is FileLocalStore) return FilePokerStore(local.directory);
  } catch (_) {
    // No local store configured: keep the match in memory.
  }
  return MemoryPokerStore();
});
