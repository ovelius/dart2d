part of 'weapon_state.dart';

List<Weapon> _buildDefaultWeapons(Random random) => [
    new Weapon(Mod.BANANA, 3, 5.0, 1.0, (WeaponState weaponState) {
      WorldDamageProjectile sprite = new BananaCake.createWithOwner(weaponState.world,  weaponState.owner, 50, weaponState.owner.gun);
      sprite.explodeAfter = 4.0;
      sprite.owner = weaponState.owner;
      sprite.radius = 50.0;
      sprite.spawn_sound = Sound.SWOSH;
      weaponState.world.addSprite(sprite);
    }, isMysteryWeapon: true),
    new Weapon(Mod.BRICK, 20, 1.5, 0.3, (WeaponState weaponState) {
      WorldDamageProjectile sprite = new BrickBuilder.createWithOwner(weaponState.world, weaponState.owner, 2, weaponState.owner.gun);
      sprite.mod = Mod.BRICK;
      sprite.spawn_sound = Sound.THUD;
      sprite.owner = weaponState.owner;
      sprite.radius = 50.0;
      weaponState.world.addSprite(sprite);
    }),
    new Weapon(Mod.SHOTGUN, 6, 2.0, 1.0, (WeaponState weaponState) {
      for (int i = 0; i < 8; i++) {
        ChickenProjectile sprite = new ChickenProjectile.createWithOwner(
            weaponState.world, weaponState.owner, 7, weaponState.owner.gun);
        if (i == 0) {
          sprite.spawn_sound = Sound.SHOTGUN;
        }
        double sum = sprite.velocity.sum();
        sprite.velocity.x = sprite.velocity.x + random.nextDouble() * sum / 4;
        sprite.velocity.y = sprite.velocity.y + random.nextDouble() * sum / 4;
        weaponState.world.addSprite(sprite);
      }
    }),
    new Weapon(Mod.DARTGUN, 120, 6.0, .12, (WeaponState weaponState) {
      DartProjectile sprite = new DartProjectile.createWithOwner(
          weaponState.world, weaponState.owner, 8, weaponState.owner.gun);
      weaponState.world.addSprite(sprite);
    }),
    new Weapon(Mod.TV, 40, 9.0, .11, (WeaponState weaponState) {
      JellybeanProjectile sprite = new JellybeanProjectile.createWithOwner(
          weaponState.world, weaponState.owner, 8, weaponState.owner.gun);
      weaponState.world.addSprite(sprite);
    }, isMysteryWeapon: true),
    new Weapon(Mod.COFFEE, 150, 2.0, .05, (WeaponState weaponState) {
      Vec2 vel = new Vec2(cos(weaponState.gun.angle), sin(weaponState.gun.angle));
      Vec2 position = weaponState.gun.centerPoint();
      double gunRadius = weaponState.gun.size.sum() / 2;
      position.x += cos(weaponState.gun.angle) * gunRadius;
      position.y += sin(weaponState.gun.angle) * gunRadius;
      Particles p = new Particles(
          weaponState.world,
          null, position, vel.multiply(400.0),
          radius: 10.0, count: 5, lifeTime: 65, shrinkPerStep: -0.3, particleType: ParticleEffects_ParticleType.FIRE);
      p.sendToNetwork = true;
      p.world = weaponState.world;
      p.collision = true;
      p.damage = 7;
      if (weaponState._burnSoundCooldown <= 0.0) {
        p.spawn_sound = Sound.BURN;
        weaponState._burnSoundCooldown = WeaponState._BURN_SOUND_COOLDOWN_SECONDS;
      }
      p.owner = weaponState.owner;
      weaponState.world.addSprite(p);
    }, isMysteryWeapon: true),
    new Weapon(Mod.SNAIL, 3, 1.0, 0.6, (WeaponState weaponState) {
      SnailProjectile sprite = new SnailProjectile.createWithOwner(
          weaponState.world, weaponState.owner, 12, weaponState.owner.gun);
      sprite.spawn_sound = Sound.SNAILGUN_FIRE;

      Vec2 offset = Vec2(-sprite.size.x * cos(sprite.angle),
          -sprite.size.y * sin(sprite.angle)).multiply(0.35);

      Particles p = new Particles(weaponState.world, sprite, sprite.position, sprite.velocity.multiply(0.2),
          radius: 6.8, count: 42, lifeTime: 115, shrinkPerStep: 0.25, followOffset: offset);
      p.sendToNetwork = true;
      // The order is important here.
      weaponState.world.addSprite(sprite);
      weaponState.world.addSprite(p);
    }, hasLaserSight: true, isMysteryWeapon: true),
    new Weapon(Mod.LITTER, 2, 5.0, 1.0, (WeaponState weaponState) {
      CatLitterBox sprite = new CatLitterBox.createWithOwner(
          weaponState.world, weaponState.owner, 100, weaponState.owner.gun);
      sprite.spawn_sound = Sound.LITTER_TOSS;
      weaponState.world.addSprite(sprite);
    }, isMysteryWeapon: true),
    /*
    new Weapon("Black sheep down", 1, 5.0, 0.01, (WeaponState weaponState) {
      WorldDamageProjectile sprite = new WorldDamageProjectile.createWithOwner(weaponState.world, weaponState.gun, 100);
      sprite.radius = 450.0;
      sprite.owner = weaponState.owner;
      sprite.explodeAfter = 5.0;
      sprite.size = new Vec2(58.0 * 0.7, 58.0 * 0.7);
      sprite.angle = 0.0;
      sprite.bounche = 1.0;
      sprite.velocity = sprite.velocity.multiply(0.4);
      sprite.setImage(weaponState.world.imageIndex().getImageIdByName("sheep_black58.png"), 58);
      weaponState.world.addSprite(sprite);
    }), */
    new Weapon(Mod.ZOOKA, 5, 2.5, 0.8, (WeaponState weaponState) {
      WorldDamageProjectile sprite = new WorldDamageProjectile.createWithOwner(
          weaponState.world, weaponState.owner, 40,
          positionBase: weaponState.owner.gun, size: new Vec2(38.0, 16.0));
      sprite.mod = Mod.ZOOKA;
      sprite.spawn_sound = Sound.ZOOKA;
      sprite.radius = 40.0;
      sprite.owner = weaponState.owner;
      sprite.gravityAffect = 0.05;
      // sprite.velocity = sprite.velocity.multiply(0.2);
      sprite.setImage(weaponState.world.imageIndex().getImageIdByName("zooka.png"), 1);
      Vec2 offset = Vec2(-cos(sprite.angle), -sin(sprite.angle)).multiply(sprite.size.x * 0.46);
      Particles p = new Particles(weaponState.world, sprite, sprite.position, sprite.velocity.multiply(0.2),
          count: 45, lifeTime: 55, radius: 9.0, shrinkPerStep: 0.2, followOffset: offset);
      p.sendToNetwork = true;
      // The order is important here.
      weaponState.world.addSprite(sprite);
      weaponState.world.addSprite(p);
    }),
    new Weapon(Mod.HYPER, 5, 2.5, 1.20, (WeaponState weaponState) {
      WorldDamageProjectile sprite = new Hyper.createWithOwner(weaponState.world, weaponState.owner, 30, weaponState.owner.gun);
      sprite.radius = Hyper.DEFAULT_BLAST_RADIUS;
      sprite.spawn_sound = Sound.SNAKE_HISS;
      sprite.owner = weaponState.owner;
      sprite.gravityAffect = 0.00;
      weaponState.world.addSprite(sprite);
    }, isMysteryWeapon: true),
    new Weapon(Mod.HEDGEHOG, 2, 5.5, 0.9, (WeaponState weaponState) {
      HedgehogMine sprite = new HedgehogMine.createWithOwner(
          weaponState.world, weaponState.owner, 90, weaponState.owner.gun);
      sprite.spawn_sound = Sound.SWOSH;
      weaponState.world.addSprite(sprite);
    }, isMysteryWeapon: true),
    new Weapon(Mod.MOLE, 4, 5.0, 1.0, (WeaponState weaponState) {
      MoleDrillProjectile sprite = new MoleDrillProjectile.createWithOwner(
          weaponState.world, weaponState.owner, 45, weaponState.owner.gun);
      sprite.spawn_sound = Sound.ZOOKA;
      weaponState.world.addSprite(sprite);
    }, isMysteryWeapon: true),
    new Weapon(Mod.BEEHIVE, 2, 5.5, 1.0, (WeaponState weaponState) {
      AngryBeehive sprite = new AngryBeehive.createWithOwner(
          weaponState.world, weaponState.owner, 18, weaponState.owner.gun);
      sprite.spawn_sound = Sound.SWOSH;
      weaponState.world.addSprite(sprite);
    }, isMysteryWeapon: true),
    new Weapon(Mod.PIGEON, 1, 6.5, 1.0, (WeaponState weaponState) {
      PigeonStrikeFlare sprite = new PigeonStrikeFlare.createWithOwner(
          weaponState.world, weaponState.owner, weaponState.owner.gun);
      sprite.spawn_sound = Sound.DARTGUN;
      weaponState.world.addSprite(sprite);
    }, isMysteryWeapon: true),
    new Weapon(Mod.SHARK, 1, 8.0, 1.0,
        (WeaponState weaponState) {
      HunterSharkProjectile sprite = new HunterSharkProjectile.createWithOwner(
          weaponState.world, weaponState.owner, weaponState.owner.gun);
      sprite.spawn_sound = Sound.SPAWN;
      weaponState.world.addSprite(sprite);
    }, isMysteryWeapon: true, mysteryWeight: WeaponState.SHARK_MYSTERY_WEIGHT),
    new Weapon(Mod.SKUNK, 2, 5.5, 1.0, (WeaponState weaponState) {
      SkunkCapsuleProjectile sprite = SkunkCapsuleProjectile.createWithOwner(
          weaponState.world, weaponState.owner, weaponState.owner.gun);
      sprite.spawn_sound = Sound.SWOSH;
      weaponState.world.addSprite(sprite);
    }, isMysteryWeapon: true),
    new Weapon(Mod.BLUEBOTTLE, 2, 2.0, 0.9,
        (WeaponState weaponState) {
      BluebottleProjectile sprite = BluebottleProjectile.createWithOwner(
          weaponState.world, weaponState.owner, weaponState.owner.gun);
      sprite.spawn_sound = Sound.BLUEBOTTLE_FIRE;
      weaponState.world.addSprite(sprite);
    }, isMysteryWeapon: true),
    new Weapon(Mod.PENCIL_YETI, 1, 8.0, 1.0,
        (WeaponState weaponState) {
      PencilYetiProjectile sprite = PencilYetiProjectile.createWithOwner(
          weaponState.world, weaponState.owner, weaponState.owner.gun);
      sprite.spawn_sound = Sound.YETI_SPAWN;
      weaponState.world.addSprite(sprite);
    }, isMysteryWeapon: true, mysteryWeight: WeaponState.SHARK_MYSTERY_WEIGHT),
    new Weapon(Mod.ANVIL_PORTAL, 1, 7.5, 1.0,
        (WeaponState weaponState) {
      AnvilPortalBeacon sprite = AnvilPortalBeacon.createWithOwner(
          weaponState.world, weaponState.owner, weaponState.owner.gun);
      sprite.spawn_sound = Sound.SWOSH;
      weaponState.world.addSprite(sprite);
    }, isMysteryWeapon: true),
    new Weapon(Mod.FROG_LASH, 6, 2.2, 0.70,
        (WeaponState weaponState) {
      FrogLashSprite sprite = FrogLashSprite.createWithOwner(
          weaponState.world, weaponState.owner, weaponState.owner.gun);
      sprite.spawn_sound = Sound.FROG_LASH;
      weaponState.world.addSprite(sprite);
    }, hasLaserSight: true, isMysteryWeapon: true),
];
