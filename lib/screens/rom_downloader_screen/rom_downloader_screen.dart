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
import '../../services/config_service.dart';
import '../../services/retro_achievements_service.dart';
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
  final _systemControl = GlobalKey();
  static const _toolbarHeight = 58.0;
  static const _cardHeight = 250.0;
  int _columns = 4;
  int get _toolbarColumns => _manage ? 1 : 3;
  final _covers = <int, Future<Uri?>>{};
  Map<String, ({int id, String? icon})> _artwork = {};
  String _raKey = '';
  List<Widget> _rows = [];
  final _cards = <ArchiveRomFile>[];
  List<VoidCallback?> _actions = [];

  String _label(String key) => key.getString(context);
  String _key(ArchiveRomFile file) => file.uri.toString();

  @override
  void initState() {
    super.initState();
    _navigation = GamepadNavigation(
      onNavigateUp: () => _moveVertical(-1),
      onNavigateDown: () => _moveVertical(1),
      onNavigateLeft: () => _move(-1),
      onNavigateRight: () => _move(1),
      onFavorite: () {
        final index = _focus - _rows.length;
        if (index >= 0 && index < _cards.length) _toggleWishlist(_cards[index]);
      },
      onLeftTrigger: () => _move(-7),
      onRightTrigger: () => _move(7),
      onSelectItem: () {
        if (_focus < _actions.length) {
          _actions[_focus]?.call();
        } else if (_focus - _rows.length < _cards.length) {
          _toggleSelection(_cards[_focus - _rows.length]);
        }
      },
      isTextFieldFocused: () => _searchFocus.hasFocus || _urlFocus.hasFocus,
      onBack: () {
        if (_searchFocus.hasFocus || _urlFocus.hasFocus) {
          FocusManager.instance.primaryFocus?.unfocus();
        } else if (!_busy && _manage) {
          _switchView();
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
    _raKey = await RetroAchievementsRepository.getRAApiKey() ?? '';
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

  Future<List<String>> _folders(SystemModel model) async =>
      ArchiveRomRepository.preferredDestinations(
        model,
        await ConfigRepository.getUserRomFolders(),
        p.join(ConfigService.getRealHomePath(), 'Documents', 'Roms'),
      );

  Future<void> _chooseSystem(String? system) async {
    final model = _model(system);
    final destinations = model == null ? <String>[] : await _folders(model);
    final artwork = <String, ({int id, String? icon})>{};
    final ambiguous = <String>{};
    if (model?.raId case final id?) {
      for (final game
          in await RetroAchievementsRepository.downloaderArtworkCatalogue(id)) {
        final title = ArchiveRomRepository.artworkTitle(game.title);
        final existing = artwork[title];
        if (existing != null && existing.id != game.id) ambiguous.add(title);
        artwork[title] = (id: game.id, icon: game.icon);
      }
      ambiguous.forEach(artwork.remove);
    }
    if (!mounted) return;
    setState(() {
      _system = system;
      _artwork = artwork;
      _destinations = destinations;
      _destination = destinations.firstOrNull;
      _selected.clear();
    });
  }

  Future<void> _chooseMenu(
    List<String> values,
    String? current,
    String Function(String) label,
  ) async {
    if (values.isEmpty) return;
    final anchor = _systemControl.currentContext?.findRenderObject();
    final menuPosition = anchor is RenderBox
        ? anchor.localToGlobal(Offset(0, anchor.size.height))
        : const Offset(24, 76);
    final selected = await showDialog<String>(
      context: context,
      builder: (_) => _DownloaderMenu(
        values: values,
        current: current,
        label: label,
        position: menuPosition,
      ),
    );
    if (!mounted || selected == null) return;
    await _chooseSystem(selected);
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
            !(await _folders(model)).contains(job.destination)) {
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
        await Directory(job.destination).create();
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

  void _moveVertical(int direction) {
    final toolbar = _rows.length;
    if (_focus < toolbar) {
      final next = _focus + direction * _toolbarColumns;
      _move(next >= toolbar ? toolbar - _focus : next - _focus);
    } else {
      final next = _focus + direction * _columns;
      _move(next < toolbar ? toolbar - 1 - _focus : next - _focus);
    }
  }

  void _move(int delta) {
    final count = _rows.length + _cards.length;
    if (count == 0) return;
    setState(() => _focus = (_focus + delta).clamp(0, count - 1));
    if (!_scroll.hasClients) return;
    final inToolbar = _focus < _rows.length;
    final toolbarExtent =
        (_rows.length / _toolbarColumns).ceil() * _toolbarHeight;
    final height = inToolbar ? _toolbarHeight : _cardHeight;
    final offset = inToolbar
        ? (_focus ~/ _toolbarColumns) * _toolbarHeight
        : toolbarExtent +
              ((_focus - _rows.length) ~/ _columns) * (_cardHeight + 10);
    final viewport = _scroll.position.viewportDimension;
    final visibleOffset = offset < _scroll.offset
        ? offset
        : offset + height > _scroll.offset + viewport
        ? offset + height - viewport
        : _scroll.offset;
    _scroll.jumpTo(visibleOffset.clamp(0.0, _scroll.position.maxScrollExtent));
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
    Key? key,
  }) {
    final index = _rows.length;
    final colors = Theme.of(context).colorScheme;
    final foreground = index == _focus
        ? colors.onPrimaryContainer
        : colors.onSurface;
    _actions.add(action);
    _rows.add(
      ListTile(
        key: key,
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: action == null
                ? foreground.withValues(alpha: 0.6)
                : foreground,
          ),
        ),

        subtitle: detail == null
            ? null
            : Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: foreground),
              ),
        leading: icon == null ? null : Icon(icon),
        enabled: action != null,
        selected: index == _focus,
        selectedTileColor: colors.primaryContainer,
        selectedColor: colors.onPrimaryContainer,
        textColor: colors.onSurface,
        iconColor: colors.onSurfaceVariant,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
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
          style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
          decoration: InputDecoration(
            labelText: label,
            filled: _rows.length == _focus,
            fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
            labelStyle: TextStyle(
              color: Theme.of(context).colorScheme.onSurface,
            ),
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
          : () => _chooseMenu(
              categories,
              _system,
              (id) => _model(id)?.realName ?? id,
            ),
      icon: Icons.arrow_drop_down_circle_outlined,
      key: _systemControl,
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
      _cards.add(file);
    }
  }

  void _toggleSelection(ArchiveRomFile file) {
    if (_busy || file.restricted || _installed(file) != null) return;
    final id = _key(file);
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  void _toggleWishlist(ArchiveRomFile file) {
    final id = _key(file);
    setState(() {
      if (!_wishlist.remove(id)) _wishlist.add(id);
    });
    _prefs!.setStringList('${_prefix}wishlist', _wishlist.toList());
  }

  Widget _card(int index) {
    final file = _cards[index];
    final colors = Theme.of(context).colorScheme;
    final focused = _focus == _rows.length + index;
    final selected = _selected.contains(_key(file));
    final game = _installed(file);
    final status = game == null ? null : _statuses[game.romPath];
    final name = p.basenameWithoutExtension(file.filename);
    final artwork = _artwork[ArchiveRomRepository.artworkTitle(name)];
    final gameId = game?.idRa ?? artwork?.id;
    final icon = RetroAchievementsService.artworkUri(artwork?.icon);
    final foreground = focused ? colors.onPrimaryContainer : colors.onSurface;
    Widget placeholder() =>
        Icon(Icons.videogame_asset_outlined, color: foreground, size: 38);
    Widget fallback() => icon == null
        ? placeholder()
        : Image.network(
            icon.toString(),
            fit: BoxFit.contain,
            cacheWidth: 224,
            errorBuilder: (_, _, _) => placeholder(),
          );
    final cover = gameId == null || _raKey.isEmpty
        ? null
        : _covers.putIfAbsent(
            gameId,
            () => RetroAchievementsService.getBoxArtUri(gameId, apiKey: _raKey),
          );
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      color: focused ? colors.primaryContainer : colors.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: focused
              ? colors.primary
              : selected
              ? colors.secondary
              : colors.outlineVariant,
          width: focused || selected ? 2 : 1,
        ),
      ),
      child: InkWell(
        onTap: () {
          setState(() => _focus = _rows.length + index);
          _toggleSelection(file);
        },
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Center(
                      child: cover == null
                          ? fallback()
                          : FutureBuilder<Uri?>(
                              future: cover,
                              builder: (_, snapshot) => snapshot.data == null
                                  ? fallback()
                                  : Image.network(
                                      snapshot.data.toString(),
                                      fit: BoxFit.contain,
                                      cacheWidth: 384,
                                      errorBuilder: (_, _, _) => fallback(),
                                    ),
                            ),
                    ),
                    Align(
                      alignment: Alignment.topRight,
                      child: IconButton(
                        tooltip: _label(AppLocale.romDownloadWishlist),
                        color: foreground,
                        icon: Icon(
                          _wishlist.contains(_key(file))
                              ? Icons.star
                              : Icons.star_border,
                        ),
                        onPressed: () => _toggleWishlist(file),
                      ),
                    ),
                    if (selected)
                      Align(
                        alignment: Alignment.topLeft,
                        child: Icon(Icons.check_circle, color: foreground),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text(
                game?.displayTitle ?? name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: foreground,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                [
                  '${(file.size / 1048576).toStringAsFixed(1)} MiB',
                  if (file.restricted)
                    _label(AppLocale.romDownloadRestricted)
                  else if (game != null)
                    _label(AppLocale.installed),
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: foreground, fontSize: 12),
              ),
              Text(
                _label((status ?? RaCompatibilityStatus.unknown).labelKey),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: foreground, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    _rows = [];
    _cards.clear();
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
    if (_rows.isNotEmpty) {
      _focus = _focus.clamp(0, _rows.length + _cards.length - 1);
    }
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
              child: LayoutBuilder(
                builder: (context, constraints) {
                  _columns = (constraints.maxWidth ~/ 200).clamp(2, 6);
                  return CustomScrollView(
                    controller: _scroll,
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        sliver: SliverGrid(
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: _toolbarColumns,
                                mainAxisExtent: _toolbarHeight,
                                crossAxisSpacing: 8,
                              ),
                          delegate: SliverChildListDelegate(_rows),
                        ),
                      ),
                      if (_cards.isNotEmpty)
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
                          sliver: SliverGrid.builder(
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: _columns,
                                  mainAxisExtent: _cardHeight,
                                  mainAxisSpacing: 10,
                                  crossAxisSpacing: 10,
                                ),
                            itemCount: _cards.length,
                            itemBuilder: (_, index) => _card(index),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DownloaderMenu extends StatefulWidget {
  const _DownloaderMenu({
    required this.values,
    required this.current,
    required this.label,
    required this.position,
  });

  final Offset position;
  final List<String> values;
  final String? current;
  final String Function(String) label;

  @override
  State<_DownloaderMenu> createState() => _DownloaderMenuState();
}

class _DownloaderMenuState extends State<_DownloaderMenu> {
  static const _extent = 52.0;
  late int _selected;
  late final ScrollController _scroll;
  late final GamepadNavigation _nav;
  late final String _layer = 'rom-downloader-menu-${identityHashCode(this)}';

  @override
  void initState() {
    super.initState();
    _selected = widget.values
        .indexOf(widget.current ?? '')
        .clamp(0, widget.values.length - 1);
    _scroll = ScrollController(initialScrollOffset: _selected * _extent);
    _nav = GamepadNavigation(
      onNavigateUp: () => _move(-1),
      onNavigateDown: () => _move(1),
      onLeftTrigger: () => _move(-7),
      onRightTrigger: () => _move(7),
      onBack: () => Navigator.of(context).pop(),
      onSelectItem: () => Navigator.of(context).pop(widget.values[_selected]),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _nav.initialize();
      GamepadNavigationManager.pushLayer(
        _layer,
        onActivate: _nav.activate,
        onDeactivate: _nav.deactivate,
        modal: true,
      );
    });
  }

  void _move(int delta) {
    setState(
      () => _selected = (_selected + delta).clamp(0, widget.values.length - 1),
    );
    if (!_scroll.hasClients) return;
    final offset = _selected * _extent;
    final viewport = _scroll.position.viewportDimension;
    if (offset < _scroll.offset ||
        offset + _extent > _scroll.offset + viewport) {
      _scroll.jumpTo(
        (offset - viewport / 2).clamp(0.0, _scroll.position.maxScrollExtent),
      );
    }
  }

  @override
  void dispose() {
    GamepadNavigationManager.popLayer(_layer);
    _nav.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Dialog(
      alignment: Alignment.topLeft,
      insetPadding: EdgeInsets.fromLTRB(
        widget.position.dx.clamp(
          12.0,
          (MediaQuery.sizeOf(context).width - 390).clamp(12.0, double.infinity),
        ),
        widget.position.dy.clamp(12.0, 110.0),
        12,
        12,
      ),
      child: SizedBox(
        width: 380,
        height: (widget.values.length * _extent).clamp(_extent, 390.0),
        child: ListView.builder(
          controller: _scroll,
          itemExtent: _extent,
          itemCount: widget.values.length,
          itemBuilder: (_, index) => ListTile(
            title: Text(widget.label(widget.values[index])),
            selected: index == _selected,
            selectedColor: colors.onPrimaryContainer,
            selectedTileColor: colors.primaryContainer,
            textColor: colors.onSurface,
            onTap: () => Navigator.of(context).pop(widget.values[index]),
          ),
        ),
      ),
    );
  }
}
