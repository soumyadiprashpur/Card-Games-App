// Loads the Roboto fonts shipped with the Flutter SDK, so a layout test can
// measure real text widths (the default test font draws every glyph as a
// square, which makes text about 1.5x wider than on a phone).
import 'dart:io';

import 'package:flutter/services.dart';

/// The SDK's material_fonts folder, or null if it can't be found.
Directory? materialFontsDir() {
  final roots = <String>[
    ?Platform.environment['FLUTTER_ROOT'],
    // flutter_tester lives in <root>/bin/cache/artifacts/engine/<platform>/.
    File(Platform.resolvedExecutable)
        .parent
        .parent
        .parent
        .parent
        .parent
        .parent
        .path,
  ];
  for (final root in roots) {
    final dir = Directory('$root/bin/cache/artifacts/material_fonts');
    if (File('${dir.path}/roboto-regular.ttf').existsSync()) return dir;
  }
  return null;
}

/// Registers Roboto under the families the app uses (the default family,
/// 'Roboto', and 'serif' for titles) plus the material icons. Returns false
/// if the fonts aren't available.
Future<bool> loadRealFonts() async {
  final dir = materialFontsDir();
  if (dir == null) return false;
  Future<ByteData> bytes(String name) async =>
      ByteData.sublistView(File('${dir.path}/$name').readAsBytesSync());
  for (final family in ['Roboto', 'serif', 'FlutterTest']) {
    final loader = FontLoader(family);
    for (final name in [
      'roboto-regular.ttf',
      'roboto-medium.ttf',
      'roboto-bold.ttf',
      'roboto-black.ttf',
    ]) {
      if (File('${dir.path}/$name').existsSync()) loader.addFont(bytes(name));
    }
    await loader.load();
  }
  final icons = FontLoader('MaterialIcons')
    ..addFont(bytes('materialicons-regular.otf'));
  await icons.load();
  return true;
}
