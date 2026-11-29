import 'package:flutter_test/flutter_test.dart';
import 'package:neostation/services/game/satellaview_launch.dart';

void main() {
  test(
    'BS-X memory pack precedes the BIOS while preserving other arguments',
    () {
      const rom = '/roms/BS Fire Emblem.bs';
      const bios = '/bios/BS-X.sfc';
      expect(SatellaviewLaunch.isMemoryPack('snes-hacks', rom), isTrue);
      expect(SatellaviewLaunch.isMemoryPack('snes', '/roms/SNES.sfc'), isFalse);
      expect(
        SatellaviewLaunch.subsystemArguments(
          ['-L', 'bsnes-jg_libretro.so', rom],
          rom,
          bios,
        ),
        ['-L', 'bsnes-jg_libretro.so', '--subsystem', 'bsx', rom, bios],
      );
    },
  );
}
