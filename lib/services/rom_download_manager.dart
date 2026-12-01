import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'archive_rom_repository.dart';
import '../models/system_model.dart';

typedef RomDownloadId = ({
  String item,
  String name,
  String system,
  String destination,
});

enum RomDownloadState {
  queued,
  downloading,
  paused,
  importing,
  completed,
  failed,
  canceled,
}

class RomDownloadTask {
  RomDownloadTask(this.id);

  final RomDownloadId id;
  RomDownloadState state = RomDownloadState.paused;
  int received = 0;
  int total = 0;
  double speed = 0;
  String? error;

  bool get pending => switch (state) {
    RomDownloadState.queued ||
    RomDownloadState.downloading ||
    RomDownloadState.importing => true,
    _ => false,
  };
}

typedef RomDownloadPlan = ({
  ArchiveRomFile file,
  SystemModel system,
  List<ArchiveRomFile> catalogue,
});

/// One transfer at a time also serializes publication and library imports.
class RomDownloadManager extends ChangeNotifier {
  static final instance = RomDownloadManager();
  static const _key = 'romDownloader.v1.queue';
  final _tasks = <RomDownloadId, RomDownloadTask>{};
  Future<void>? _loading;
  Future<void> _pendingWrite = Future.value();
  final _batch = <RomDownloadTask>{};
  bool _running = false;
  HttpClient? _client;
  RomDownloadTask? _current;
  Future<RomDownloadPlan> Function(RomDownloadId)? _resolve;
  Future<void> Function(RomDownloadPlan, String)? _import;
  void Function(RomDownloadTask)? _finished;

  List<RomDownloadTask> get tasks => List.unmodifiable(_tasks.values);
  int get pendingCount => _tasks.values.where((task) => task.pending).length;

  double? get progress {
    final pending = _batch.where(
      (task) => task.pending || task.state == RomDownloadState.completed,
    );
    final total = pending.fold(0, (sum, task) => sum + task.total);
    return total == 0 || pending.any((task) => task.total == 0)
        ? null
        : pending.fold(0, (sum, task) => sum + task.received) / total;
  }

  Future<void> load() => _loading ??= _restore();

  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    for (final value in prefs.getStringList(_key) ?? const <String>[]) {
      try {
        final [String item, String name, String system, String destination] =
            jsonDecode(value) as List;
        final id = (
          item: item,
          name: name,
          system: system,
          destination: destination,
        );
        _tasks[id] = RomDownloadTask(id);
      } catch (_) {
        // Ignore a malformed queue entry without discarding other jobs.
      }
    }
    notifyListeners();
  }

  void configure({
    required Future<RomDownloadPlan> Function(RomDownloadId) resolve,
    required Future<void> Function(RomDownloadPlan, String) import,
    required void Function(RomDownloadTask) finished,
  }) {
    _resolve = resolve;
    _import = import;
    _finished = finished;
  }

  Future<void> _save() {
    final write = _pendingWrite.then((_) => _writeQueue());
    _pendingWrite = write.catchError((Object _) {});
    return write;
  }

  Future<void> _writeQueue() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = await prefs.setStringList(_key, [
      for (final task in _tasks.values)
        if (task.state != RomDownloadState.completed &&
            task.state != RomDownloadState.canceled)
          jsonEncode([
            task.id.item,
            task.id.name,
            task.id.system,
            task.id.destination,
          ]),
    ]);
    if (!saved) throw StateError('Could not persist ROM download queue');
  }

  void enqueue(Iterable<(RomDownloadId, int)> items) {
    if (pendingCount == 0) _batch.clear();
    for (final (id, size) in items) {
      if (_tasks.values.any(
        (task) =>
            task.pending &&
            task.id.destination == id.destination &&
            p.posix.basename(task.id.name) == p.posix.basename(id.name),
      )) {
        continue;
      }
      final task = _tasks.putIfAbsent(id, () => RomDownloadTask(id));
      if (task == _current) continue;
      _batch.add(task);
      task.received = 0;
      task.total = size;
      task.state = RomDownloadState.queued;
      task.error = null;
    }
    notifyListeners();
    if (_running) {
      // Save late additions even if the current transfer is still running when
      // the application closes. The worker also saves after each transfer.
      unawaited(_save().catchError((Object _) {}));
    } else {
      unawaited(_run());
    }
  }

  void retry(RomDownloadTask task) => enqueue([(task.id, task.total)]);

  void pause(RomDownloadTask task) {
    if (task.state != RomDownloadState.downloading &&
        task.state != RomDownloadState.queued) {
      return;
    }
    task.state = RomDownloadState.paused;
    if (_current == task) _client?.close(force: true);
    notifyListeners();
  }

  Future<void> cancel(RomDownloadTask task) async {
    if (task.state == RomDownloadState.importing ||
        task.state == RomDownloadState.completed) {
      return;
    }
    task.state = RomDownloadState.canceled;
    if (_current == task) {
      _client?.close(force: true);
    } else {
      await _discard(task);
    }
    try {
      await _save();
    } catch (error) {
      task.error = error.toString();
    }
    notifyListeners();
  }

  Future<void> _discard(
    RomDownloadTask task, [
    ArchiveRomFile? transferred,
  ]) async {
    try {
      final id = task.id;
      await ArchiveRomRepository.discardPartial(
        transferred ??
            ArchiveRomFile(
              item: id.item,
              name: id.name,
              size: 0,
              restricted: false,
            ),
        id.destination,
      );
    } catch (error) {
      task.error = error.toString();
    }
  }

  Future<void> _run() async {
    if (_running || _resolve == null) return;
    _running = true;
    try {
      await _save();
      while (true) {
        final task = _tasks.values
            .where((task) => task.state == RomDownloadState.queued)
            .firstOrNull;
        if (task == null) break;
        _current = task;
        await _transfer(task);
        _current = null;
        await _save();
      }
    } catch (error) {
      for (final task in _tasks.values.where(
        (task) => task.state == RomDownloadState.queued,
      )) {
        task.state = RomDownloadState.failed;
        task.error = error.toString();
        _finished?.call(task);
      }
      notifyListeners();
    } finally {
      _running = false;
      if (_tasks.values.any((task) => task.state == RomDownloadState.queued)) {
        unawaited(_run());
      }
    }
  }

  Future<void> _transfer(RomDownloadTask task) async {
    task.state = RomDownloadState.downloading;
    task.received = 0;
    task.speed = 0;
    notifyListeners();
    bool stopped() => task.state != RomDownloadState.downloading;
    ArchiveRomFile? transferred;
    try {
      final plan = await _resolve!(task.id);
      if (stopped()) return;
      final destination = task.id.destination;
      await Directory(destination).create();
      if (stopped()) return;
      final file = transferred = plan.file;
      task.total = file.size;
      final timer = Stopwatch()..start();
      var lastUpdate = -200;
      int? startBytes;
      void progress(int bytes, int total) {
        final elapsed = timer.elapsedMilliseconds;
        startBytes ??= bytes;
        task.received = bytes;
        task.total = total;
        if (elapsed - lastUpdate < 200 && bytes != total) return;
        lastUpdate = elapsed;
        task.speed = ((bytes - startBytes!) * 1000 / (elapsed + 1)).clamp(
          0,
          double.infinity,
        );
        notifyListeners();
      }

      void clientChanged(HttpClient? client) {
        _client = client;
        if (stopped()) client?.close(force: true);
      }

      final output = ArchiveRomRepository.playlist(file)
          ? await ArchiveRomRepository.downloadPlaylist(
              file,
              destination,
              catalogue: plan.catalogue,
              system: plan.system,
              onProgress: progress,
              onClient: clientChanged,
              paused: stopped,
            )
          : await ArchiveRomRepository.download(
              file,
              destination,
              onProgress: (bytes) => progress(bytes, file.size),
              onClient: clientChanged,
              canceled: stopped,
            );
      // Once the file has been published, finish its targeted import.
      task.state = RomDownloadState.importing;
      notifyListeners();
      await _import!(plan, output);
      task.received = task.total;
      task.state = RomDownloadState.completed;
      _finished?.call(task);
    } catch (error) {
      if (task.state != RomDownloadState.paused &&
          task.state != RomDownloadState.canceled) {
        task.error = error.toString();
        task.state = RomDownloadState.failed;
        _finished?.call(task);
      }
    } finally {
      _client = null;
      if (task.state == RomDownloadState.canceled) {
        await _discard(task, transferred);
      }
      notifyListeners();
    }
  }
}
