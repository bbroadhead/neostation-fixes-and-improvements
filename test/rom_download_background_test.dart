import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neostation/models/system_model.dart';
import 'package:neostation/services/archive_rom_repository.dart';
import 'package:neostation/services/rom_download_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _LoopbackHttpOverrides extends HttpOverrides {}

class _LocalArchiveFile extends ArchiveRomFile {
  _LocalArchiveFile(this.uri, String name, List<int> bytes)
    : super(
        item: 'test',
        name: name,
        size: bytes.length,
        restricted: false,
        sha1Hash: sha1.convert(bytes).toString(),
      );

  @override
  final Uri uri;
}

Future<void> _until(RomDownloadManager manager, bool Function() predicate) {
  if (predicate()) return Future.value();
  final ready = Completer<void>();
  void check() {
    if (!ready.isCompleted && predicate()) ready.complete();
  }

  manager.addListener(check);
  return ready.future
      .timeout(const Duration(seconds: 10))
      .whenComplete(() => manager.removeListener(check));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'serializes transfers, cancels a partial, and retries after failure',
    () => HttpOverrides.runWithHttpOverrides(() async {
      SharedPreferences.setMockInitialValues({});
      final directory = await Directory.systemTemp.createTemp(
        'neo-download-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final bytes = List<int>.generate(128 * 1024, (index) => index % 256);
      final receivedA = Completer<void>();
      final releaseA = Completer<void>();
      var failB = true;
      server.listen((request) async {
        final response = request.response;
        if (request.uri.path == '/b.gb' && failB) {
          response.statusCode = HttpStatus.serviceUnavailable;
          await response.close();
          return;
        }
        response.contentLength = bytes.length;
        if (request.uri.path == '/a.gb') {
          response.add(bytes.take(64 * 1024).toList());
          await response.flush();
          receivedA.complete();
          await releaseA.future;
        } else {
          response.add(bytes);
        }
        try {
          await response.close();
        } on HttpException {
          // Cancellation closes the test connection.
        }
      });
      const system = SystemModel(
        folderName: 'gb',
        realName: 'Game Boy',
        iconImage: '',
        color: '#000000',
        extensions: ['gb'],
      );
      final manager = RomDownloadManager();
      addTearDown(manager.dispose);
      final imports = <String>[];
      manager.configure(
        resolve: (id) async {
          final uri = Uri.http('127.0.0.1:${server.port}', '/${id.name}');
          final file = _LocalArchiveFile(uri, id.name, bytes);
          return (file: file, system: system, catalogue: [file]);
        },
        import: (_, path) async {
          expect(await File(path).readAsBytes(), bytes);
          imports.add(path);
        },
        finished: (_) {},
      );
      await manager.load();
      RomDownloadId id(String name) =>
          (item: 'test', name: name, system: 'gb', destination: directory.path);
      manager.enqueue([(id('a.gb'), bytes.length)]);
      await receivedA.future.timeout(const Duration(seconds: 10));
      manager.enqueue([(id('a.gb'), bytes.length), (id('b.gb'), bytes.length)]);
      expect(manager.tasks, hasLength(2));
      expect(manager.pendingCount, 2);
      expect(manager.tasks[1].state, RomDownloadState.queued);
      final prefs = await SharedPreferences.getInstance();
      for (
        var i = 0;
        i < 30 && prefs.getStringList('romDownloader.v1.queue')?.length != 2;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(prefs.getStringList('romDownloader.v1.queue'), hasLength(2));
      final first = manager.tasks.first;
      final second = manager.tasks.last;
      await manager.cancel(first);
      releaseA.complete();
      await _until(manager, () => second.state == RomDownloadState.failed);
      expect(await File('${directory.path}/a.gb').exists(), isFalse);
      expect(
        await Directory('${directory.path}/.neostation-downloads')
            .list()
            .isEmpty,
        isTrue,
      );
      expect(await File('${directory.path}/b.gb').exists(), isFalse);
      expect(manager.pendingCount, 0);
      expect(imports, isEmpty);
      failB = false;
      manager.retry(second);
      await _until(manager, () => second.state == RomDownloadState.completed);
      expect(imports, ['${directory.path}/b.gb']);
      expect(manager.pendingCount, 0);
      expect(manager.progress, 1);
    }, _LoopbackHttpOverrides()),
  );

  test(
    'restores the prior queue as paused until explicitly authorized',
    () async {
      SharedPreferences.setMockInitialValues({
        'romDownloader.v1.queue': ['["test","sub/Game.gb","gb","/fixture"]'],
      });
      final manager = RomDownloadManager();
      addTearDown(manager.dispose);
      await manager.load();
      expect(manager.pendingCount, 0);
      expect(manager.tasks.single.state, RomDownloadState.paused);
      expect(manager.tasks.single.id.name, 'sub/Game.gb');
    },
  );
}
