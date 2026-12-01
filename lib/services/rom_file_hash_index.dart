import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Internet Archive hashes identify stored file bytes, including ZIP containers.
class RomFileHashIndex {
  static const _prefix = 'romDownloader.fileHash.';

  static Future<Set<String>> _fileHashes(String path) => Isolate.run(() async {
    final file = File(path);
    final sha = await sha1.bind(file.openRead()).first;
    final md = await md5.bind(file.openRead()).first;
    return {'sha1:$sha', 'md5:$md'};
  });

  static Future<Set<String>> hashes(String path, Set<int> sizes) async {
    if (Uri.tryParse(path)?.scheme == 'content') return {};
    try {
      final file = File(path);
      final before = await file.stat();
      if (before.type != FileSystemEntityType.file ||
          !sizes.contains(before.size)) {
        return {};
      }
      final prefs = await SharedPreferences.getInstance();
      final key = '$_prefix${sha256.convert(utf8.encode(path))}';
      final stamp =
          '${before.size}/${before.modified.microsecondsSinceEpoch}/'
          '${before.changed.microsecondsSinceEpoch}';
      final cached = prefs.getStringList(key);
      if (cached?.length == 3 && cached!.first == stamp) {
        return {cached[1], cached[2]};
      }
      final hashes = await _fileHashes(path);
      final after = await file.stat();
      if (after.type != before.type ||
          after.size != before.size ||
          after.modified != before.modified ||
          after.changed != before.changed) {
        return {};
      }
      await prefs.setStringList(key, [stamp, ...hashes]);
      return hashes;
    } on FileSystemException {
      return {};
    }
  }
}
