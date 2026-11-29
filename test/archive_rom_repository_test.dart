import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neostation/models/system_model.dart';
import 'package:neostation/services/archive_rom_repository.dart';
import 'package:path/path.dart' as p;

class _FixtureFile extends ArchiveRomFile {
  const _FixtureFile(
    this.uri, {
    required super.name,
    required super.size,
    super.sha1Hash,
  }) : super(item: 'fixture', restricted: false);

  @override
  final Uri uri;
}

void main() {
  test('metadata retains safe original names and restriction information', () {
    expect(
      ArchiveRomRepository.itemId(
        'https://archive.org/download/RetroAchievementsSets',
      ),
      'RetroAchievementsSets',
    );
    expect(
      ArchiveRomRepository.itemId(
        'https://archive.org.evil.example/details/Sets',
      ),
      isNull,
    );
    final files = ArchiveRomRepository.parse(
      'RetroAchievementsSets',
      jsonEncode({
        'metadata': {'access-restricted-item': 'true'},
        'files': [
          {
            'name': 'RA - Nintendo Game Boy Color/Game #1.zip',
            'source': 'original',
            'size': '400',
            'sha1': 'A' * 40,
          },
          {'name': '../outside.zip', 'source': 'original', 'size': '400'},
          {'name': 'nested\\outside.zip', 'source': 'original', 'size': '400'},
          {'name': 'derived.zip', 'source': 'derivative', 'size': '400'},
        ],
      }),
    );
    final file = files.single;
    expect(file.restricted, isTrue);
    expect(file.sha1Hash, 'a' * 40);
    expect(file.uri.pathSegments.last, 'Game #1.zip');
    expect(ArchiveRomRepository.mappedSystem(file, ''), 'gbc');
    expect(ArchiveRomRepository.mappedSystem(file, 'gbc-hacks'), 'gbc-hacks');
  });

  test(
    'existing roots map case-insensitively and preserve child destinations',
    () async {
      final root = await Directory.systemTemp.createTemp();
      addTearDown(() => root.delete(recursive: true));
      final destination = await Directory(p.join(root.path, 'GBC_Hacks'))
          .create();
      await Directory(p.join(root.path, 'gbc')).create();
      final child = SystemModel(
        folderName: 'gbc-hacks',
        realName: 'GBC Hacks',
        iconImage: '',
        color: '#000000',
        folders: ['gbc_hacks'],
      );
      expect(await ArchiveRomRepository.destinations(child, [root.path]), [
        destination.path,
      ]);
    },
  );

  test(
    'prefers Documents ROM aliases and leaves alternate roots available',
    () async {
      final root = await Directory.systemTemp.createTemp();
      addTearDown(() => root.delete(recursive: true));
      final documents = await Directory(p.join(root.path, 'Documents', 'Roms'))
          .create(recursive: true);
      final sd = await Directory(p.join(root.path, 'SD')).create();
      final local = await Directory(p.join(documents.path, 'nds')).create();
      final alternate = await Directory(p.join(sd.path, 'ds')).create();
      final system = SystemModel(
        folderName: 'ds',
        realName: 'Nintendo DS',
        iconImage: '',
        color: '#000000',
        folders: ['nds'],
      );
      expect(
        await ArchiveRomRepository.preferredDestinations(system, [
          sd.path,
        ], documents.path),
        [local.path, alternate.path],
      );
    },
  );

  test(
    'artwork normalizes dump tags and retains release-specific qualifiers',
    () {
      expect(
        ArchiveRomRepository.artworkTitle('Gex (USA, Europe) (Rev 1)'),
        'gex',
      );
      expect(
        ArchiveRomRepository.artworkTitle('Grandia (Japan) [T-En]'),
        'grandiaten',
      );
      expect(ArchiveRomRepository.artworkTitle('Gex (Hack)'), 'gexhack');
    },
  );

  test(
    'playlist paths preserve order and reject traversal and external URIs',
    () {
      expect(
        ArchiveRomRepository.playlistPaths(
          '#EXTM3U\n./Disc 1.chd\nDiscs/Disc 2.chd\n',
        ),
        ['Disc 1.chd', 'Discs/Disc 2.chd'],
      );
      for (final path in [
        '../Other.chd',
        '/tmp/disc.chd',
        'https://test/a.chd',
        r'discs\disc.chd',
      ]) {
        expect(
          () => ArchiveRomRepository.playlistPaths(path),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'resumes a local authorized fixture and validates before publishing',
    () async {
      final root = await Directory.systemTemp.createTemp();
      addTearDown(() => root.delete(recursive: true));
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final payload = List<int>.generate(16384, (i) => i % 256);
      final headers = <String?>[];
      server.listen((request) async {
        final range = request.headers.value(HttpHeaders.rangeHeader);
        headers.add(range);
        final offset = range == null
            ? 0
            : int.parse(range.split('=').last.split('-').first);
        if (offset != 0) {
          request.response.statusCode = HttpStatus.partialContent;
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $offset-${payload.length - 1}/${payload.length}',
          );
        }
        request.response.add(
          payload.sublist(offset, offset == 0 ? 4096 : payload.length),
        );
        await request.response.close();
      });
      final uri = Uri.parse('http://127.0.0.1:${server.port}/fixture');
      final file = _FixtureFile(
        uri,
        name: 'fixture.gbc',
        size: payload.length,
        sha1Hash: sha1.convert(payload).toString(),
      );
      Future<String> transfer(ArchiveRomFile file) =>
          ArchiveRomRepository.download(
            file,
            root.path,
            onProgress: (_) {},
            onClient: (_) {},
          );
      await expectLater(transfer(file), throwsFormatException);
      expect(File(p.join(root.path, file.filename)).existsSync(), isFalse);
      final installed = File(await transfer(file));
      expect(await installed.readAsBytes(), payload);
      expect(headers, [null, 'bytes=4096-']);
      final changed = _FixtureFile(
        uri,
        name: file.filename,
        size: payload.length,
        sha1Hash: 'a' * 40,
      );
      await expectLater(transfer(changed), throwsA(isA<FileSystemException>()));
      expect(await installed.readAsBytes(), payload);
    },
  );
  test(
    'publishes an explicit multi-disc game with its relative paths',
    () async {
      final root = await Directory.systemTemp.createTemp();
      addTearDown(() => root.delete(recursive: true));
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final payloads = {
        '/game.m3u': utf8.encode('Disc 1.chd\nDiscs/Disc 2.chd\n'),
        '/disc-one': [1, 2, 3],
        '/disc-two': [4, 5, 6],
      };
      server.listen((request) async {
        request.response.add(payloads[request.uri.path]!);
        await request.response.close();
      });
      ArchiveRomFile file(String name, String endpoint) {
        final data = payloads[endpoint]!;
        return _FixtureFile(
          Uri.parse('http://127.0.0.1:${server.port}$endpoint'),
          name: name,
          size: data.length,
          sha1Hash: sha1.convert(data).toString(),
        );
      }

      final playlist = file('Game/game.m3u', '/game.m3u');
      final result = await ArchiveRomRepository.downloadPlaylist(
        playlist,
        root.path,
        catalogue: [
          file('Game/Disc 1.chd', '/disc-one'),
          file('Game/Discs/Disc 2.chd', '/disc-two'),
        ],
        system: SystemModel(
          folderName: 'ps1',
          realName: 'PlayStation',
          iconImage: '',
          color: '#000000',
          extensions: ['chd', 'm3u'],
        ),
        onProgress: (_, _) {},
        onClient: (_) {},
        paused: () => false,
      );
      expect(await File(result).readAsBytes(), payloads['/game.m3u']);
      expect(
        await File(p.join(p.dirname(result), 'Disc 1.chd')).readAsBytes(),
        [1, 2, 3],
      );
      expect(
        await File(p.join(p.dirname(result), 'Discs', 'Disc 2.chd'))
            .readAsBytes(),
        [4, 5, 6],
      );
    },
  );
}
