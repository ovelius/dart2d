import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/weapons/abstractweapon.dart';
import 'package:dart2d/weapons/weapon_state.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:test/test.dart';

import 'lib/test_injector.dart';
import 'lib/test_lib.dart';

void main() {
  setUpAll(() {
    configureDependencies();
  });

  setUp(() {
    logOutputForTest();
    clearEnvironment();
  });

  tearDown(() {
    clearEnvironment();
  });

  group('Anvil Portal', () {
    test('registers as mystery weapon, draws icon, and builds network sprites',
        () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      final WeaponState ws = world.playerSprite!.weaponState!;
      final Weapon anvilPortal =
          ws.weapons.firstWhere((Weapon w) => w.name == 'Anvil Portal');
      expect(anvilPortal.isMysteryWeapon, isTrue);
      expect(modDisplayName(Mod.ANVIL_PORTAL), equals('Anvil Portal'));
      expect(
        modWeaponIconIndex(Mod.ANVIL_PORTAL.index),
        equals(WeaponState.ANVIL_PORTAL_ICON_INDEX),
      );

      final FakeCanvas canvas = FakeCanvas();
      WeaponState.drawWeaponIconAt(
        canvas.context2D,
        world.imageIndex(),
        WeaponState.ANVIL_PORTAL_ICON_INDEX,
        0,
        0,
      );

      expect(
        SpriteIndex.fromWorldByIndex(
            world, 1, 'a', SpriteConstructor.ANVIL_BEACON),
        isA<AnvilPortalBeacon>(),
      );
      expect(
        SpriteIndex.fromWorldByIndex(
            world, 2, 'a', SpriteConstructor.ANVIL_PORTAL),
        isA<AnvilPortalSprite>(),
      );
      expect(
        SpriteIndex.fromWorldByIndex(
            world, 3, 'a', SpriteConstructor.ANVIL_PROJECTILE),
        isA<AnvilProjectile>(),
      );
      expect(
        SpriteIndex.fromWorldByIndex(
            world, 4, 'a', SpriteConstructor.PORTAL_TNT),
        isA<PortalTntProjectile>(),
      );
    });

    test('launches beacon straight up, opens portal, and drops props + TNT',
        () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);
      world.playerSprite!.position = Vec2(200, 320);

      final WeaponState ws = world.playerSprite!.weaponState!;
      final int idx =
          ws.weapons.indexWhere((Weapon w) => w.name == 'Anvil Portal');
      ws.weapons[idx].unlocked = true;
      ws.selectedWeaponIndex = idx;
      expect(ws.isCarryingReadyAnvilPortal(), isTrue);

      ws.fire();
      world.frameDraw(0.02);

      AnvilPortalBeacon? beacon;
      for (final int id in world.spriteIndex.spriteIds()) {
        final Sprite? s = world.spriteIndex[id];
        if (s is AnvilPortalBeacon) beacon = s;
      }
      expect(beacon, isNotNull);
      expect(beacon!.velocity.x, equals(0.0));
      expect(beacon.velocity.y, lessThanOrEqualTo(0.0));

      bool sawPortal = false;
      bool sawProp = false;
      bool sawTnt = false;
      for (int i = 0; i < 65; i++) {
        world.frameDraw(0.1);
        for (final int id in world.spriteIndex.spriteIds()) {
          final Sprite? s = world.spriteIndex[id];
          if (s is AnvilPortalSprite) sawPortal = true;
          if (s is AnvilProjectile) sawProp = true;
          if (s is PortalTntProjectile) sawTnt = true;
        }
      }

      expect(sawPortal, isTrue);
      expect(sawProp, isTrue);
      expect(sawTnt, isTrue);
    });
  });
}
