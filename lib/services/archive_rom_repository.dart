import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../models/system_model.dart';
import '../utils/rom_folder_path.dart';

class ArchiveRomFile {
  const ArchiveRomFile({
    required this.item,
    required this.name,
    required this.size,
    required this.restricted,
    this.sha1Hash,
    this.md5Hash,
  });

  final String item;
  final String name;
  final int size;
  final bool restricted;
  final String? sha1Hash;
  final String? md5Hash;

  String get filename => p.posix.basename(name);
  Uri get uri => Uri(
    scheme: 'https',
    host: 'archive.org',
    pathSegments: ['download', item, ...name.split('/')],
  );
}

class ArchiveRomRepository {
  static const sources = {
    'RetroAchievementsSets': '',
    'RetroAchievements3DO': '3do',
    'RetroAchievementsDreamcast': 'dc',
    'RetroAchievementsGameCube': 'gc',
    'RetroAchievementsJaguarCD': 'jagcd',
    'RetroAchievementsPCFX': 'pcfx',
    'RetroAchievementsNeoGeoCD': 'ngcd',
    'RetroAchievementsSaturn': 'sat',
    'RetroAchievementsSegaCD': 'scd',
    'RetroAchievementsTGFXCD': 'tgcd',
    'RetroAchievementsPSP': 'psp',
    'RetroAchievementsPSX': 'ps1',
    'RetroAchievementsWii': 'wii',
    'RetroAchievementsPS2A_G': 'ps2',
    'RetroAchievementsPS2H_R': 'ps2',
    'RetroAchievementsPS2S_Z': 'ps2',
  };

  static const mixedItem = 'RetroAchievementsSets';
  static const mixedDirectories = {
    'RA - Nintendo Entertainment System': 'nes',
    'RA - Super Nintendo Entertainment System': 'snes',
    'RA - Nintendo Game Boy Advance': 'gba',
    'RA - Sega Genesis': 'genesis',
    'RA - Nintendo 64': 'n64',
    'RA - Nintendo DS': 'ds',
    'RA - Nintendo DSi': 'ds',
    'RA - Arcade': 'arc',
    'RA - Nintendo Game Boy': 'gb',
    'RA - Nintendo Game Boy Color': 'gbc',
    'RA - Atari 2600': '2600',
    'RA - Sega Master System': 'sms',
    'RA - Microsoft MSX': 'msx',
    'RA - NEC TurboGrafx-16': 'tg16',
    'RA - Apple II': 'a2',
    'RA - Sega Game Gear': 'gg',
    'RA - Amstrad CPC': 'cpc',
    'RA - Sega SG-1000': 'sg1k',
    'RA - Arduboy': 'ard',
    'RA - NEC PC-8801': 'pc88',
    'RA - Watara Supervision': 'wsv',
    'RA - WonderSwan': 'ws',
    'RA - WASM-4': 'wasm4',
    'RA - SNK Neo Geo Pocket': 'ngp',
    'RA - Nintendo Pokemon Mini': 'mini',
    'RA - Nintendo Virtual Boy': 'vb',
    'RA - Colecovision': 'cv',
    'RA - Atari 7800': '7800',
    'RA - Uzebox': 'uze',
    'RA - Atari Lynx': 'lynx',
    'RA - Fairchild Channel F': 'chf',
    'RA - Sega 32X': '32x',
    'RA - Interton VC 4000': 'vc4k',
    'RA - Magnavox Odyssey 2': 'mo2',
    'RA - Mattel Intellivision': 'intv',
    'RA - GCE Vectrex': 'vect',
    'RA - Emerson Arcadia 2001': 'a2001',
    'RA - Nintendo Famicom Disk System': 'fds',
    'RA - Atari Jaguar': 'jag',
  };

  static String? mappedSystem(ArchiveRomFile file, String explicitSystem) =>
      explicitSystem.isNotEmpty
      ? explicitSystem
      : file.item == mixedItem
      ? mixedDirectories[file.name.split('/').first]
      : null;

  static Uri repositoryUri(String item, {String? directory}) => Uri(
    scheme: 'https',
    host: 'archive.org',
    pathSegments: ['download', item, ?directory],
  );

  static String? mixedDirectory(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null ||
        uri.host != 'archive.org' ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.pathSegments.length != 3 ||
        uri.pathSegments[0] != 'download' ||
        uri.pathSegments[1] != mixedItem) {
      return null;
    }
    final directory = uri.pathSegments[2];
    return mixedDirectories.containsKey(directory) ? directory : null;
  }

  static String? itemId(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'archive.org' ||
        uri.userInfo.isNotEmpty ||
        uri.pathSegments.length != 2 ||
        !const {
          'details',
          'download',
          'metadata',
        }.contains(uri.pathSegments.first)) {
      return null;
    }
    final id = uri.pathSegments.last;
    return RegExp(r'^[A-Za-z0-9_.-]+$').hasMatch(id) && id != '.' && id != '..'
        ? id
        : null;
  }

  static bool _flag(Object? value) =>
      value == true || value == 'true' || value == '1';

  static List<ArchiveRomFile> parse(String item, String json) {
    final data = jsonDecode(json);
    if (data is! Map || data['files'] is! List) {
      throw const FormatException('Invalid Internet Archive item metadata');
    }
    final metadata = data['metadata'];
    final restricted =
        _flag(data['is_dark']) ||
        (metadata is Map &&
            (_flag(metadata['access-restricted-item']) ||
                _flag(metadata['is_dark'])));
    return [
      for (final entry in data['files'] as List)
        if (entry is Map) ?_file(item, entry, restricted),
    ];
  }

  static ArchiveRomFile? _file(String item, Map entry, bool restricted) {
    final name = entry['name'];
    final size = int.tryParse('${entry['size']}');
    if (name is! String ||
        name.contains(RegExp(r'[\\\x00-\x1f]')) ||
        name.split('/').any((part) => part.isEmpty || part.startsWith('.')) ||
        size == null ||
        size <= 0 ||
        entry['source'] != 'original') {
      return null;
    }
    return ArchiveRomFile(
      item: item,
      name: name,
      size: size,
      restricted: restricted || _flag(entry['private']),
      sha1Hash: _checksum(entry['sha1'], 40),
      md5Hash: _checksum(entry['md5'], 32),
    );
  }

  static String? _checksum(Object? value, int digits) =>
      value is String && RegExp('^[a-fA-F0-9]{$digits}\$').hasMatch(value)
      ? value.toLowerCase()
      : null;

  static bool supports(ArchiveRomFile file, SystemModel system) {
    final extension = p.extension(file.filename).toLowerCase();
    // Descriptor and track files require importing as a group.
    return !const {
          '.cue',
          '.ccd',
          '.gdi',
          '.sub',
          '.img',
        }.contains(extension) &&
        !(extension == '.bin' && system.multiDisc) &&
        system.extensions.any(
          (allowed) =>
              '.${allowed.replaceFirst(RegExp(r'^\.'), '').toLowerCase()}' ==
              extension,
        );
  }

  static Future<List<String>> destinations(
    SystemModel system,
    List<String> roots,
  ) async {
    final folders = {
      system.folderName,
      ...system.folders,
    }.map((name) => name.toLowerCase()).toSet();
    final matches = <String>{};
    for (final root in roots.where(p.isAbsolute)) {
      final directory = Directory(root);
      if (!await directory.exists()) continue;
      if (folders.contains(p.basename(root).toLowerCase())) {
        matches.add(root);
      }
      try {
        await for (final child in directory.list(followLinks: false)) {
          if (folders.contains(p.basename(child.path).toLowerCase()) &&
              await Directory(child.path).exists()) {
            matches.add(child.path);
          }
        }
      } on FileSystemException {
        // A missing or unreadable storage root must not hide other destinations.
      }
    }
    return matches.toList()..sort();
  }

  /// Keep the user's Documents library first, with existing configured roots
  /// available as alternatives. An existing alias (for example nds) wins.
  static Future<List<String>> preferredDestinations(
    SystemModel system,
    List<String> configuredRoots,
    String documentsRoot,
  ) async {
    final local = await destinations(system, [documentsRoot]);
    final configured = await destinations(system, configuredRoots);
    if (local.isEmpty &&
        configured.isEmpty &&
        await Directory(documentsRoot).exists()) {
      final folder =
          system.folders
              .where(
                (folder) =>
                    folder.isNotEmpty &&
                    folder == p.basename(folder) &&
                    folder != '.' &&
                    folder != '..',
              )
              .firstOrNull ??
          system.folderName;
      if (folder == p.basename(folder) && folder != '.' && folder != '..') {
        local.add(p.join(documentsRoot, folder));
      }
    }
    return {...local, ...configured}.toList();
  }

  /// Drop common dump suffixes while retaining edition and hack identifiers.
  static String artworkTitle(String value) {
    final dumpToken = RegExp(
      r'^(?:usa|europe|japan|world|australia|canada|korea|germany|france|spain|italy|en|fr|de|es|it|ja|rev \d+|v\d+(?:\.\d+)*|disc \d+)$',
    );
    return value
        .toLowerCase()
        .replaceAllMapped(
          RegExp(r'\s*[\[(]([^\])]+)[\])]'),
          (match) =>
              match[1]!
                  .split(',')
                  .every((token) => dumpToken.hasMatch(token.trim()))
              ? ''
              : match[0]!,
        )
        .replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
  }

  static Future<String> fetchMetadata(String item) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final url = Uri.https('archive.org', '/metadata/$item');
      final request = await client.getUrl(url);
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('HTTP ${response.statusCode}', uri: url);
      }
      final body = BytesBuilder();
      await for (final chunk in response.timeout(const Duration(seconds: 30))) {
        body.add(chunk);
        if (body.length > 32 * 1024 * 1024) {
          throw const FormatException(
            'Internet Archive metadata exceeds 32 MiB',
          );
        }
      }
      return utf8.decode(body.takeBytes());
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> download(
    ArchiveRomFile file,
    String destination, {
    required void Function(int) onProgress,
    required void Function(HttpClient?) onClient,
    bool Function()? canceled,
  }) async {
    if (file.restricted) {
      throw StateError('Internet Archive item is restricted');
    }
    final target = File(p.join(destination, file.filename));
    final targetType = await FileSystemEntity.type(
      target.path,
      followLinks: false,
    );
    if (targetType != FileSystemEntityType.notFound) {
      if (targetType == FileSystemEntityType.file &&
          (file.sha1Hash != null || file.md5Hash != null) &&
          await _matches(file, target)) {
        return target.path;
      }
      throw FileSystemException('Destination already exists', target.path);
    }
    final part = await _partial(file, destination);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    onClient(client);
    try {
      var offset = await part.exists() ? await part.length() : 0;
      if (offset > file.size ||
          (offset > 0 && file.sha1Hash == null && file.md5Hash == null)) {
        await part.delete();
        offset = 0;
      }
      if (offset < file.size) {
        await _requireSpace(destination, file.size - offset);
        final request = await client.getUrl(file.uri);
        if (offset > 0) {
          request.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-');
        }
        final response = await request.close().timeout(
          const Duration(seconds: 30),
        );
        if (response.statusCode == HttpStatus.ok) {
          if (offset != 0) await _requireSpace(destination, file.size);
          offset = 0;
        } else if (response.statusCode != HttpStatus.partialContent ||
            offset == 0 ||
            response.headers.value(HttpHeaders.contentRangeHeader) !=
                'bytes $offset-${file.size - 1}/${file.size}') {
          throw HttpException('HTTP ${response.statusCode}', uri: file.uri);
        }
        final sink = await part.open(
          mode: offset == 0 ? FileMode.write : FileMode.append,
        );
        try {
          await for (final chunk in response.timeout(
            const Duration(seconds: 30),
          )) {
            if (offset + chunk.length > file.size) {
              throw const FormatException(
                'Download exceeds advertised file size',
              );
            }
            await sink.writeFrom(chunk);
            offset += chunk.length;
            onProgress(offset);
          }
        } finally {
          await sink.close();
        }
      }
      if (await part.length() != file.size) {
        throw const FormatException('Incomplete download');
      }
      if (!await _matches(file, part)) {
        await part.delete();
        throw const FormatException('Internet Archive checksum mismatch');
      }
      if (canceled?.call() == true) throw StateError('Download stopped');
      await _publish(part.path, target.path);
      return target.path;
    } finally {
      client.close(force: true);
      onClient(null);
    }
  }

  static Future<void> _requireSpace(String directory, int bytes) async {
    final disk = await Process.run('df', ['-Pk', '--', directory]);
    final fields = disk.stdout
        .toString()
        .trim()
        .split('\n')
        .last
        .split(RegExp(r'\s+'));
    final available = fields.length > 3 ? int.tryParse(fields[3]) : null;
    if (disk.exitCode != 0 || available == null || available * 1024 < bytes) {
      throw FileSystemException(
        'Insufficient or unavailable storage',
        directory,
      );
    }
  }

  static Future<bool> _matches(ArchiveRomFile file, File local) async {
    if (await local.length() != file.size) return false;
    final expected = file.sha1Hash ?? file.md5Hash;
    if (expected == null) return true;
    final algorithm = file.sha1Hash != null ? sha1 : md5;
    return (await algorithm.bind(local.openRead()).first).toString() ==
        expected;
  }

  static Future<Directory> _staging(String destination) async {
    final staging = Directory(
      p.join(destination, romDownloadStagingDirectoryName),
    );
    if (!await staging.exists()) await staging.create();
    if (await FileSystemEntity.type(staging.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw FileSystemException('Invalid staging directory', staging.path);
    }
    return staging;
  }

  static Future<File> _partial(ArchiveRomFile file, String destination) async {
    final staging = await _staging(destination);
    final key = sha256.convert(utf8.encode(file.uri.toString()));
    final part = File(p.join(staging.path, '$key.part'));
    final type = await FileSystemEntity.type(part.path, followLinks: false);
    if (type != FileSystemEntityType.file &&
        type != FileSystemEntityType.notFound) {
      throw FileSystemException('Invalid partial download', part.path);
    }
    return part;
  }

  static Future<void> discardPartial(
    ArchiveRomFile file,
    String destination,
  ) async {
    if (!await Directory(destination).exists()) return;
    if (playlist(file)) {
      final staging = await _staging(destination);
      final key = sha256.convert(utf8.encode(file.uri.toString()));
      final workspace = Directory(p.join(staging.path, '$key.playlist'));
      if (await FileSystemEntity.type(workspace.path, followLinks: false) ==
          FileSystemEntityType.directory) {
        await workspace.delete(recursive: true);
      }
    } else {
      final part = await _partial(file, destination);
      if (await part.exists()) await part.delete();
    }
  }

  static Future<void> _publish(String staging, String target) async {
    final result = await Process.run('mv', [
      '-T',
      '--no-copy',
      '--no-clobber',
      '--',
      staging,
      target,
    ]);
    if (result.exitCode != 0 ||
        await FileSystemEntity.type(staging) != FileSystemEntityType.notFound) {
      final message = result.stderr.toString().trim();
      throw FileSystemException(
        message.isEmpty ? 'Destination already exists' : message,
        target,
      );
    }
  }

  static bool playlist(ArchiveRomFile file) =>
      p.extension(file.filename).toLowerCase() == '.m3u';

  static List<String> playlistPaths(String contents) {
    final paths = <String>[];
    for (final line in const LineSplitter().convert(contents)) {
      final part = line.trim().replaceFirst(RegExp(r'^\./'), '');
      if (part.isEmpty || part.startsWith('#')) continue;
      if (part.contains(RegExp(r'[:\\\x00-\x1f]')) ||
          part
              .split('/')
              .any((segment) => segment.isEmpty || segment.startsWith('.'))) {
        throw const FormatException('Unsafe path in Internet Archive playlist');
      }
      if (!paths.contains(part)) paths.add(part);
    }
    if (paths.isEmpty || paths.length > 20) {
      throw const FormatException('Invalid number of discs in playlist');
    }
    return paths;
  }

  /// Load an explicit playlist and its verified disc files into a staging
  /// directory. Publish the entire game together, preserving relative paths.
  static Future<String> downloadPlaylist(
    ArchiveRomFile playlistFile,
    String destination, {
    required Iterable<ArchiveRomFile> catalogue,
    required SystemModel system,
    required void Function(int, int) onProgress,
    required void Function(HttpClient?) onClient,
    required bool Function() paused,
  }) async {
    if (playlistFile.size > 65536) {
      throw const FormatException('Oversized playlist');
    }
    final staging = await _staging(destination);
    final key = sha256.convert(utf8.encode(playlistFile.uri.toString()));
    final workspace = Directory(p.join(staging.path, '$key.playlist'));
    final output = Directory(
      p.join(destination, p.basenameWithoutExtension(playlistFile.filename)),
    );
    final resumeImport = await output.exists();
    if (!resumeImport) await workspace.create();
    final target = resumeImport ? output : workspace;
    if (await FileSystemEntity.type(target.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw FileSystemException('Invalid playlist directory', target.path);
    }
    final playlistPath = p.join(target.path, playlistFile.filename);
    if (resumeImport) {
      final existing = File(playlistPath);
      if ((playlistFile.sha1Hash == null && playlistFile.md5Hash == null) ||
          await FileSystemEntity.type(playlistPath, followLinks: false) !=
              FileSystemEntityType.file ||
          !await _matches(playlistFile, existing)) {
        throw FileSystemException('Existing playlist differs', playlistPath);
      }
    } else {
      await download(
        playlistFile,
        target.path,
        onProgress: (received) => onProgress(received, playlistFile.size),
        onClient: onClient,
        canceled: paused,
      );
    }
    final members = {for (final entry in catalogue) entry.name: entry};
    final remoteParent = p.posix.dirname(playlistFile.name);
    final discs = <(String, ArchiveRomFile)>[];
    for (final relative in playlistPaths(
      await File(playlistPath).readAsString(),
    )) {
      final disc =
          members[p.posix.normalize(p.posix.join(remoteParent, relative))];
      if (disc == null ||
          disc.restricted ||
          playlist(disc) ||
          !const {
            '.chd',
            '.iso',
            '.rvz',
            '.cso',
            '.pbp',
            '.cdi',
          }.contains(p.extension(disc.filename).toLowerCase()) ||
          !supports(disc, system)) {
        throw FormatException('Missing or unsupported disc: $relative');
      }
      discs.add((relative, disc));
    }
    final total = discs.fold(
      playlistFile.size,
      (value, disc) => value + disc.$2.size,
    );
    var completed = playlistFile.size;
    for (final (relative, disc) in discs) {
      if (paused()) throw StateError('Download paused');
      final subdirectory = Directory(p.join(target.path, p.dirname(relative)));
      if (resumeImport) {
        final existing = File(p.join(target.path, relative));
        if ((disc.sha1Hash == null && disc.md5Hash == null) ||
            !await existing.exists() ||
            !await _matches(disc, existing)) {
          throw FileSystemException('Existing disc differs', existing.path);
        }
      } else {
        await subdirectory.create(recursive: true);
        await download(
          disc,
          subdirectory.path,
          onProgress: (received) => onProgress(completed + received, total),
          onClient: onClient,
          canceled: paused,
        );
      }
      completed += disc.size;
      onProgress(completed, total);
    }
    if (paused()) throw StateError('Download stopped');
    if (!resumeImport) await _publish(workspace.path, output.path);
    return p.join(output.path, playlistFile.filename);
  }
}
