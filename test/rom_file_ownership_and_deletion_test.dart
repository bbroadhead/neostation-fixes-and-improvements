import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neostation/repositories/game_repository.dart';
import 'package:neostation/services/archive_rom_repository.dart';
import 'package:neostation/services/rom_deletion_plan.dart';
import 'package:neostation/services/rom_file_hash_index.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'database_test_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('neo-rom-fixtures-');
  });
  tearDown(() => root.delete(recursive: true));

  Future<File> file(String name, String contents) async {
    final file = File(p.join(root.path, name));
    await file.parent.create(recursive: true);
    return file.writeAsString(contents);
  }

  test('file digests are independent of names and invalidate on edits and deletion', () async {
    final first = await file('local.zip', 'packed');
    final renamed = await file('different.zip', 'packed');
    final expected = {
      'sha1:${sha1.convert('packed'.codeUnits)}',
      'md5:${md5.convert('packed'.codeUnits)}',
    };
    expect(await RomFileHashIndex.hashes(first.path, {6}), expected);
    expect(await RomFileHashIndex.hashes(renamed.path, {6}), expected);
    expect(await RomFileHashIndex.hashes(first.path, {10}), isEmpty);
    await file('local.zip', 'edited');
    await first.setLastModified(DateTime.utc(2025));
    final changed = await RomFileHashIndex.hashes(first.path, {6});
    expect(changed.intersection(expected), isEmpty);
    await first.delete();
    expect(await RomFileHashIndex.hashes(first.path, {6}), isEmpty);
  });

  test(
    'deletes private disc files and preserves shared tracks and saves',
    () async {
      final playlist = await file('Game.m3u', '.discs/first.chd\nGame.cue\n');
      final chd = await file('.discs/first.chd', 'disc one');
      final cue = await file(
        'Game.cue',
        'FILE "shared.bin" BINARY\nFILE "game data.bin" BINARY\n',
      );
      final other = await file('Other.cue', 'FILE "shared.bin" BINARY\n');
      final shared = await file('shared.bin', 'shared track');
      final data = await file('game data.bin', 'game track');
      final save = await file('Game.srm', 'save data');
      final state = await file('Game.state', 'save state');
      final unreferenced = await file('unrelated.chd', 'other disc');
      final paths = await RomDeletionPlan.create(playlist.path, [other.path]);
      expect(
        paths,
        unorderedEquals([playlist.path, chd.path, cue.path, data.path]),
      );
      await RomDeletionPlan.delete(paths);
      for (final path in paths) {
        expect(await File(path).exists(), isFalse);
      }
      for (final kept in [other, shared, save, state, unreferenced]) {
        expect(await kept.exists(), isTrue);
      }
    },
  );

  test(
    'rejects deleting a shared primary and rolls back staged files on failure',
    () async {
      final track = await file('shared.bin', 'track');
      final cue = await file('Other.cue', 'FILE "shared.bin" BINARY');
      await expectLater(
        RomDeletionPlan.create(track.path, [cue.path]),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        RomDeletionPlan.delete([track.path, p.join(root.path, 'missing.chd')]),
        throwsA(isA<FileSystemException>()),
      );
      expect(await track.readAsString(), 'track');
    },
  );

  test(
    'removes only the confirmed database path after file deletion',
    () async {
      final dbHelper = DatabaseTestHelper();
      final db = await dbHelper.setUp();
      addTearDown(dbHelper.tearDown);
      final selected = await file('first/Game.chd', 'first revision');
      final copy = await file('second/Game.chd', 'second revision');
      await db.execute(
        "INSERT INTO app_systems (id, real_name, folder_name) VALUES ('ps1', 'PlayStation', 'ps1')",
      );
      for (final path in [selected.path, copy.path]) {
        await db.rawInsert(
          "INSERT INTO user_roms (filename, rom_path, app_system_id) VALUES ('Game.chd', ?, 'ps1')",
          [path],
        );
      }
      final paths = await GameRepository.planRomDeletion('ps1', selected.path);
      expect(paths, [selected.path]);
      await expectLater(
        GameRepository.deleteGame(
          appSystemId: 'ps1',
          systemFolderName: 'ps1',
          romBaseName: 'Game',
          romPath: selected.path,
          confirmedPaths: [copy.path],
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(await GameRepository.getAllGames(), hasLength(2));
      expect(await selected.exists(), isTrue);
      await GameRepository.deleteGame(
        appSystemId: 'ps1',
        systemFolderName: 'ps1',
        romBaseName: 'Game',
        romPath: selected.path,
        confirmedPaths: paths,
      );
      expect(await selected.exists(), isFalse);
      expect(await copy.exists(), isTrue);
      expect((await GameRepository.getAllGames()).single.romPath, copy.path);
    },
  );

  test('verified subfolder names round-trip through URL encoding', () {
    for (final entry in ArchiveRomRepository.mixedDirectories.entries) {
      final url = ArchiveRomRepository.repositoryUri(
        ArchiveRomRepository.mixedItem,
        directory: entry.key,
      );
      expect(url.pathSegments.last, entry.key);
      expect(ArchiveRomRepository.mixedDirectory(url.toString()), entry.key);
    }
    expect(
      ArchiveRomRepository.mixedDirectory(
        'https://archive.org/download/RetroAchievementsSets/Unmapped',
      ),
      isNull,
    );
  });
}
