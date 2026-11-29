import 'dart:io';

import 'package:path/path.dart' as p;

import '../../models/system_family.dart';
import '../retroarch_config_service.dart';

/// bsnes-jg's BS-X subsystem expects the memory pack first and the BIOS second.
class SatellaviewLaunch {
  /// Expose a direct boot choice alongside the installed core using the
  /// current system definition, including definitions from the update cache.
  static List<dynamic> withDirectBoot(String systemId, List<dynamic> players) {
    if (!const {'snes', 'sfc', 'satellaview'}.contains(systemId)) {
      return players;
    }
    final id = '$systemId.ra.bsnes-jg';
    if (players.any((player) => player['unique_id'] == '$id-direct')) {
      return players;
    }
    final bsnes = players
        .where((player) => player['unique_id'] == id)
        .firstOrNull;
    final linux = bsnes?['platforms']?['linux'];
    if (linux is! Map<String, dynamic>) return players;
    return <Map<String, dynamic>>[
      ...players.cast<Map<String, dynamic>>(),
      {
        'name': '${bsnes['name']} (Direct Boot)',
        'unique_id': '$id-direct',
        'extensions': ['bs', 'bsx'],
        'is_retroachievements_compatible':
            bsnes['is_retroachievements_compatible'],
        'platforms': {'linux': linux},
      },
    ];
  }

  static bool isMemoryPack(String systemId, String? romPath) =>
      const {'snes', 'sfc', 'satellaview'}.contains(parentSystemId(systemId)) &&
      romPath != null &&
      const {'.bs', '.bsx'}.contains(p.extension(romPath).toLowerCase());

  static bool usesSubsystem(
    String systemId,
    String? romPath,
    String? emulator,
  ) =>
      Platform.isLinux &&
      isMemoryPack(systemId, romPath) &&
      (emulator?.endsWith('.ra.bsnes-jg') ?? false);

  static List<String> subsystemArguments(
    List<String> args,
    String romPath,
    String biosPath,
  ) {
    final index = args.lastIndexOf(romPath);
    if (index < 0) {
      throw ArgumentError.value(romPath, 'romPath', 'Missing launch content');
    }
    return [
      ...args.take(index),
      '--subsystem',
      'bsx',
      romPath,
      biosPath,
      ...args.skip(index + 1),
    ];
  }

  static Future<String> biosPath(String executable) async {
    final config = await RetroArchConfigService().findLinuxConfigForExecutable(
      executable,
    );
    final directory = config?.systemDirectory;
    if (directory != null) {
      for (final name in const [
        'BS-X.sfc',
        'BS Satellaview BS-X (BIOS).smc',
        'BS-X.bin',
      ]) {
        final file = File(p.join(directory, name));
        if (await file.exists() &&
            const {1048576, 1049088}.contains(await file.length())) {
          return file.path;
        }
      }
    }
    throw FileSystemException(
      'BS-X BIOS is missing from the RetroArch system directory',
      directory,
    );
  }
}
