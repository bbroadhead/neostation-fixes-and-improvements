import 'dart:convert';
import 'dart:async';

import 'package:flutter/foundation.dart';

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
import '../../models/my_systems.dart';
import '../systems_screen/my_systems_section/system_card.dart';
import '../../providers/sqlite_config_provider.dart';
import '../../providers/sqlite_database_provider.dart';
import '../../repositories/config_repository.dart';
import '../../repositories/game_repository.dart';
import '../../repositories/retro_achievements_repository.dart';
import '../../services/archive_rom_repository.dart';
import '../../services/global_notification_service.dart';
import '../../services/rom_download_manager.dart';
import '../../services/rom_file_hash_index.dart';
import '../../services/config_service.dart';
import '../../services/retro_achievements_service.dart';
import '../../services/gamepad/gamepad_navigation_manager.dart';
import '../../services/screenscraper_service.dart';
import '../../utils/gamepad_nav.dart';
import '../../utils/ra_compatibility_labels.dart';
import '../../widgets/confirm_action_dialog.dart';
import '../../widgets/neo_glass.dart';

Future<void> openRomDownloader(BuildContext context, {bool queue = false}) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => RomDownloaderScreen(showQueue: queue)),
    );

class RomDownloaderScreen extends StatefulWidget {
  const RomDownloaderScreen({super.key, this.showQueue = false});

  final bool showQueue;

  @override
  State<RomDownloaderScreen> createState() => _RomDownloaderScreenState();
}

typedef _Source = ({
  String item,
  String system,
  String? directory,
  bool enabled,
});

bool _includes(_Source source, ArchiveRomFile file) =>
    file.item == source.item &&
    (source.directory == null || file.name.startsWith('${source.directory}/'));

Uri _sourceUri(_Source source) => ArchiveRomRepository.repositoryUri(
  source.item,
  directory: source.directory,
);
_Source _decodeSource(String value) {
  final row = jsonDecode(value) as List;
  return (
    item: row[0] as String,
    system: row[1] as String,
    enabled: row[2] as bool,
    directory: row.length < 4 ? null : row[3] as String?,
  );
}

List<_Source> _defaultSources() => [
  for (final entry in ArchiveRomRepository.sources.entries)
    if (entry.key != ArchiveRomRepository.mixedItem)
      (item: entry.key, system: entry.value, directory: null, enabled: true),
  for (final entry in ArchiveRomRepository.mixedDirectories.entries)
    (
      item: ArchiveRomRepository.mixedItem,
      system: entry.value,
      directory: entry.key,
      enabled: true,
    ),
];

List<_Source> _readSources(SharedPreferences prefs) {
  final stored = prefs.getStringList('romDownloader.v1.sources');
  if (stored == null) return _defaultSources();
  final result = <_Source>[];
  for (final value in stored) {
    try {
      final source = _decodeSource(value);
      if (source.item == ArchiveRomRepository.mixedItem &&
          source.system.isEmpty) {
        result.addAll(
          _defaultSources()
              .where((row) => row.item == source.item)
              .map(
                (row) => (
                  item: row.item,
                  system: row.system,
                  directory: row.directory,
                  enabled: source.enabled,
                ),
              ),
        );
      } else {
        result.add(source);
      }
    } catch (_) {
      // Keep the remaining valid repository settings.
    }
  }
  return result.toSet().toList();
}

Future<List<String>> _folders(SystemModel model) async =>
    ArchiveRomRepository.preferredDestinations(
      model,
      await ConfigRepository.getUserRomFolders(),
      p.join(ConfigService.getRealHomePath(), 'Documents', 'Roms'),
    );

void _configureDownloads(
  SqliteConfigProvider config,
  SqliteDatabaseProvider database,
  SharedPreferences prefs,
  String imported,
  String failed,
) {
  final parsed = <String, (String, List<ArchiveRomFile>)>{};
  RomDownloadManager.instance.configure(
    resolve: (id) async {
      final source = _readSources(prefs)
          .where(
            (source) =>
                source.item == id.item &&
                source.system == id.system &&
                (source.directory == null ||
                    id.name.startsWith('${source.directory}/')),
          )
          .firstOrNull;
      final model = config.availableSystems
          .where((model) => model.folderName == id.system)
          .firstOrNull;
      if (source == null ||
          model == null ||
          !(await _folders(model)).contains(id.destination)) {
        throw StateError(id.destination);
      }
      final key = 'romDownloader.v1.metadata.${id.item}';
      final data =
          prefs.getString(key) ??
          await ArchiveRomRepository.fetchMetadata(id.item);
      final prior = parsed[id.item];
      final catalogue = prior?.$1 == data
          ? prior!.$2
          : await compute(_parseCatalogue, (id.item, data));
      parsed[id.item] = (data, catalogue);
      final file = catalogue.where((file) => file.name == id.name).firstOrNull;
      if (file == null ||
          file.restricted ||
          ArchiveRomRepository.mappedSystem(file, source.system) != id.system ||
          !ArchiveRomRepository.supports(file, model)) {
        throw StateError(id.name);
      }
      return (file: file, system: model, catalogue: catalogue);
    },
    import: (plan, output) async {
      final grouped = ArchiveRomRepository.playlist(plan.file);
      final result = await config.importRomSelection(
        plan.system,
        grouped ? p.dirname(output) : output,
        folder: grouped,
        background: true,
      );
      if (result.added == 0 && result.existing == result.duplicates) {
        throw StateError(result.failures.firstOrNull ?? output);
      }
      await database.loadGamesForSystem(plan.system.folderName);
      if (result.added > 0) unawaited(_scrapeDownload(plan, output, database));
    },
    finished: (task) {
      final success = task.state == RomDownloadState.completed;
      GlobalNotificationService().show(
        id: 'rom-download:${task.id.destination}:${task.id.name}',
        title: success ? imported : failed,
        message: p.posix.basename(task.id.name),
        type: success
            ? GlobalNotificationType.success
            : GlobalNotificationType.error,
      );
    },
  );
}

Future<void> _scrapeDownload(
  RomDownloadPlan plan,
  String output,
  SqliteDatabaseProvider database,
) async {
  try {
    if (plan.system.raId != null) {
      await RetroAchievementsRepository.getRomRaHash(output);
    }
    await ScreenScraperService.scrapeSingleGame(
      appSystemId: plan.system.id!,
      romName: plan.file.filename,
      systemFolder: plan.system.primaryFolderName,
      romPath: output,
    );
    await database.loadGamesForSystem(plan.system.folderName);
  } catch (error, stack) {
    FlutterError.reportError(
      FlutterErrorDetails(exception: error, stack: stack),
    );
  }
}

List<ArchiveRomFile> _parseCatalogue((String, String) item) =>
    ArchiveRomRepository.parse(item.$1, item.$2);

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
  final _fileCounts = <(String, String?), int>{};
  int _catalogueVersion = 0;
  int _cachedCatalogueVersion = -1;
  List<_Source> _cachedSources = [];
  List<ArchiveRomFile> _sortedFiles = [];
  final _statuses = <String, RaCompatibilityStatus>{};
  final _selected = <String>{};
  final _wishlist = <String>{};
  final _downloads = RomDownloadManager.instance;
  late final SqliteDatabaseProvider _database;
  Map<String, DatabaseGameModel> _hashes = {};
  int _hashGeneration = 0;
  late bool _showQueue;
  final _downloadStates = <String, RomDownloadState>{};
  late final GamepadNavigation _navigation;
  SharedPreferences? _prefs;
  List<_Source> _sources = [];
  final _library = <String, DatabaseGameModel>{};
  List<SystemModel> _systems = [];
  List<String> _destinations = [];
  String? _system;
  String? _destination;
  String? _status;
  bool _busy = false;
  bool _manage = false;
  String? _repositorySystem;
  List<String> _repositorySystems = [];
  bool get _repositoryGrid => _manage && _repositorySystem == null;
  int get _gridCount =>
      _repositoryGrid ? _repositorySystems.length : _cards.length;
  double get _gridCardHeight => _repositoryGrid ? 220 : _cardHeight;
  bool _reverse = false;
  int _filter = 0;
  int _focus = 0;
  bool _authorized = false;
  final _systemControl = GlobalKey();
  static const _toolbarHeight = 58.0;
  static const _cardHeight = 250.0;
  int _columns = 4;
  int get _toolbarColumns => _manage || _showQueue ? 1 : 3;
  final _covers = <int, Future<Uri?>>{};
  Map<String, ({int id, String? icon})> _artwork = {};
  String _raKey = '';
  List<Widget> _rows = [];
  final _cards = <ArchiveRomFile>[];
  final _rowGroups = <(int, int)>[];
  int _groupStart = 0;
  bool _confirmingRemoval = false;
  List<VoidCallback?> _actions = [];

  String _label(String key) => key.getString(context);
  String _key(ArchiveRomFile file) => file.uri.toString();

  @override
  void initState() {
    super.initState();
    _showQueue = widget.showQueue;
    _database = context.read<SqliteDatabaseProvider>();
    _database.addListener(_refreshLibrary);
    _downloads.addListener(_queueChanged);
    _navigation = GamepadNavigation(
      canHandleInput: () =>
          mounted && ModalRoute.of(context)?.isCurrent == true,
      onNavigateUp: () => _moveVertical(-1),
      onNavigateDown: () => _moveVertical(1),
      onNavigateLeft: () => _move(-1),
      onNavigateRight: () => _move(1),
      onFavorite: () {
        final index = _focus - _rows.length;
        if (index < 0 || index >= _gridCount) return;
        if (_repositoryGrid) {
          _openRepositorySystem(_repositorySystems[index]);
        } else {
          _toggleWishlist(_cards[index]);
        }
      },
      onLeftTrigger: () => _move(-7),
      onRightTrigger: () => _move(7),
      onSelectItem: () {
        if (_focus < _actions.length) {
          _actions[_focus]?.call();
        } else {
          final index = _focus - _rows.length;
          if (index >= _gridCount) return;
          if (_repositoryGrid) {
            _openRepositorySystem(_repositorySystems[index]);
          } else {
            _toggleSelection(_cards[index]);
          }
        }
      },
      isTextFieldFocused: () => _searchFocus.hasFocus || _urlFocus.hasFocus,
      onBack: () {
        if (_searchFocus.hasFocus || _urlFocus.hasFocus) {
          FocusManager.instance.primaryFocus?.unfocus();
        } else {
          _back();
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
      unawaited(_load());
    });
  }

  @override
  void dispose() {
    _downloads.removeListener(_queueChanged);
    _database.removeListener(_refreshLibrary);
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
    final imported = _label(AppLocale.romImported);
    final failed = _label(AppLocale.rommDownloadFailed);
    _prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    _configureDownloads(provider, _database, _prefs!, imported, failed);
    await _downloads.load();
    _raKey = await RetroAchievementsRepository.getRAApiKey() ?? '';
    if (!mounted) return;
    _sources = _readSources(_prefs!);
    _wishlist.addAll(_prefs!.getStringList('${_prefix}wishlist') ?? []);
    _systems =
        provider.availableSystems
            .where((system) => system.extensions.isNotEmpty)
            .toList()
          ..sort((a, b) => a.realName.compareTo(b.realName));
    await _chooseSystem(_categories.firstOrNull);
  }

  void _queueChanged() {
    if (!mounted) return;
    final updated = {
      for (final task in _downloads.tasks)
        if (task.id.system == _system)
          (ArchiveRomFile(
            item: task.id.item,
            name: task.id.name,
            size: 0,
            restricted: false,
          ).uri.toString()): task.state,
    };
    if (_showQueue || !mapEquals(updated, _downloadStates)) {
      setState(
        () => _downloadStates
          ..clear()
          ..addAll(updated),
      );
    }
  }

  void _back() {
    if (_manage && _repositorySystem != null) {
      _returnToRepositoryGrid();
    } else if (_manage || (_showQueue && !widget.showQueue)) {
      setState(() {
        _manage = false;
        _showQueue = false;
        _focus = 0;
      });
      if (_scroll.hasClients) _scroll.jumpTo(0);
    } else {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _refreshLibrary() async {
    final revision = ++_hashGeneration;
    final system = _system;
    final games = system == null
        ? const <DatabaseGameModel>[]
        : await GameRepository.loadGamesForSystem(system);
    if (!mounted || revision != _hashGeneration) return;
    final relevant = games.where((game) => game.systemFolderName == system);
    _library
      ..clear()
      ..addEntries(relevant.map((game) => MapEntry(game.romPath, game)));
    setState(() => _hashes = {});
    final sizes = {
      for (final source in _sources)
        if (source.enabled && source.system == system)
          for (final file in _files[source.item] ?? const <ArchiveRomFile>[])
            if (_includes(source, file) &&
                !ArchiveRomRepository.playlist(file) &&
                (file.sha1Hash != null || file.md5Hash != null))
              file.size,
    };
    if (sizes.isEmpty) return;
    final index = <String, DatabaseGameModel>{};
    for (final game in relevant) {
      final hashes = await RomFileHashIndex.hashes(game.romPath, sizes);
      if (!mounted || revision != _hashGeneration) return;
      for (final hash in hashes) {
        index[hash] = game;
      }
      if (hashes.isNotEmpty && index.length % 24 < hashes.length) {
        setState(() => _hashes = Map.of(index));
      }
    }
    setState(() => _hashes = index);
  }

  List<String> get _categories =>
      {
          for (final source in _sources)
            if (source.enabled) source.system,
        }.where((id) => _model(id) != null).toList()
        ..sort((a, b) => _model(a)!.realName.compareTo(_model(b)!.realName));

  SystemModel? _model(String? id) =>
      _systems.where((system) => system.folderName == id).firstOrNull;

  int _systemGeneration = 0;

  Future<void> _chooseSystem(String? system) async {
    final revision = ++_systemGeneration;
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
    if (!mounted || revision != _systemGeneration) return;
    setState(() {
      _system = system;
      _hashes = {};
      _artwork = artwork;
      _destinations = destinations;
      _destination = destinations.firstOrNull;
      _selected.clear();
    });
    _queueChanged();
    if (!_showQueue) {
      await _refresh(
        _sources.where((source) => source.enabled && source.system == system),
        cached: true,
      );
    }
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

  Future<void> _refresh(
    Iterable<_Source> sources, {
    bool cached = false,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      for (final source in sources.toList()) {
        if (cached && _files.containsKey(source.item)) continue;
        try {
          final key = '${_prefix}metadata.${source.item}';
          final data =
              (cached ? _prefs!.getString(key) : null) ??
              await ArchiveRomRepository.fetchMetadata(source.item);
          _files[source.item] = await compute(_parseCatalogue, (
            source.item,
            data,
          ));
          _catalogueVersion++;
          final parsedFiles = _files[source.item]!;
          _fileCounts[(source.item, null)] = parsedFiles.length;
          for (final directory in ArchiveRomRepository.mixedDirectories.keys) {
            if (source.item != ArchiveRomRepository.mixedItem) break;
            _fileCounts[(source.item, directory)] = parsedFiles
                .where((file) => file.name.startsWith('$directory/'))
                .length;
          }
          await _prefs!.setString('${_prefix}metadata.${source.item}', data);
          _errors.remove(source.item);
        } catch (error) {
          _errors[source.item] = error.toString();
        }
        if (!mounted) break;
        setState(() {});
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        unawaited(_refreshLibrary());
      }
    }
  }

  Future<void> _saveSources() async {
    await _prefs!.setStringList('${_prefix}sources', [
      for (final source in _sources)
        jsonEncode([
          source.item,
          source.system,
          source.enabled,
          source.directory,
        ]),
    ]);
  }

  DatabaseGameModel? _installed(ArchiveRomFile file) {
    // The playlist's bytes alone cannot establish the identity of its discs.
    if (ArchiveRomRepository.playlist(file)) return null;
    return (file.sha1Hash == null ? null : _hashes['sha1:${file.sha1Hash}']) ??
        (file.md5Hash == null ? null : _hashes['md5:${file.md5Hash}']);
  }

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

  void _enqueue(List<ArchiveRomFile> files) {
    final system = _system;
    final destination = _destination;
    if (_busy || system == null || destination == null || !_authorized) return;
    _downloads.enqueue([
      for (final file in files)
        if (!file.restricted && _installed(file) == null)
          (
            (
              item: file.item,
              name: file.name,
              system: system,
              destination: destination,
            ),
            file.size,
          ),
    ]);
    setState(_selected.clear);
  }

  String _downloadStatus(RomDownloadState state) => switch (state) {
    RomDownloadState.queued => AppLocale.romDownloadQueue,
    RomDownloadState.downloading => AppLocale.rommDownloading,
    RomDownloadState.importing => AppLocale.rommDownloading,
    RomDownloadState.paused => AppLocale.romDownloadPause,
    RomDownloadState.completed => AppLocale.romImported,
    RomDownloadState.failed => AppLocale.rommDownloadFailed,
    RomDownloadState.canceled => AppLocale.rommDownloadCancelled,
  };

  void _queueRows() {
    if (_downloads.tasks.isEmpty) {
      _row(_label(AppLocale.noGamesAvailable), null);
    }
    if (_downloads.tasks.any(
      (task) =>
          task.state == RomDownloadState.paused ||
          task.state == RomDownloadState.failed,
    )) {
      _row(
        _label(AppLocale.romDownloadAuthorization),
        () => setState(() => _authorized = !_authorized),
        icon: _authorized ? Icons.check_box : Icons.check_box_outline_blank,
      );
    }
    _groupStart = _rows.length;
    for (final task in _downloads.tasks) {
      final start = _rows.length;
      final status = _downloadStatus(task.state);
      String mib(num bytes) => (bytes / 1048576).toStringAsFixed(1);
      final percent = task.total == 0
          ? ''
          : '${(100 * task.received / task.total).floor()}% · ';
      _row(
        p.posix.basename(task.id.name),
        null,
        detail:
            task.error ??
            '${_label(status)} · $percent'
                '${mib(task.received)} / ${mib(task.total)} MiB'
                '${task.speed > 0 && task.pending ? ' · ${mib(task.speed)} MiB/s' : ''}',
        icon: switch (task.state) {
          RomDownloadState.completed => Icons.check_circle_outline,
          RomDownloadState.failed => Icons.error_outline,
          RomDownloadState.canceled => Icons.cancel_outlined,
          RomDownloadState.paused => Icons.pause_circle_outline,
          RomDownloadState.queued => Icons.schedule,
          _ => Icons.downloading,
        },
        progress: task.pending && task.total > 0
            ? (task.received / task.total).clamp(0, 1)
            : null,
      );
      if (task.state == RomDownloadState.queued ||
          task.state == RomDownloadState.downloading) {
        _row(
          _label(AppLocale.romDownloadPause),
          () => _downloads.pause(task),
          icon: Icons.pause,
        );
      }
      if (task.state == RomDownloadState.paused ||
          task.state == RomDownloadState.failed) {
        _row(
          _label(AppLocale.retry),
          _authorized ? () => _downloads.retry(task) : null,
          icon: Icons.refresh,
        );
      }
      if (task.state != RomDownloadState.completed &&
          task.state != RomDownloadState.canceled &&
          task.state != RomDownloadState.importing) {
        _row(
          _label(AppLocale.cancel),
          () => _downloads.cancel(task),
          icon: Icons.cancel_outlined,
        );
      }
      _rowGroups.add((start, _rows.length));
    }
  }

  void _moveVertical(int direction) {
    final toolbar = _rows.length;
    if (direction < 0 && _focus > 0 && _focus < _toolbarColumns) {
      _move(-_focus);
    } else if (_focus < toolbar) {
      final next = _focus + direction * _toolbarColumns;
      _move(next >= toolbar ? toolbar - _focus : next - _focus);
    } else {
      final next = _focus + direction * _columns;
      _move(next < toolbar ? toolbar - 1 - _focus : next - _focus);
    }
  }

  void _move(int delta) {
    final count = _rows.length + _gridCount;
    if (count == 0) return;
    setState(() => _focus = (_focus + delta).clamp(0, count - 1));
    if (!_scroll.hasClients) return;
    final inToolbar = _focus < _rows.length;
    final toolbarExtent =
        (_rows.length / _toolbarColumns).ceil() * _toolbarHeight;
    final height = inToolbar ? _toolbarHeight : _gridCardHeight;
    final offset = inToolbar
        ? (_focus ~/ _toolbarColumns) * _toolbarHeight
        : toolbarExtent +
              8 +
              ((_focus - _rows.length) ~/ _columns) * (_gridCardHeight + 10);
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
      _repositorySystem = null;
      _focus = 0;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _row(
    String title,
    VoidCallback? action, {
    String? detail,
    IconData? icon,
    double? progress,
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
        trailing: progress == null
            ? null
            : SizedBox(
                width: 84,
                child: LinearProgressIndicator(value: progress),
              ),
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
    final index = _rows.length;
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
            filled: index == _focus,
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

  String _repositoryName(String system) =>
      _model(system)?.realName ?? _label(AppLocale.romRepositoryUnmapped);

  Widget _repositoryCard(int index) {
    final system = _repositorySystems[index];
    final model = _model(system);
    void open() => _openRepositorySystem(system);
    return SystemCard(
      key: ValueKey(system),
      info: model == null
          ? SystemInfo(title: _repositoryName(system), folderName: system)
          : SystemInfo.fromSystemModel(model),
      isSelected: _focus == _rows.length + index,
      onTap: open,
      onLongPress: open,
      artworkInset: 8,
    );
  }

  void _openRepositorySystem(String system) {
    setState(() {
      _repositorySystem = system;
      _focus = 0;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _returnToRepositoryGrid() {
    final system = _repositorySystem;
    setState(() {
      _repositorySystem = null;
      _focus = 0;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_repositoryGrid || _repositorySystem != null) return;
      final index = _repositorySystems.indexOf(system ?? '');
      if (index >= 0) _move(_rows.length + index);
    });
  }

  void _repositoryToolbar() {
    _input(_url, _urlFocus, _label(AppLocale.romRepositoryUrl));
    final directory = ArchiveRomRepository.mixedDirectory(_url.text);
    final id = directory == null
        ? ArchiveRomRepository.itemId(_url.text)
        : ArchiveRomRepository.mixedItem;
    _row(
      _label(AppLocale.romRepositoryAdd),
      _busy || id == null
          ? null
          : () {
              final added = id == ArchiveRomRepository.mixedItem
                  ? _defaultSources().where(
                      (source) =>
                          source.item == id &&
                          (directory == null || source.directory == directory),
                    )
                  : [
                      (
                        item: id,
                        system: ArchiveRomRepository.sources[id] ?? '',
                        directory: null,
                        enabled: true,
                      ),
                    ];
              setState(() {
                for (final source in added) {
                  if (!_sources.any(
                    (current) =>
                        current.item == source.item &&
                        current.directory == source.directory,
                  )) {
                    _sources.add(source);
                  }
                }
              });
              _url.clear();
              _urlFocus.unfocus();
              _saveSources();
              if (_system == null) _chooseSystem(_categories.firstOrNull);
            },
      icon: Icons.add,
    );
  }

  void _sourceRows(String system) {
    _groupStart = _rows.length;
    for (final source in _sources.where((source) => source.system == system)) {
      final start = _rows.length;
      final index = _sources.indexOf(source);
      final mapping =
          _model(source.system)?.realName ??
          _label(AppLocale.romRepositoryUnmapped);
      final count = _fileCounts[(source.item, source.directory)];
      _row(
        _sourceUri(source).toString(),
        _busy || !source.enabled ? null : () => _refresh([source]),
        detail:
            _errors[source.item] ??
            (count == null ? _label(AppLocale.refresh) : '$count'),
        icon: Icons.refresh,
      );
      if (source.item != ArchiveRomRepository.mixedItem) {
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
                      directory: source.directory,
                      system: _systems[next].folderName,
                      enabled: source.enabled,
                    ),
                  );
                  _saveSources();
                  if (!_sources.any((entry) => entry.system == system)) {
                    _returnToRepositoryGrid();
                  }
                  if (!_categories.contains(_system)) {
                    _chooseSystem(_categories.firstOrNull);
                  }
                },
          icon: Icons.gamepad_outlined,
        );
      }
      _row(
        _label(source.enabled ? AppLocale.enabled : AppLocale.disabled),
        _busy
            ? null
            : () {
                setState(
                  () => _sources[index] = (
                    item: source.item,
                    directory: source.directory,
                    system: source.system,
                    enabled: !source.enabled,
                  ),
                );
                _saveSources();
                if (!_categories.contains(_system)) {
                  _chooseSystem(_categories.firstOrNull);
                } else if (source.system == _system) {
                  _refresh([source], cached: true);
                }
              },
        icon: source.enabled ? Icons.toggle_on : Icons.toggle_off,
      );
      _row(
        _label(AppLocale.romRepositoryRemove),
        _busy ? null : () => _removeSource(source),
        icon: Icons.remove_circle_outline,
      );
      _rowGroups.add((start, _rows.length));
    }
  }

  Future<void> _removeSource(_Source source) async {
    if (_confirmingRemoval) return;
    _confirmingRemoval = true;
    try {
      final confirmed = await ConfirmActionDialog.show(
        context,
        title: _label(AppLocale.romRepositoryRemove),
        body: _sourceUri(source).toString(),
        confirmLabel: _label(AppLocale.romRepositoryRemove),
        icon: Icons.remove_circle_outline,
      );
      if (!mounted || !confirmed) return;
      setState(() {
        _sources.remove(source);
        _focus = 0;
      });
      if (_repositorySystem == source.system &&
          !_sources.any((entry) => entry.system == source.system)) {
        _returnToRepositoryGrid();
      }
      await _saveSources();
      if (mounted && !_categories.contains(_system)) {
        await _chooseSystem(_categories.firstOrNull);
      } else if (mounted) {
        await _refreshLibrary();
      }
    } finally {
      _confirmingRemoval = false;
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
        .where((source) => source.enabled && source.system == _system)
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

    final sorted = _catalogueFiles(active, model);
    final files = _reverse ? sorted.reversed : sorted;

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
    _row(_label(AppLocale.romDownloadQueue), () {
      setState(() {
        _showQueue = true;
        _focus = 0;
      });
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }, icon: Icons.downloading);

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

  List<ArchiveRomFile> _catalogueFiles(
    List<_Source> active,
    SystemModel? model,
  ) {
    if (_cachedCatalogueVersion == _catalogueVersion &&
        listEquals(_cachedSources, active)) {
      return _sortedFiles;
    }
    _cachedCatalogueVersion = _catalogueVersion;
    _cachedSources = active;
    final unique = <String, ArchiveRomFile>{};
    if (model != null) {
      for (final source in active) {
        for (final file in _files[source.item] ?? const <ArchiveRomFile>[]) {
          if (!_includes(source, file) ||
              !ArchiveRomRepository.supports(file, model)) {
            continue;
          }
          final digest = file.sha1Hash ?? file.md5Hash ?? _key(file);
          final previous = unique[digest];
          if (previous == null || (previous.restricted && !file.restricted)) {
            unique[digest] = file;
          }
        }
      }
    }
    return _sortedFiles = unique.values.toList()
      ..sort(
        (a, b) => a.filename.toLowerCase().compareTo(b.filename.toLowerCase()),
      );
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
    final downloadState = _downloadStates[_key(file)];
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
                      alignment: Alignment.topLeft,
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
                    if (game != null)
                      Align(
                        alignment: Alignment.topRight,
                        child: Tooltip(
                          message: _label(AppLocale.installed),
                          child: CircleAvatar(
                            radius: 13,
                            backgroundColor: colors.primaryContainer,
                            foregroundColor: colors.onPrimaryContainer,
                            child: const Icon(Icons.check, size: 17),
                          ),
                        ),
                      ),
                    if (selected)
                      Align(
                        alignment: Alignment.bottomLeft,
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
                    _label(AppLocale.installed)
                  else if (downloadState != null)
                    _label(_downloadStatus(downloadState)),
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
    _rowGroups.clear();
    _groupStart = 0;
    _cards.clear();
    _actions = [];
    _row(_label(AppLocale.back), _back, icon: Icons.arrow_back);
    if (_prefs != null) {
      if (_showQueue) {
        _queueRows();
      } else if (_repositoryGrid) {
        _repositorySystems =
            _sources.map((source) => source.system).toSet().toList()..sort(
              (a, b) => _repositoryName(a).compareTo(_repositoryName(b)),
            );
        _repositoryToolbar();
      } else if (_manage) {
        _sourceRows(_repositorySystem!);
      } else {
        _row(
          _label(AppLocale.romRepositories),
          _switchView,
          icon: Icons.settings_outlined,
        );
        _browseRows();
      }
    }
    if (_rows.isNotEmpty) {
      _focus = _focus.clamp(0, _rows.length + _gridCount - 1);
    }
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text(
          _repositorySystem != null
              ? _repositoryName(_repositorySystem!)
              : _label(
                  _showQueue
                      ? AppLocale.romDownloadQueue
                      : _manage
                      ? AppLocale.romRepositories
                      : AppLocale.romDownloader,
                ),
        ),
      ),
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
          if (_busy || (_showQueue && _downloads.pendingCount > 0))
            LinearProgressIndicator(
              value: _showQueue ? _downloads.progress : null,
            ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                _columns = (constraints.maxWidth ~/ 200).clamp(1, 6);
                return CustomScrollView(
                  controller: _scroll,
                  slivers: [
                    if ((_manage && !_repositoryGrid) || _showQueue)
                      SliverPadding(
                        padding: EdgeInsets.symmetric(
                          horizontal: constraints.maxWidth > 960
                              ? (constraints.maxWidth - 920) / 2
                              : 14,
                        ),
                        sliver: SliverList(
                          delegate: SliverChildBuilderDelegate((_, index) {
                            if (index < _groupStart) {
                              return SizedBox(
                                height: _toolbarHeight,
                                child: _rows[index],
                              );
                            }
                            final (start, end) =
                                _rowGroups[index - _groupStart];
                            return NeoGlass(
                              cornerRadius: 14,
                              tint: Theme.of(context)
                                  .colorScheme
                                  .surfaceContainer,
                              child: Column(
                                children: [
                                  for (var row = start; row < end; row++)
                                    SizedBox(
                                      height: _toolbarHeight,
                                      child: _rows[row],
                                    ),
                                ],
                              ),
                            );
                          }, childCount: _rowGroups.length + _groupStart),
                        ),
                      )
                    else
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
                    if (!_manage &&
                        !_showQueue &&
                        !_busy &&
                        _prefs != null &&
                        _cards.isEmpty)
                      SliverToBoxAdapter(
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(_label(AppLocale.noGamesAvailable)),
                          ),
                        ),
                      ),
                    if (_gridCount > 0)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
                        sliver: SliverGrid.builder(
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: _columns,
                                mainAxisExtent: _gridCardHeight,
                                mainAxisSpacing: 10,
                                crossAxisSpacing: 10,
                              ),
                          itemCount: _gridCount,
                          itemBuilder: (_, index) => _repositoryGrid
                              ? _repositoryCard(index)
                              : _card(index),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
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
