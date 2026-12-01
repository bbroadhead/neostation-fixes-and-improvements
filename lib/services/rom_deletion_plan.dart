import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../utils/disc/m3u_playlist.dart';

/// Resolves explicit disc descriptors and protects paths used by other entries.
class RomDeletionPlan {
  static const _descriptors = {'.m3u', '.cue', '.gdi', '.ccd'};
  static const _members = {
    ..._descriptors,
    '.bin',
    '.chd',
    '.iso',
    '.rvz',
    '.cso',
    '.pbp',
    '.cdi',
    '.img',
    '.sub',
    '.raw',
    '.wav',
    '.flac',
    '.ape',
    '.mp3',
  };
  static final _cueFile = RegExp(
    r'^\s*FILE\s+(?:"([^"]+)"|(\S+))\s+\S+',
    caseSensitive: false,
    multiLine: true,
  );
  static final _gdiTrack = RegExp(
    r'^\s*\d+\s+\d+\s+\d+\s+\d+\s+(?:"([^"]+)"|(\S+))\s+\d+',
    multiLine: true,
  );

  static String _extension(String path) => p.extension(path).toLowerCase();

  static String _path(String value) => p.normalize(
    value.startsWith('file://') ? Uri.parse(value).toFilePath() : value,
  );

  static bool _protectedStorage(String path) {
    final segments = p.split(path).map((segment) => segment.toLowerCase());
    return segments.any(
          const {
            'bios',
            'firmware',
            'saves',
            'savestates',
            'save states',
          }.contains,
        ) ||
        p
            .basename(path)
            .toLowerCase()
            .contains(
              RegExp(
                r'^(bios[._ -]|scph[_-]?\d|dc_boot\.|dc_flash\.|neogeo\.zip$)',
              ),
            );
  }

  static Future<List<String>> create(
    String selected,
    Iterable<String> otherRoms,
  ) async {
    if (selected.startsWith('content://')) {
      if (otherRoms.contains(selected)) {
        throw FileSystemException(
          'ROM is shared by another library entry',
          selected,
        );
      }
      return [selected];
    }
    final primary = _path(selected);
    if (!p.isAbsolute(primary)) {
      throw FileSystemException('ROM path is not absolute', primary);
    }
    if (await FileSystemEntity.type(primary, followLinks: false) !=
        FileSystemEntityType.file) {
      throw FileSystemException('ROM file is missing or unavailable', primary);
    }
    final resolved = await File(primary).resolveSymbolicLinks();
    if (_protectedStorage(resolved)) {
      throw FileSystemException(
        'ROM resolves to protected emulator data',
        resolved,
      );
    }
    final root = p.dirname(resolved);
    final selectedPaths = await _expand(resolved, root: root);
    final protected = <String>{};
    for (final entry in otherRoms) {
      if (entry.startsWith('content://')) continue;
      final path = _path(entry);
      if (!p.isAbsolute(path)) continue;
      try {
        protected.addAll(
          await _expand(
            await File(path).resolveSymbolicLinks(),
            candidates: selectedPaths,
          ),
        );
      } on PathNotFoundException {
        // A stale library entry can still protect its exact recorded path.
        protected.add(path);
      }
    }
    if (protected.contains(resolved)) {
      throw FileSystemException(
        'ROM is shared by another library entry',
        primary,
      );
    }
    return [
      for (final path in selectedPaths)
        if (!protected.contains(path)) path,
    ];
  }

  static Future<Set<String>> _expand(
    String primary, {
    String? root,
    Set<String>? candidates,
  }) async {
    final seen = <String>{};
    Future<void> visit(String path) async {
      if (seen.length >= 128) {
        throw FormatException('Too many disc files', path);
      }
      if (!seen.add(path) || !_descriptors.contains(_extension(path))) return;
      final file = File(path);
      final handle = await file.open();
      final String contents;
      try {
        final bytes = await handle.read(256 * 1024 + 1);
        if (bytes.length > 256 * 1024) {
          throw FormatException('Oversized ROM descriptor', path);
        }
        contents = const Utf8Decoder(allowMalformed: true)
            .convert(bytes)
            .replaceFirst('\ufeff', '');
      } finally {
        await handle.close();
      }
      final entries = switch (_extension(path)) {
        '.m3u' => parseM3uEntries(contents),
        '.cue' => _cueFile.allMatches(contents).map((m) => m[1] ?? m[2]!),
        '.gdi' => _gdiTrack.allMatches(contents).map((m) => m[1] ?? m[2]!),
        _ => [p.setExtension(path, '.img'), p.setExtension(path, '.sub')],
      };
      for (final entry in entries) {
        final local = Platform.isWindows ? entry : entry.replaceAll('\\', '/');
        final child = p.normalize(
          p.isAbsolute(local) ? local : p.join(p.dirname(path), local),
        );
        if (!_members.contains(_extension(child))) continue;
        if (root != null && !p.isWithin(root, child)) continue;
        if (candidates != null &&
            !candidates.contains(child) &&
            !_descriptors.contains(_extension(child))) {
          // Resolve aliases below too, since another descriptor may use a link.
          if (await FileSystemEntity.type(child, followLinks: false) !=
              FileSystemEntityType.link) {
            continue;
          }
        }
        final type = await FileSystemEntity.type(child, followLinks: false);
        if (type == FileSystemEntityType.notFound) continue;
        if (root != null && type != FileSystemEntityType.file) continue;
        final actual = await File(child).resolveSymbolicLinks();
        if (root == null ||
            (p.isWithin(root, actual) && !_protectedStorage(actual))) {
          await visit(actual);
        }
      }
    }

    await visit(primary);
    return seen;
  }

  /// Stages every file with a non-ROM name on the same filesystem. An error
  /// before unlinking can then return all files to their original paths.
  static Future<void> delete(List<String> paths) async {
    final staged = <(String, String)>[];
    final directories = <Directory>[];
    try {
      for (final path in paths) {
        if (await FileSystemEntity.type(path, followLinks: false) !=
                FileSystemEntityType.file ||
            await File(path).resolveSymbolicLinks() != path) {
          throw FileSystemException(
            'ROM file changed after confirmation',
            path,
          );
        }
        final directory = await Directory(p.dirname(path))
            .createTemp('.neostation-delete-');
        directories.add(directory);
        final temporary = p.join(directory.path, 'rom.pending');
        await File(path).rename(temporary);
        staged.add((path, temporary));
      }
      for (final (_, temporary) in staged.reversed) {
        await File(temporary).delete();
      }
    } finally {
      for (final (original, temporary) in staged.reversed) {
        final file = File(temporary);
        if (await file.exists() && !await File(original).exists()) {
          await file.rename(original);
        }
      }
      for (final directory in directories.reversed) {
        if (await directory.exists() && await directory.list().isEmpty) {
          await directory.delete();
        }
      }
    }
  }
}
