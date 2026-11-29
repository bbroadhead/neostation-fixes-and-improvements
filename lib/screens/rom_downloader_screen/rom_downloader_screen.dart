import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localization/flutter_localization.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/app_locale.dart';
import '../../models/database_game_model.dart';
import '../../models/ra_compatibility.dart';
import '../../models/system_family.dart';
import '../../models/system_model.dart';
import '../../providers/sqlite_config_provider.dart';
import '../../providers/sqlite_database_provider.dart';
import '../../repositories/config_repository.dart';
import '../../repositories/game_repository.dart';
import '../../repositories/retro_achievements_repository.dart';
import '../../services/archive_rom_repository.dart';
import '../../services/gamepad/gamepad_navigation_manager.dart';
import '../../services/screenscraper_service.dart';
import '../../utils/gamepad_nav.dart';
import '../../utils/ra_compatibility_labels.dart';

Future<void> openRomDownloader(BuildContext context) => Navigator.of(context)
    .push<void>(MaterialPageRoute(builder: (_) => const RomDownloaderScreen()));

class RomDownloaderScreen extends StatefulWidget {
  const RomDownloaderScreen({super.key});

  @override
  State<RomDownloaderScreen> createState() => _RomDownloaderScreenState();
}

typedef _Source = ({String item, String system, bool enabled});
typedef _Job = ({String item, String name, String system, String destination});

class _RomDownloaderScreenState extends State<RomDownloaderScreen> {
  static const _prefix = 'romDownloader.v1.';
  final _layer = 'rom-downloader';
  final _search = TextEditingController();
  final _url = TextEditingController();
  final _searchFocus = FocusNode();
  final _urlFocus = FocusNode();
  final _scroll = ScrollController();
  final _files = <String, List<ArchiveRomFile>>{};
  final _errors = <String, String>{};
  final _statuses = <String, RaCompatibilityStatus>{};
  final _selected = <String>{};
  final _wishlist = <String>{};
  final _queue = <_Job>[];
  late final GamepadNavigation _navigation;
  SharedPreferences? _prefs;
  List<_Source> _sources = [];
  final _library = <String, DatabaseGameModel>{};
  List<SystemModel> _systems = [];
  List<String> _destinations = [];
  String? _system;
  String? _destination;
  String? _status;
  HttpClient? _client;
  bool _busy = false;
  bool _manage = false;
  bool _reverse = false;
  int _filter = 0;
  int _focus = 0;
  int _received = 0;
  int _total = 0;
  int _startedBytes = 0;
  double _speed = 0;
  DateTime? _lastProgress;
  final _transferTime = Stopwatch();
  bool _paused = false;
  bool _authorized = false;
  List<Widget> _rows = [];
  List<VoidCallback?> _actions = [];

  String _label(String key) => key.getString(context);
  String _key(ArchiveRomFile file) => file.uri.toString();

  @override
  void initState() {
    super.initState();
    _navigation = GamepadNavigation(
      onNavigateUp: () => _move(-1),
      onNavigateDown: () => _move(1),
      onLeftTrigger: () => _move(-7),
      onRightTrigger: () => _move(7),
      onSelectItem: () {
        if (_actions.isNotEmpty) _actions[_focus]?.call();
      },
      isTextFieldFocused: () => _searchFocus.hasFocus || _urlFocus.hasFocus,
      onBack: () {
        if (_searchFocus.hasFocus || _urlFocus.hasFocus) {
          FocusManager.instance.primaryFocus?.unfocus();
        } else if (!_busy) {
          Navigator.of(context).maybePop();
        }
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _navigation.initialize();
      GamepadNavigationManager.pushLayer(
        _layer,
        onActivate: _navigation.activate,
        onDeactivate: _navigation.deactivate,
      );
    });
    _load();
  }

  @override
  void dispose() {
    _client?.close(force: true);
    GamepadNavigationManager.popLayer(_layer);
    _navigation.dispose();
    _scroll.dispose();
    _searchFocus.dispose();
    _urlFocus.dispose();
    _search.dispose();
    _url.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final provider = context.read<SqliteConfigProvider>();
    _prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final stored = _prefs!.getStringList('${_prefix}sources');
    _sources = stored == null
        ? ArchiveRomRepository.sources.entries
              .map(
                (entry) =>
                    (item: entry.key, system: entry.value, enabled: true),
              )
              .toList()
        : [
            for (final row in stored.map(
              (value) => (jsonDecode(value) as List),
            ))
              (
                item: row[0] as String,
                system: row[1] as String,
                enabled: row[2] as bool,
              ),
          ];
    _wishlist.addAll(_prefs!.getStringList('${_prefix}wishlist') ?? []);
    for (final row in (_prefs!.getStringList('${_prefix}queue') ?? []).map(
      (value) => jsonDecode(value) as List,
    )) {
      _queue.add((
        item: row[0] as String,
        name: row[1] as String,
        system: row[2] as String,
        destination: row[3] as String,
      ));
    }
    _systems =
        provider.availableSystems
            .where((system) => system.extensions.isNotEmpty)
            .toList()
          ..sort((a, b) => a.realName.compareTo(b.realName));
    for (final source in _sources) {
      final cached = _prefs!.getString('${_prefix}metadata.${source.item}');
      if (cached == null) continue;
      try {
        _files[source.item] = ArchiveRomRepository.parse(source.item, cached);
      } on FormatException catch (error) {
        _errors[source.item] = error.message;
      }
    }
    await _refreshLibrary();
    if (mounted) await _chooseSystem(_categories.firstOrNull);
  }

  Future<void> _refreshLibrary() async {
    final games = await GameRepository.getAllGames();
    _library
      ..clear()
      ..addEntries(
        games.map(
          (game) => MapEntry(
            '${game.systemFolderName}/${p.basename(game.romPath).toLowerCase()}',
            game,
          ),
        ),
      );
  }

  Set<String> _sourceSystems(_Source source) => {
    if (source.system.isNotEmpty) source.system,
    if (source.item == ArchiveRomRepository.mixedItem && source.system.isEmpty)
      ...ArchiveRomRepository.mixedDirectories.values,
  };

  List<String> get _categories =>
      {
          for (final source in _sources)
            if (source.enabled) ..._sourceSystems(source),
        }.where((id) => _model(id) != null).toList()
        ..sort((a, b) => _model(a)!.realName.compareTo(_model(b)!.realName));

  SystemModel? _model(String? id) =>
      _systems.where((system) => system.folderName == id).firstOrNull;

  Future<void> _chooseSystem(String? system) async {
    final model = _model(system);
    final destinations = model == null
        ? <String>[]
        : await ArchiveRomRepository.destinations(
            model,
            await ConfigRepository.getUserRomFolders(),
          );
    if (!mounted) return;
    setState(() {
      _system = system;
      _destinations = destinations;
      _destination = destinations.length == 1 ? destinations.single : null;
      _selected.clear();
    });
  }

  Future<void> _refresh(Iterable<_Source> sources) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      for (final source in sources) {
        try {
          final data = await ArchiveRomRepository.fetchMetadata(source.item);
          _files[source.item] = ArchiveRomRepository.parse(source.item, data);
          await _prefs!.setString('${_prefix}metadata.${source.item}', data);
          _errors.remove(source.item);
        } catch (error) {
          _errors[source.item] = error.toString();
        }
        if (!mounted) break;
        setState(() {});
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveSources() async {
    await _prefs!.setStringList('${_prefix}sources', [
      for (final source in _sources)
        jsonEncode([source.item, source.system, source.enabled]),
    ]);
  }

  Future<void> _saveQueue() async {
    await _prefs!.setStringList('${_prefix}queue', [
      for (final job in _queue)
        jsonEncode([job.item, job.name, job.system, job.destination]),
    ]);
  }

  DatabaseGameModel? _installed(ArchiveRomFile file) =>
      _library['$_system/${file.filename.toLowerCase()}'];

  Future<void> _verifyLibrary() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      for (final game in _library.values.where(
        (game) => game.systemFolderName == _system,
      )) {
        if (!mounted) return;
        final result = await RetroAchievementsRepository.getRomCompatibility(
          game.romPath,
        );
        _statuses[game.romPath] = result.status;
      }
    } catch (error) {
      _status = error.toString();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _enqueue(List<ArchiveRomFile> files) async {
    final system = _system;
    final destination = _destination;
    if (_busy || system == null || destination == null || !_authorized) return;
    setState(() {
      for (final file in files.where(
        (file) => !file.restricted && _installed(file) == null,
      )) {
        final job = (
          item: file.item,
          name: file.name,
          system: system,
          destination: destination,
        );
        if (!_queue.contains(job)) _queue.add(job);
      }
      _selected.clear();
    });
    await _saveQueue();
    if (mounted) await _runQueue();
  }

  Future<void> _runQueue() async {
    if (_busy || !_authorized || _queue.isEmpty) return;
    final provider = context.read<SqliteConfigProvider>();
    final database = context.read<SqliteDatabaseProvider>();
    setState(() {
      _busy = true;
      _paused = false;
    });
    try {
      while (_queue.isNotEmpty && mounted && !_paused) {
        final job = _queue.first;
        final model = _model(job.system);
        final source = _sources
            .where((source) => source.item == job.item)
            .firstOrNull;
        if (model == null ||
            source?.enabled != true ||
            !_sourceSystems(source!).contains(job.system) ||
            !(await ArchiveRomRepository.destinations(
              model,
              await ConfigRepository.getUserRomFolders(),
            )).contains(job.destination)) {
          throw StateError(job.destination);
        }
        final file = _files[job.item]
            ?.where((file) => file.name == job.name)
            .firstOrNull;
        if (file == null ||
            file.restricted ||
            ArchiveRomRepository.mappedSystem(file, source.system) !=
                job.system ||
            !ArchiveRomRepository.supports(file, model)) {
          throw StateError(job.name);
        }
        if (!mounted || _paused) break;
        setState(() {
          _status = file.filename;
          _received = 0;
          _total = file.size;
        });
        _transferTime
          ..reset()
          ..start();
        _lastProgress = null;
        _speed = 0;
        void report(int received, int total) {
          if (!mounted) return;
          final now = DateTime.now();
          final prior = _lastProgress;
          if (prior == null) _startedBytes = received;
          if (prior != null &&
              received != total &&
              now.difference(prior).inMilliseconds < 200) {
            return;
          }
          _lastProgress = now;
          setState(() {
            _received = received;
            _total = total;
            _speed =
                (received - _startedBytes) *
                1000 /
                (_transferTime.elapsedMilliseconds + 1);
          });
        }

        void clientChanged(HttpClient? client) => _client = client;
        final grouped = ArchiveRomRepository.playlist(file);
        final output = grouped
            ? await ArchiveRomRepository.downloadPlaylist(
                file,
                job.destination,
                catalogue: _files[job.item]!,
                system: model,
                onProgress: report,
                onClient: clientChanged,
                paused: () => _paused,
              )
            : await ArchiveRomRepository.download(
                file,
                job.destination,
                onProgress: (received) => report(received, file.size),
                onClient: clientChanged,
              );
        final result = await provider.importRomSelection(
          model,
          grouped ? p.dirname(output) : output,
          folder: grouped,
        );
        if (result.added == 0 && result.existing == result.duplicates) {
          throw StateError(result.failures.firstOrNull ?? output);
        }
        _queue.removeAt(0);
        await _saveQueue();
        if (result.added > 0) {
          if (model.raId != null) {
            await RetroAchievementsRepository.getRomRaHash(output);
          }
          await ScreenScraperService.scrapeSingleGame(
            appSystemId: model.id!,
            romName: file.filename,
            systemFolder: model.primaryFolderName,
            romPath: output,
          );
        }
        await database.refresh();
        await _refreshLibrary();
        if (model.raId != null) {
          final compatibility =
              await RetroAchievementsRepository.getRomCompatibility(output);
          _statuses[output] = compatibility.status;
        }
        if (mounted) {
          setState(
            () =>
                _status = '${_label(AppLocale.romImported)} · ${file.filename}',
          );
        }
      }
    } catch (error) {
      if (!_paused) _status = error.toString();
    } finally {
      _transferTime.stop();
      if (mounted) {
        setState(() {
          _busy = false;
          _total = 0;
        });
      }
    }
  }

  Future<void> _cancelFirst() async {
    if (_busy || _queue.isEmpty) return;
    setState(() => _busy = true);
    try {
      final job = _queue.first;
      final file = _files[job.item]
          ?.where((file) => file.name == job.name)
          .firstOrNull;
      if (file != null) {
        await ArchiveRomRepository.discardPartial(file, job.destination);
      }
      _queue.removeAt(0);
      await _saveQueue();
    } catch (error) {
      _status = error.toString();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _progressSummary {
    String mib(num bytes) => (bytes / 1048576).toStringAsFixed(1);
    final transferred = '${mib(_received)} / ${mib(_total)} MiB';
    if (_speed <= 0 || _received >= _total) return transferred;
    final eta = Duration(seconds: ((_total - _received) / _speed).ceil());
    return '$transferred · ${mib(_speed)} MiB/s · ${eta.toString().split('.').first}';
  }

  void _move(int delta) {
    if (_rows.isEmpty) return;
    setState(() => _focus = (_focus + delta).clamp(0, _rows.length - 1));
    if (_scroll.hasClients) {
      final offset = _focus * 58.0;
      if (offset < _scroll.offset ||
          offset + 58 > _scroll.offset + _scroll.position.viewportDimension) {
        _scroll.jumpTo(
          (offset - 58).clamp(0.0, _scroll.position.maxScrollExtent),
        );
      }
    }
  }

  void _switchView() {
    setState(() {
      _manage = !_manage;
      _focus = 0;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _row(
    String title,
    VoidCallback? action, {
    String? detail,
    IconData? icon,
  }) {
    final index = _rows.length;
    _actions.add(action);
    _rows.add(
      ListTile(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: detail == null
            ? null
            : Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis),
        leading: icon == null ? null : Icon(icon),
        enabled: action != null,
        selected: index == _focus,
        selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
        onTap: action == null
            ? null
            : () {
                setState(() => _focus = index);
                action();
              },
      ),
    );
  }

  void _input(TextEditingController controller, FocusNode node, String label) {
    _actions.add(node.requestFocus);
    _rows.add(
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: TextField(
          controller: controller,
          focusNode: node,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: label,
            filled: _rows.length == _focus,
            isDense: true,
          ),
        ),
      ),
    );
  }

  void _sourceRows() {
    _input(_url, _urlFocus, _label(AppLocale.romRepositoryUrl));
    final id = ArchiveRomRepository.itemId(_url.text);
    _row(
      _label(AppLocale.romRepositoryAdd),
      _busy || id == null
          ? null
          : () {
              if (_sources.any((source) => source.item == id)) return;
              setState(
                () => _sources.add((item: id, system: '', enabled: true)),
              );
              _url.clear();
              _urlFocus.unfocus();
              _saveSources();
            },
      icon: Icons.add,
    );
    for (final (index, source) in _sources.indexed) {
      final mapping =
          _model(source.system)?.realName ??
          _label(AppLocale.romRepositoryUnmapped);
      final count = _files[source.item]?.length;
      _row(
        source.item,
        _busy || !source.enabled ? null : () => _refresh([source]),
        detail:
            _errors[source.item] ??
            (count == null ? _label(AppLocale.refresh) : '$count'),
        icon: Icons.refresh,
      );
      _row(
        mapping,
        _busy || _systems.isEmpty
            ? null
            : () {
                final next =
                    (_systems.indexWhere(
                          (system) => system.folderName == source.system,
                        ) +
                        1) %
                    _systems.length;
                setState(
                  () => _sources[index] = (
                    item: source.item,
                    system: _systems[next].folderName,
                    enabled: source.enabled,
                  ),
                );
                _saveSources();
                if (!_categories.contains(_system)) {
                  _chooseSystem(_categories.firstOrNull);
                }
              },
        icon: Icons.gamepad_outlined,
      );
      _row(
        _label(source.enabled ? AppLocale.enabled : AppLocale.disabled),
        _busy
            ? null
            : () {
                setState(
                  () => _sources[index] = (
                    item: source.item,
                    system: source.system,
                    enabled: !source.enabled,
                  ),
                );
                _saveSources();
                if (!_categories.contains(_system)) {
                  _chooseSystem(_categories.firstOrNull);
                }
              },
        icon: source.enabled ? Icons.toggle_on : Icons.toggle_off,
      );
      _row(
        _label(AppLocale.romRepositoryRemove),
        _busy
            ? null
            : () {
                setState(() {
                  _sources.removeAt(index);
                  _files.remove(source.item);
                  _errors.remove(source.item);
                  _focus = 0;
                });
                _saveSources();
                _prefs!.remove('${_prefix}metadata.${source.item}');
                if (!_categories.contains(_system)) {
                  _chooseSystem(_categories.firstOrNull);
                }
              },
        icon: Icons.remove_circle_outline,
      );
    }
  }

  void _browseRows() {
    final categories = _categories;
    final model = _model(_system);
    _row(
      model?.realName ?? _label(AppLocale.romRepositoryUnmapped),
      categories.isEmpty || _busy
          ? null
          : () {
              _chooseSystem(
                categories[(categories.indexOf(_system ?? '') + 1) %
                    categories.length],
              );
            },
      icon: Icons.gamepad_outlined,
    );
    final active = _sources
        .where(
          (source) =>
              source.enabled && _sourceSystems(source).contains(_system),
        )
        .toList();
    _row(
      _label(AppLocale.refresh),
      active.isEmpty || _busy ? null : () => _refresh(active),
      detail: active
          .map((source) => _errors[source.item])
          .whereType<String>()
          .firstOrNull,
      icon: Icons.refresh,
    );
    _input(_search, _searchFocus, _label(AppLocale.searchNameHint));
    final filters = [
      AppLocale.romDownloadAll,
      AppLocale.installed,
      AppLocale.romDownloadMissing,
      AppLocale.raCompatibilitySupported,
      AppLocale.raCompatibilityDifferent,
      AppLocale.romDownloadWishlist,
      AppLocale.romDownloadHacks,
      AppLocale.romDownloadTranslations,
      AppLocale.romDownloadHomebrew,
    ];
    _row(
      _label(filters[_filter]),
      () => setState(() => _filter = (_filter + 1) % filters.length),
      icon: Icons.filter_list,
    );
    _row(
      _label(AppLocale.romDownloadSort),
      () => setState(() => _reverse = !_reverse),
      icon: _reverse ? Icons.arrow_upward : Icons.arrow_downward,
    );
    _row(
      _label(AppLocale.raCompatibilityHome),
      _busy || model == null ? null : _verifyLibrary,
      icon: Icons.fact_check_outlined,
    );
    _row(
      _destination ?? _label(AppLocale.romDownloadDestination),
      _busy || _destinations.isEmpty
          ? null
          : () {
              setState(
                () => _destination =
                    _destinations[(_destinations.indexOf(_destination ?? '') +
                            1) %
                        _destinations.length],
              );
            },
      icon: Icons.folder_outlined,
    );

    final files =
        [
          if (model != null)
            for (final source in active)
              for (final file
                  in _files[source.item] ?? const <ArchiveRomFile>[])
                if (ArchiveRomRepository.mappedSystem(file, source.system) ==
                        _system &&
                    ArchiveRomRepository.supports(file, model))
                  file,
        ]..sort(
          (a, b) =>
              a.filename.toLowerCase().compareTo(b.filename.toLowerCase()) *
              (_reverse ? -1 : 1),
        );

    _row(
      _label(AppLocale.romDownloadAuthorization),
      _busy ? null : () => setState(() => _authorized = !_authorized),
      icon: _authorized ? Icons.check_box : Icons.check_box_outline_blank,
    );
    _row(
      '${_label(AppLocale.download)} (${_selected.length})',
      _busy || !_authorized || _destination == null || _selected.isEmpty
          ? null
          : () => _enqueue(
              files.where((file) => _selected.contains(_key(file))).toList(),
            ),
      icon: Icons.download,
    );
    if (_queue.isNotEmpty) {
      _row(
        '${_label(AppLocale.romDownloadQueue)} (${_queue.length})',
        !_busy && _authorized ? _runQueue : null,
        detail:
            '${p.posix.basename(_queue.first.name)} · ${_queue.first.destination}',
        icon: Icons.play_arrow,
      );
      _row(
        _label(AppLocale.cancel),
        _busy ? null : _cancelFirst,
        icon: Icons.cancel_outlined,
      );
    }
    if (_busy && _total > 0) {
      _row(_label(AppLocale.romDownloadPause), () {
        _paused = true;
        _client?.close(force: true);
      }, icon: Icons.pause);
    }

    final query = _search.text.trim().toLowerCase();
    for (final file in files) {
      final name = file.filename.toLowerCase();
      if (!name.contains(query)) continue;
      final game = _installed(file);
      final status = game == null ? null : _statuses[game.romPath];
      final id = _key(file);
      final visible = switch (_filter) {
        1 => game != null,
        2 => game == null,
        3 => status == RaCompatibilityStatus.supported,
        4 => status == RaCompatibilityStatus.differentRomRequired,
        5 => _wishlist.contains(id),
        6 =>
          parentSystemId(model!.folderName) != model.folderName ||
              RegExp(r'\b(hack|romhack)\b').hasMatch(name),
        7 => RegExp(r'\b(translation|translated)\b').hasMatch(name),
        8 => RegExp(r'\bhomebrew\b').hasMatch(name),
        _ => true,
      };
      if (!visible) continue;
      final detail = [
        '${(file.size / 1048576).toStringAsFixed(1)} MiB',
        if (game != null) _label(AppLocale.installed),
        if (file.restricted) _label(AppLocale.romDownloadRestricted),
        if (status != null)
          '${_label(AppLocale.installed)} · ${_label(status.labelKey)}'
        else
          _label(RaCompatibilityStatus.unknown.labelKey),
        if (status == RaCompatibilityStatus.supported &&
            game?.raNumAchievements != null)
          '${game!.raNumAchievements} ★',
      ].join(' · ');
      _row(
        game?.displayTitle ?? file.filename,
        file.restricted || game != null || _busy
            ? null
            : () {
                setState(() {
                  if (!_selected.remove(id)) _selected.add(id);
                });
              },
        detail: detail,
        icon: _selected.contains(id)
            ? Icons.check_box
            : Icons.videogame_asset_outlined,
      );
      _row(_label(AppLocale.romDownloadWishlist), () {
        setState(() {
          if (!_wishlist.remove(id)) _wishlist.add(id);
        });
        _prefs!.setStringList('${_prefix}wishlist', _wishlist.toList());
      }, icon: _wishlist.contains(id) ? Icons.star : Icons.star_outline);
    }
  }

  @override
  Widget build(BuildContext context) {
    _rows = [];
    _actions = [];
    if (_prefs != null) {
      _row(
        _label(_manage ? AppLocale.back : AppLocale.romRepositories),
        _busy ? null : _switchView,
        icon: Icons.settings_outlined,
      );
      if (_manage) {
        _sourceRows();
      } else {
        _browseRows();
      }
    }
    if (_rows.isNotEmpty) _focus = _focus.clamp(0, _rows.length - 1);
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: Text(_label(AppLocale.romDownloader))),
        body: Column(
          children: [
            if (_status != null)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  _status!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            if (_busy)
              LinearProgressIndicator(
                value: _total == 0 ? null : _received / _total,
              ),
            if (_busy && _total > 0) Text(_progressSummary),
            Expanded(
              child: ListView.builder(
                controller: _scroll,
                itemExtent: 58,
                itemCount: _rows.length,
                itemBuilder: (_, index) => _rows[index],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
