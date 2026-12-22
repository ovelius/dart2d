import 'package:clock/clock.dart';
import 'package:dart2d/net/net.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:dart2d/util/util.dart';
import 'package:injectable/injectable.dart';

import 'package:logging/logging.dart' show Logger;

import '../res/sounds.dart';

enum SpriteConstructor {
  DO_NOT_CREATE,
  MOVING_SPRITE,
  DAMAGE_PROJECTILE,
  HYPER,
  HYPER_EXPLOSION,
  JELLYBEAN,
  DART,
  BANANA_PANCAKE,
  BANANA,
  CAT_LITTER_BOX,
  RUNNING_CAT,
  SNAIL,
  PLAYER_DEATH,
  REMOTE_PLAYER_CLIENT_SPRITE,
  POWERUP,
  ROPE_SPRITE,
  HEDGEHOG_MINE,
  HEDGEHOG_QUILL,
  MOLE_DRILL,
  ANGRY_BEEHIVE,
  HOMING_BEE,
  PIGEON_FLARE,
  BOMBER_PIGEON,
  PIGEON_BOMB,
  CHICKEN,
  HUNTER_SHARK,
  SHARK_DEATH,
  SKUNK_CAPSULE,
  WHALE,
  SPACE_ROCK,
  MUMMY_PART,
  SEWER_CROC,
  BLUEBOTTLE,
  PENCIL_YETI,
  PENCIL_YETI_ERASE,
  ANVIL_BEACON,
  ANVIL_PORTAL,
  ANVIL_PROJECTILE,
  PORTAL_TNT,
  DUCKLING_CLUSTER,
  FROG_LASH,
}

/**
 * Contains the world sprite data, indexed by id.
 */
@Singleton(scope: 'world')
class SpriteIndex {
  static final Logger log = new Logger('SpriteIndex');

  static final Map<SpriteConstructor, dynamic> _spriteConstructors = {
    SpriteConstructor.MOVING_SPRITE: (WormWorld world, int spriteId,
            String connectionId) =>
        new MovingSprite.imageBasedSprite(new Vec2(), 0, world.imageIndex()),
    SpriteConstructor.REMOTE_PLAYER_CLIENT_SPRITE:
        (WormWorld world, int spriteId, String connectionId) {
      GameState gameState = world.network().getGameState();
      PlayerInfoProto? info = gameState.maybePlayerInfoBySpriteId(spriteId) ??
          gameState.playerInfoByConnectionId(connectionId);
      if (info == null) {
        log.warning(
            "Recieved player sprite not in Gamestate ${gameState}");
        return null;
      }
      return new LocalPlayerSprite(
          world, world.imageIndex(), null, info, new Vec2(), 0);
    },
    SpriteConstructor.ROPE_SPRITE:
        (WormWorld world, int spriteId, String connectionId) =>
            new Rope.createEmpty(world),
    SpriteConstructor.POWERUP:
        (WormWorld world, int spriteId, String connectionId) =>
            new Powerup.createEmpty(world.imageIndex()),
    SpriteConstructor.DAMAGE_PROJECTILE:
        (WormWorld world, int spriteId, String connectionId) =>
            new WorldDamageProjectile(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.HYPER:
        (WormWorld world, int spriteId, String connectionId) =>
            new Hyper(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.HYPER_EXPLOSION:
        (WormWorld world, int spriteId, String connectionId) =>
            new HyperExplosion(world, 0.0, 0.0),
    SpriteConstructor.JELLYBEAN:
        (WormWorld world, int spriteId, String connectionId) =>
            new JellybeanProjectile(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.DART:
        (WormWorld world, int spriteId, String connectionId) =>
            new DartProjectile(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.BANANA_PANCAKE:
        (WormWorld world, int spriteId, String connectionId) =>
            new BananaCake(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.BANANA:
        (WormWorld world, int spriteId, String connectionId) =>
            new BananaClusterProjectile(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.CAT_LITTER_BOX:
        (WormWorld world, int spriteId, String connectionId) =>
            new CatLitterBox(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.RUNNING_CAT:
        (WormWorld world, int spriteId, String connectionId) =>
            new RunningCatProjectile(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.SNAIL:
        (WormWorld world, int spriteId, String connectionId) =>
            new SnailProjectile(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.PLAYER_DEATH:
        (WormWorld world, int spriteId, String connectionId) =>
            new PlayerDeathEffect(world, 0.0, 0.0),
    SpriteConstructor.HEDGEHOG_MINE:
        (WormWorld world, int spriteId, String connectionId) =>
            new HedgehogMine(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.HEDGEHOG_QUILL:
        (WormWorld world, int spriteId, String connectionId) =>
            new HedgehogQuillProjectile(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.MOLE_DRILL:
        (WormWorld world, int spriteId, String connectionId) =>
            new MoleDrillProjectile(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.ANGRY_BEEHIVE:
        (WormWorld world, int spriteId, String connectionId) =>
            new AngryBeehive(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.HOMING_BEE:
        (WormWorld world, int spriteId, String connectionId) =>
            new HomingBeeProjectile(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.PIGEON_FLARE:
        (WormWorld world, int spriteId, String connectionId) =>
            new PigeonStrikeFlare(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.BOMBER_PIGEON:
        (WormWorld world, int spriteId, String connectionId) =>
            new BomberPigeonProjectile(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.PIGEON_BOMB:
        (WormWorld world, int spriteId, String connectionId) =>
            new PigeonDroppingBomb(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.DUCKLING_CLUSTER:
        (WormWorld world, int spriteId, String connectionId) =>
            new DucklingClusterProjectile(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.FROG_LASH:
        (WormWorld world, int spriteId, String connectionId) =>
            new FrogLashSprite(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.CHICKEN:
        (WormWorld world, int spriteId, String connectionId) =>
            new ChickenProjectile(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.HUNTER_SHARK:
        (WormWorld world, int spriteId, String connectionId) =>
            new HunterSharkProjectile(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.SHARK_DEATH:
        (WormWorld world, int spriteId, String connectionId) =>
            new SharkDeathEffect(world, 0.0, 0.0),
    SpriteConstructor.SKUNK_CAPSULE:
        (WormWorld world, int spriteId, String connectionId) =>
            new SkunkCapsuleProjectile(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.WHALE:
        (WormWorld world, int spriteId, String connectionId) =>
            new WhaleSprite(world, 0.0, 0.0),
    SpriteConstructor.SPACE_ROCK:
        (WormWorld world, int spriteId, String connectionId) =>
            new SpaceRockSprite(world, 0.0, 0.0),
    SpriteConstructor.MUMMY_PART:
        (WormWorld world, int spriteId, String connectionId) =>
            new MummyPartSprite(world, 0.0, 0.0),
    SpriteConstructor.SEWER_CROC:
        (WormWorld world, int spriteId, String connectionId) =>
            new SewerCrocSprite(world, 0.0, 0.0),
    SpriteConstructor.BLUEBOTTLE:
        (WormWorld world, int spriteId, String connectionId) =>
            new BluebottleProjectile.remote(world),
    SpriteConstructor.PENCIL_YETI:
        (WormWorld world, int spriteId, String connectionId) =>
            new PencilYetiProjectile(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.PENCIL_YETI_ERASE:
        (WormWorld world, int spriteId, String connectionId) =>
            new PencilYetiEraseEffect(world, 0.0, 0.0),
    SpriteConstructor.ANVIL_BEACON:
        (WormWorld world, int spriteId, String connectionId) =>
            new AnvilPortalBeacon(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.ANVIL_PORTAL:
        (WormWorld world, int spriteId, String connectionId) =>
            new AnvilPortalSprite(world, 0.0, 0.0),
    SpriteConstructor.ANVIL_PROJECTILE:
        (WormWorld world, int spriteId, String connectionId) =>
            new AnvilProjectile(world, 0.0, 0.0, 0, world.imageIndex()),
    SpriteConstructor.PORTAL_TNT:
        (WormWorld world, int spriteId, String connectionId) =>
            new PortalTntProjectile(world, 0.0, 0.0, 0, world.imageIndex()),
  };

  static MovingSprite? fromWorldByIndex(WormWorld world, int spriteId,
      String connectionId, SpriteConstructor constructor) {
    if (!_spriteConstructors.containsKey(constructor)) {
      throw new ArgumentError("No such Spriteconstructor mapped $constructor");
    }
    return _spriteConstructors[constructor](world, spriteId, connectionId);
  }

  /**
   * Creates a sprite we got to know over the network.
   */
  MovingSprite? CreateSpriteFromNetwork(WormWorld world, int networkId,
      SpriteConstructor constructor, ConnectionWrapper wrapper, SpriteUpdate data) {
    if (constructor != SpriteConstructor.REMOTE_PLAYER_CLIENT_SPRITE &&
        isRecentlyNetworkRemoved(networkId)) {
      return null;
    }
    MovingSprite? sprite =
        SpriteIndex.fromWorldByIndex(world, networkId, wrapper.id, constructor);
    if (sprite == null) {
      return null;
    }
    if (constructor == SpriteConstructor.REMOTE_PLAYER_CLIENT_SPRITE) {
      LocalPlayerSprite playerSprite = sprite as LocalPlayerSprite;
      world.adjustPlayerSprite(playerSprite, data.imageId);
      sprite.ownerId = playerSprite.info.connectionId;
    } else {
      // This might not be 100% accurate, since owner might be:
      // Client -> Server -> Client.
      // But if that is the case it will be updated when we parse the GameState.
      sprite.ownerId = wrapper.id;
    }
    int spawnSound = data.spawnSound;
    if (spawnSound > 0 && spawnSound < Sound.values.length) {
      sprite.spawn_sound = Sound.values[spawnSound];
    }
    sprite.networkType = (world.network().isCommander() &&
            (constructor == SpriteConstructor.REMOTE_PLAYER_CLIENT_SPRITE ||
                constructor == SpriteConstructor.ROPE_SPRITE))
        ? NetworkType.REMOTE_FORWARD
        : NetworkType.REMOTE;
    sprite.networkId = networkId;
    if (data.hasPosition()) {
      sprite.position = Vec2.fromProto(data.position);
    }
    if (data.hasSize()) {
      sprite.size = Vec2.fromProto(data.size);
    }
    world.addSprite(sprite);
    if (sprite is Powerup) {
      world.powerupManager()?.trackPowerup(sprite);
    }
    return sprite;
  }

  // Current sprites in our world.
  Map<int, Sprite> _sprites = {};
  // Sprites that will be added to the world next frame.
  List<Sprite> _waitingSprites = [];
  // Removals that needs to sent to the network.
  List<int> _networkRemovals = [];
  // Sprites that will be removed from the world next frame;
  List<int> _removeSprites = [];
  // Store away player sprites in case the need to be ressurected.
  Map<int, LocalPlayerSprite> _removedPlayerSprites = {};
  // Sprites that will replace the current world sprites next frame.
  Map<int, Sprite> _replaceSprite = {};
  // Grace period to ignore delayed REMOTE_FORWARD full-frame creations after spriteRemoval.
  static const Duration REMOVAL_TOMBSTONE_GRACE = Duration(seconds: 20);
  static const int MAX_REMOVAL_TOMBSTONES = 512;
  final Map<int, DateTime> _networkRemovalTombstones = <int, DateTime>{};

  void markNetworkRemoved(int id, {DateTime? now}) {
    final DateTime currentTime = now ?? clock.now();
    _networkRemovalTombstones.removeWhere(
        (_, DateTime removedAt) =>
            currentTime.difference(removedAt) >= REMOVAL_TOMBSTONE_GRACE);
    _networkRemovalTombstones[id] = currentTime;
    while (_networkRemovalTombstones.length > MAX_REMOVAL_TOMBSTONES) {
      _networkRemovalTombstones.remove(_networkRemovalTombstones.keys.first);
    }
  }

  bool isRecentlyNetworkRemoved(int id, {DateTime? now}) {
    final DateTime? removedAt = _networkRemovalTombstones[id];
    if (removedAt == null) {
      return false;
    }
    final DateTime currentTime = now ?? clock.now();
    if (currentTime.difference(removedAt) >= REMOVAL_TOMBSTONE_GRACE) {
      _networkRemovalTombstones.remove(id);
      return false;
    }
    return true;
  }

  // When adding local world sprite we start from this number and wrap within
  // [_localIdRangeStart, _localIdRangeEnd) so local sprites never spill into
  // another player's 1000-ID block.
  int spriteNetworkId = 0;
  int _localIdRangeStart = 0;
  int _localIdRangeEnd = GameState.ID_OFFSET_FOR_NEW_CLIENT;

  void setLocalIdRange(int start, int end) {
    assert(end > start);
    _localIdRangeStart = start;
    _localIdRangeEnd = end;
    spriteNetworkId = start;
  }

  Sprite? getPendingSprite(int id) {
    for (Sprite sprite in _waitingSprites) {
      if (sprite.networkId == id) {
        return sprite;
      }
    }
    return null;
  }

  Iterable<Sprite>? pendingSprites() {
    return List<Sprite>.unmodifiable(_waitingSprites);
  }

  bool? isPendingRemoval(int id) {
    return _removeSprites.contains(id);
  }

  int _nextLocalNetworkId() {
    int rangeSize = _localIdRangeEnd - _localIdRangeStart;
    for (int i = 0; i < rangeSize; i++) {
      if (spriteNetworkId < _localIdRangeStart || spriteNetworkId >= _localIdRangeEnd) {
        spriteNetworkId = _localIdRangeStart;
      }
      int candidate = spriteNetworkId++;
      if (!_sprites.containsKey(candidate)) {
        return candidate;
      }
    }
    int candidate = spriteNetworkId++;
    while (_sprites.containsKey(candidate)) {
      log.warning(
          "${this}: World contains sprite ${candidate} adding 1");
      candidate = spriteNetworkId++;
    }
    return candidate;
  }

  int get waitingSpriteCount => _waitingSprites.length;

  List<Sprite> waitingSpritesFrom(int startIndex) {
    if (startIndex >= _waitingSprites.length) {
      return const <Sprite>[];
    }
    return List<Sprite>.from(_waitingSprites.sublist(startIndex));
  }

  bool removeWaitingSprite(Sprite sprite) => _waitingSprites.remove(sprite);

  /**
   * Put the sprite in queue to be added.
   * The networkId of the sprite might be left empty, which means the sprite
   * will get a networkId when added.
   */
  void addSprite(Sprite sprite) {
    if (sprite.networkId != null) {
      if (_sprites.containsKey(sprite.networkId)) {
        throw new StateError(
            "Network controlled sprite ${sprite}[${sprite.networkId}] ${sprite.networkType} would overwrite existing sprite ${_sprites[sprite.networkId]} ${sprite.networkType}");
      }
    }
    _waitingSprites.add(sprite);
  }

  LocalPlayerSprite? maybeResurrectPlayerSprite(int id) {
    LocalPlayerSprite? deletedPlayerSprite = _removedPlayerSprites[id];
    if (deletedPlayerSprite != null) {
      log.info("Resurrected player sprite ${deletedPlayerSprite}");
      deletedPlayerSprite.remove = false;
      addSprite(deletedPlayerSprite);
    }
    return deletedPlayerSprite;
  }

  List<Sprite> putPendingSpritesInWorld() {
    List<Sprite> added = [];
    while (_waitingSprites.length > 0) {
      Sprite newSprite = _waitingSprites.removeAt(0);
      if (newSprite.networkId == null) {
        newSprite.networkId = _nextLocalNetworkId();
      }
      if (_sprites.containsKey(newSprite.networkId)) {
        log.severe(
            "Network controlled sprite ${newSprite}[${newSprite.networkId}] ${newSprite.networkType} " +
                "would overwrite existing sprite ${_sprites[newSprite.networkId]} ${_sprites[newSprite.networkId]?.networkType} not adding it!");
        continue;
      }
      _sprites[newSprite.networkId!] = newSprite;
      added.add(newSprite);
    }
    _replacePending();
    return added;
  }

  /**
   * Replace this sprite at next frame. 
   */
  void replaceSprite(int id, Sprite sprite) {
    _replaceSprite[id] = sprite;
  }

  /**
   * Replace the sprites in index with pending replacements.
   */
  void _replacePending() {
    for (int id in new List.from(_replaceSprite.keys)) {
      _sprites[id] = _replaceSprite.remove(id)!;
    }
  }

  /**
   * Add the sprite to the pending removals queue.
   */
  void removeSprite(int id) {
    _removeSprites.add(id);
  }

  /**
   * Mutate the world by running the pending removals.
   * Populates the pending network removals queue.
   */
  void removePending() {
    while (_removeSprites.length > 0) {
      int id = _removeSprites.removeAt(0);
      Sprite? sprite = _sprites[id];
      _sprites.remove(id);
      // Store away player sprites.
      if (sprite is LocalPlayerSprite) {
        _removedPlayerSprites[id] = sprite;
      }
      log.fine("Removing sprite ${id} from world");
      if (sprite != null) {
        if (sprite is Particles) {
          sprite.release();
        }
        sprite.remove = true;
        sprite.onRemove();
        if (sprite.networkType != NetworkType.REMOTE) {
          log.fine("Removing sprite ${id} from network");
          _networkRemovals.add(id);
        }
      }
    }
  }

  /**
   * Return an iterable of the sprites keys. 
   * We do not return a defense copy.
   */
  Iterable<int> spriteIds() {
    return _sprites.keys;
  }

  /**
   * Grab the current nework removals and clear the state.
   */
  List<int> getAndClearNetworkRemovals() {
    List<int> copy = new List.from(_networkRemovals);
    _networkRemovals.clear();
    return copy;
  }

  /**
   * Clear away all sprites and reset state.
   */
  void clear() {
    _sprites.clear();
    _waitingSprites.clear();
    _networkRemovals.clear();
    _removeSprites.clear();
    _replaceSprite.clear();
    _networkRemovalTombstones.clear();
    _localIdRangeStart = 0;
    _localIdRangeEnd = GameState.ID_OFFSET_FOR_NEW_CLIENT;
    spriteNetworkId = 0;
  }

  int count() => _sprites.length;
  Sprite? operator [](index) => _sprites[index];
  operator []=(int i, Sprite value) => _sprites[i] = value;
  bool hasSprite(int id) => _sprites.containsKey(id);

  toString() => "SpriteIndex ${_sprites}";
}
