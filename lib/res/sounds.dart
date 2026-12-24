import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:dart2d/res/crc32.dart';
import 'package:dart2d/res/resources.dart';
import 'package:dart2d/res/sound_hashes.dart';
import 'package:dart2d/util/config_params.dart';
import 'package:dart2d/util/util.dart';
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart' show Logger;
import 'package:web/web.dart';

import '../bindings/annotations.dart';

const SOUND_BASE_URL = "./snd/";

// NOTE: Whenever you add, remove, or modify a Sound entry (or its file in
// `web/snd/`), run:
//   dart run tool/generate_sound_hashes.dart
// to regenerate `lib/res/sound_hashes.dart`.
enum Sound {
  SILENCE("silence.mp3"),
  DEATH("boom.mp3"),
  THUD("thud.mp3"),
  DARTGUN("dartgun.mp3"),
  EXPLOSION("explosion.mp3"),
  ZOOKA("zooka.mp3"),
  // morganpurkis of freesound.
  SHOTGUN("shotgun.mp3"),
  HYPER("hyper.mp3"),
  // bumpelsnake of freesound.
  BUZZ("buzz.mp3"),
  // https://freesound.org/people/Geoff-Bremner-Audio/
  WHIP("whip.mp3"),
  // https://freesound.org/people/kwahmah_02/
  SWOSH("swosh.mp3"),
  // Oh comes from https://freesound.org/people/balloonhead/
  OW("ow.mp3"),
  // Coin sound from https://freesound.org/people/Phenala/.
  POWERUP("powerup.mp3"),
  // From https://freesound.org/people/jwsoundfoley/
  FIZZ("fizz.mp3"),
  // From https://freesound.org/people/kyles/.
  BURN("burn.mp3"),
  // A version of a sound from
  // https://freesound.org/people/BlueSiren/
  BLUBB("blubb.mp3"),
  // This is a version of the powerup sound from
  // https://freesound.org/people/AbbasGamez/
  JUMP("jump.mp3"),
  // AI generated.
  KILL("kill.wav"),
  SPAWN("spawn.wav"),
  ROULETTE_TICK("roulette_tick.wav"),
  ROULETTE_WIN("roulette_win.wav"),
  EXTRA_BINGO("extra_bingo.wav"),
  SUPER_BINGO("super_bingo.wav"),
  FART("fart.wav"),
  BLUEBOTTLE_FIRE("bluebottle_fire.wav"),
  BLUEBOTTLE_BOUNCE("bluebottle_bounce.wav"),
  WATER_POP("water_pop.wav"),
  SHARK_BITE("shark_bite.wav"),
  SHARK_SUNGLASSES("shark_sunglasses.wav"),
  PIGEON_COO("pigeon_coo.wav"),
  MOLE_DIG("mole_dig.wav"),
  LAVA_SIZZLE("lava_sizzle.wav"),
  WEAPON_SWITCH("weapon_switch.wav"),
  SNAILGUN_FIRE("snailgun_fire.wav"),
  LITTER_TOSS("litter_toss.wav"),
  CAT_MEOW_BURST("cat_meow_burst.wav"),
  SNAKE_HISS("snake_hiss.wav"),
  SNAKE_CLOUD_LOOP("snake_cloud_loop.wav"),
  YETI_ROAR("yeti_roar.wav"),
  YETI_SPAWN("yeti_spawn.wav"),
  PORTAL_OPEN("portal_open.wav"),
  FROG_LASH("frog_lash.wav"),
  FROG_HEAL("frog_heal.wav"),
  EXPLOSION_2("explosion2.wav"),
  LARGE_EXPLOSION("larg_explosion.wav"),
  EXPLOSION_LARGE("explosion_large.mp3");

  const Sound(this.url);

  final String url;
}

@LazySingleton(scope: 'world')
class Sounds implements NetworkResourceStore {
  static const int SOUND_INDEX_OFFSET = 1000;
  static final Duration CACHE_TIME = Duration(days: 7);

  final Logger log = Logger('Sounds');
  final Map<String, List<HTMLAudioElement>> _loadedSounds = {};
  final Map<String, Future> _loadingSounds = {};
  final Map<String, HTMLAudioElement> _uniquePlays = {};
  final Set<HTMLAudioElement> _pendingCanPlay = {};
  final Map<String, AudioBuffer> _audioBuffers = {};
  final Map<String, AudioBufferSourceNode> _singleChannelSources = {};
  final Map<String, AudioBufferSourceNode> _uniqueBufferSources = {};
  AudioContext? _audioContext;
  bool _webAudioUnavailable = false;
  final Map<int, Sound> _soundByIndex = {};
  final Map<Sound, int> _indexBySound = {};
  final Map<int, String> _rawSoundDataUrls = {};
  final List<int> _orderedSoundIds = [];

  Map<String, int> expectedSoundHashes = SOUND_CRC32_HASHES;
  bool verifySoundHashes = true;

  final SoundFactory _soundFactory;
  final LocalStorage? _localStorage;
  final ConfigParams? _configParams;
  bool _indexed = false;

  bool soundEnabled = true;

  Sounds(this._soundFactory, [this._localStorage, this._configParams]) {
    _indexSounds();
  }

  static int resourceIdForSound(Sound sound) => SOUND_INDEX_OFFSET + sound.index;

  void _indexSounds() {
    if (_indexed) return;
    _indexed = true;
    for (Sound sound in Sound.values) {
      if (sound == Sound.SILENCE) continue;
      final int id = resourceIdForSound(sound);
      _soundByIndex[id] = sound;
      _indexBySound[sound] = id;
      _orderedSoundIds.add(id);
    }
  }

  AudioContext? _ensureAudioContext() {
    if (!_soundFactory.supportsRawFetch || _webAudioUnavailable) {
      return null;
    }
    if (_audioContext == null) {
      try {
        _audioContext = AudioContext();
      } catch (e) {
        log.warning("Web Audio API unavailable, falling back to HTMLAudioElement: $e");
        _webAudioUnavailable = true;
        return null;
      }
    }
    return _audioContext;
  }

  /// Resumes the shared [AudioContext] and plays a 1-sample silent buffer from
  /// a user gesture (`touchend`/`click`/`mouseup`/`keydown`) so iOS Safari
  /// unlocks Web Audio output, and opts into `'playback'` audioSession when
  /// available so the hardware silent switch does not mute game audio.
  void unlockAudio() {
    _configurePlaybackAudioSession();
    final AudioContext? ctx = _ensureAudioContext();
    if (ctx == null) {
      return;
    }
    if (ctx.state != 'running') {
      try {
        ctx.resume();
      } catch (_) {}
      try {
        final AudioBuffer silent = ctx.createBuffer(1, 1, 22050);
        final AudioBufferSourceNode src = ctx.createBufferSource();
        src.buffer = silent;
        src.connect(ctx.destination);
        src.start();
      } catch (_) {}
    }
  }

  void _configurePlaybackAudioSession() {
    try {
      final JSObject nav = window.navigator as JSObject;
      if (nav.has('audioSession')) {
        final JSAny? session = nav['audioSession'];
        if (session != null && session.typeofEquals('object')) {
          (session as JSObject)['type'] = 'playback'.toJS;
        }
      }
    } catch (_) {}
  }

  final Map<Sound, int> _playCountsForTest = <Sound, int>{};
  int getPlayCountForTest(Sound sound) => _playCountsForTest[sound] ?? 0;

  Future playSound(Sound sound,
      {double volume = 1.0,
      bool multiPlay = false,
      String? playId = null,
      double pan = 0.0}) {
    if (!soundEnabled) return Future.value(null);
    _playCountsForTest[sound] = (_playCountsForTest[sound] ?? 0) + 1;

    final AudioBuffer? buffer = _audioBuffers[sound.url];
    final AudioContext? ctx = buffer != null ? _ensureAudioContext() : null;
    if (buffer != null && ctx != null) {
      _playWebAudioBuffer(sound, buffer, ctx,
          volume: volume, multiPlay: multiPlay, playId: playId, pan: pan);
      return Future.value(null);
    }

    HTMLAudioElement? audioElement = _getSound(sound, multiPlay || playId != null);
    if (audioElement != null) {
      if (playId != null) {
        stopPlayId(playId);
        _uniquePlays[playId] = audioElement;
      }
      return _playElement(audioElement, volume);
    }
    return Future.value(null);
  }

  void _playWebAudioBuffer(
    Sound sound,
    AudioBuffer buffer,
    AudioContext ctx, {
    required double volume,
    required bool multiPlay,
    required String? playId,
    double pan = 0.0,
  }) {
    unlockAudio();
    if (!multiPlay && playId == null) {
      final AudioBufferSourceNode? prev = _singleChannelSources.remove(sound.url);
      if (prev != null) {
        try {
          prev.stop();
        } catch (_) {}
      }
    }
    if (playId != null) {
      stopPlayId(playId);
    }
    final AudioBufferSourceNode source = ctx.createBufferSource();
    source.buffer = buffer;
    final GainNode gain = ctx.createGain();
    gain.gain.value = volume.clamp(0.0, 1.0);
    source.connect(gain);
    final double clampedPan = pan.clamp(-1.0, 1.0);
    if (clampedPan.abs() > 0.01) {
      final StereoPannerNode panner = ctx.createStereoPanner();
      panner.pan.value = clampedPan;
      gain.connect(panner);
      panner.connect(ctx.destination);
    } else {
      gain.connect(ctx.destination);
    }
    if (!multiPlay && playId == null) {
      _singleChannelSources[sound.url] = source;
    }
    if (playId != null) {
      _uniqueBufferSources[playId] = source;
    }
    source.onEnded.first.then((_) {
      if (_singleChannelSources[sound.url] == source) {
        _singleChannelSources.remove(sound.url);
      }
      if (playId != null && _uniqueBufferSources[playId] == source) {
        _uniqueBufferSources.remove(playId);
      }
    }).catchError((_) {});
    source.start();
  }

  bool isLoaded(Sound sound) {
    return _audioBuffers.containsKey(sound.url) ||
        _loadedSounds[sound.url]?.isNotEmpty == true;
  }

  bool finishedLoadingSounds() {
    for (int id in _orderedSoundIds) {
      final Sound? s = _soundByIndex[id];
      if (s != null && !isLoaded(s)) {
        return false;
      }
    }
    return true;
  }

  stopPlayId(String playId) {
    final AudioBufferSourceNode? activeBufferSource =
        _uniqueBufferSources.remove(playId);
    if (activeBufferSource != null) {
      try {
        activeBufferSource.stop();
      } catch (_) {}
    }
    HTMLAudioElement? existing = _uniquePlays[playId];
    if (existing != null) {
      if (!existing.paused) {
        existing.pause();
      }
      _uniquePlays.remove(playId);
    }
  }

  Future _playElement(HTMLAudioElement element, double volume) {
    if (element.error != null) {
      return Future.value(null);
    }
    if (!element.paused) {
      element.pause();
    }
    element.volume = volume.clamp(0.0, 1.0);
    element.currentTime = 0;
    if (element.readyState == HTMLMediaElement.HAVE_NOTHING) {
      if (!_pendingCanPlay.add(element)) {
        return Future.value(null);
      }
      return element.onCanPlay.first.then((_) {
        _pendingCanPlay.remove(element);
        if (element.error != null) return null;
        return element.play().toDart.catchError((_) => null);
      }).catchError((_) {
        _pendingCanPlay.remove(element);
        return null;
      });
    } else {
      return element.play().toDart.catchError((_) => null);
    }
  }

  preloadSounds() {
    for (Sound sound in Sound.values) {
      if (sound != Sound.SILENCE) {
        _getSound(sound, false);
      }
    }
  }

  void loadSoundsFromNetwork() {
    _indexSounds();
    _loadFromCacheInLocalStorage();
  }

  HTMLAudioElement? _getSound(Sound sound, bool multiPlay) {
    if (!_loadedSounds.containsKey(sound.url)) {
      _loadedSounds[sound.url] = [];
    }
    List<HTMLAudioElement> sounds = _loadedSounds[sound.url]!;
    if (sounds.isEmpty) {
      Future? loading = _loadingSounds[sound.url];
      if (loading == null) {
        _startServerLoad(sound, allowCaching: true);
      }
      return null;
    }
    if (!multiPlay) {
      return sounds[0];
    }
    for (HTMLAudioElement element in sounds) {
      if (element.paused) {
        return element;
      }
    }
    HTMLAudioElement newElement = _soundFactory.clone(sounds[0], sound);
    sounds.add(newElement);
    return newElement;
  }

  Future _startServerLoad(Sound sound, {bool allowCaching = true}) {
    final int id = _indexBySound[sound] ?? resourceIdForSound(sound);
    final int? expected = expectedSoundHash(id);
    final String url = expected != null
        ? '${SOUND_BASE_URL}${sound.url}?v=${expected.toRadixString(16)}'
        : SOUND_BASE_URL + sound.url;
    if (_soundFactory.supportsRawFetch) {
      final Future future = _fetchAndLoadSound(sound, id, url, allowCaching);
      _loadingSounds[sound.url] = future;
      return future;
    }
    HTMLAudioElement audioElement = _soundFactory.createWithSrc(url, sound);
    if (audioElement.src.startsWith('data:')) {
      _rawSoundDataUrls[id] = audioElement.src;
    }
    final Future future = audioElement.onCanPlay.first.then((Event _) {
      _loadedSounds.putIfAbsent(sound.url, () => []).add(audioElement);
      _loadingSounds.remove(sound.url);
    });
    _loadingSounds[sound.url] = future;
    return future;
  }

  Future _fetchAndLoadSound(
      Sound sound, int id, String url, bool allowCaching) async {
    String? dataUrl = await _soundFactory.fetchSoundDataUrl(url, sound);
    if (dataUrl != null) {
      if (dataUrl.startsWith('data:audio/') &&
          verifyResourceDataHash(id, dataUrl)) {
        await addFromSoundData(id, dataUrl, allowCaching,
            allowServerFallback: false);
        return;
      }
      log.warning(
          "Server sound ${sound.url} failed CRC32 verification; loading directly without caching.");
      _removeFromLocalStorage(sound.url);
    }
    HTMLAudioElement audioElement = _soundFactory.createWithSrc(url, sound);
    await audioElement.onCanPlay.first;
    _loadedSounds.putIfAbsent(sound.url, () => []).add(audioElement);
    _loadingSounds.remove(sound.url);
  }

  int? expectedSoundHash(int index) {
    final Sound? sound = _soundByIndex[index];
    if (sound == null) return null;
    return expectedSoundHashes[sound.url];
  }

  @override
  bool verifyResourceDataHash(int index, String data) {
    if (!verifySoundHashes) {
      return true;
    }
    final int? expected = expectedSoundHash(index);
    if (expected == null) {
      return true;
    }
    final int? actual = crc32FromDataUrl(data, 'data:audio/');
    return actual != null && actual == expected;
  }

  Future addFromSoundData(int index, String data, bool allowCaching,
      {bool allowServerFallback = true}) {
    final Sound? sound = _soundByIndex[index];
    if (sound == null) {
      return Future.value();
    }
    if (!data.startsWith('data:audio/')) {
      log.warning(
          "Dropping corrupted sound data for ${sound.url}, fallback to server.");
      return allowServerFallback
          ? _startServerLoad(sound, allowCaching: true)
          : Future.value();
    }
    if (!verifyResourceDataHash(index, data)) {
      log.warning(
          "Dropping corrupted sound data (CRC32 mismatch) for ${sound.url}, fallback to server.");
      _removeFromLocalStorage(sound.url);
      return allowServerFallback
          ? _startServerLoad(sound, allowCaching: true)
          : Future.value();
    }
    _rawSoundDataUrls[index] = data;
    final AudioContext? ctx = _ensureAudioContext();
    if (ctx != null) {
      final Future future =
          _decodeDataUrlToBuffer(sound, index, data, allowCaching, ctx);
      _loadingSounds[sound.url] = future;
      return future;
    }
    HTMLAudioElement audioElement = _soundFactory.createWithSrc(data, sound);
    final Future future = audioElement.onCanPlay.first.then((Event _) {
      _loadedSounds.putIfAbsent(sound.url, () => []).add(audioElement);
      _loadingSounds.remove(sound.url);
      if (allowCaching) {
        _cacheInLocalStorage(index, sound.url, data);
      }
    });
    _loadingSounds[sound.url] = future;
    return future;
  }

  Future<void> _decodeDataUrlToBuffer(
    Sound sound,
    int index,
    String dataUrl,
    bool allowCaching,
    AudioContext ctx,
  ) async {
    try {
      final int comma = dataUrl.indexOf(',');
      if (comma < 0) {
        throw const FormatException('Missing comma in sound data URL');
      }
      final Uint8List bytes = base64Decode(dataUrl.substring(comma + 1));
      final AudioBuffer buffer =
          await ctx.decodeAudioData(bytes.buffer.toJS).toDart;
      _audioBuffers[sound.url] = buffer;
      _loadingSounds.remove(sound.url);
      if (allowCaching) {
        _cacheInLocalStorage(index, sound.url, dataUrl);
      }
    } catch (e) {
      log.warning(
          "Web Audio decode failed for ${sound.url}, falling back to HTMLAudioElement: $e");
      final HTMLAudioElement audioElement =
          _soundFactory.createWithSrc(dataUrl, sound);
      await audioElement.onCanPlay.first;
      _loadedSounds.putIfAbsent(sound.url, () => []).add(audioElement);
      _loadingSounds.remove(sound.url);
      if (allowCaching) {
        _cacheInLocalStorage(index, sound.url, dataUrl);
      }
    }
  }

  static const String CACHE_KEY_PREFIX = 'snd';
  static const String CACHE_TIMESTAMP_PREFIX = 'tsnd';
  static String cacheKeyFor(String soundUrl) => '$CACHE_KEY_PREFIX$soundUrl';
  static String cacheTimestampKeyFor(String soundUrl) =>
      '$CACHE_TIMESTAMP_PREFIX$soundUrl';

  bool _staleCachePruned = false;

  void _pruneStaleLocalStorageCache(LocalStorage storage) {
    if (_staleCachePruned) {
      return;
    }
    _staleCachePruned = true;
    final Set<String> validKeys = <String>{
      for (final Sound sound in Sound.values) ...<String>[
        cacheKeyFor(sound.url),
        cacheTimestampKeyFor(sound.url),
      ],
    };
    for (final String key in List<String>.of(storage.keys())) {
      if ((key.startsWith(CACHE_KEY_PREFIX) ||
              key.startsWith(CACHE_TIMESTAMP_PREFIX)) &&
          !validKeys.contains(key)) {
        log.info("Evicting stale cached sound key $key");
        storage.remove(key);
      }
    }
  }

  void _loadFromCacheInLocalStorage() {
    final LocalStorage? storage = _localStorage;
    if (storage == null) return;
    if (_configParams?.getBool(ConfigParam.DISABLE_CACHE) == true) {
      return;
    }
    _pruneStaleLocalStorageCache(storage);
    final DateTime now = DateTime.now();
    for (int index in _orderedSoundIds) {
      final Sound? sound = _soundByIndex[index];
      if (sound == null || resourceIsLoading(index)) continue;
      final String key = cacheKeyFor(sound.url);
      final String timestampKey = cacheTimestampKeyFor(sound.url);
      if (storage.containsKey(key) && storage.containsKey(timestampKey)) {
        final String millis = storage[timestampKey];
        final int? parsedMillis = int.tryParse(millis);
        if (parsedMillis == null) {
          _removeFromLocalStorage(sound.url);
          continue;
        }
        final DateTime cacheTime =
            DateTime.fromMillisecondsSinceEpoch(parsedMillis);
        if (cacheTime.add(CACHE_TIME).isAfter(now)) {
          final String data = storage[key];
          if (!verifyResourceDataHash(index, data)) {
            log.info("Evicting cached sound ${sound.url} due to CRC32 mismatch.");
            _removeFromLocalStorage(sound.url);
            continue;
          }
          addFromSoundData(index, data, false);
        } else {
          _removeFromLocalStorage(sound.url);
        }
      }
    }
  }

  void _cacheInLocalStorage(int index, String soundName, String data) {
    final LocalStorage? storage = _localStorage;
    if (storage == null) return;
    if (!verifyResourceDataHash(index, data)) {
      return;
    }
    final String key = cacheKeyFor(soundName);
    final String timestampKey = cacheTimestampKeyFor(soundName);
    if (!storage.containsKey(key)) {
      try {
        storage[key] = data;
        storage[timestampKey] = DateTime.now().millisecondsSinceEpoch.toString();
      } catch (e) {
        storage.remove(key);
        storage.remove(timestampKey);
        log.warning("Skipping localStorage cache for $soundName: $e");
      }
    }
  }

  void _removeFromLocalStorage(String soundName) {
    final LocalStorage? storage = _localStorage;
    if (storage == null) return;
    storage.remove(cacheKeyFor(soundName));
    storage.remove(cacheTimestampKeyFor(soundName));
  }

  @override
  bool resourceIsLoaded(int index) {
    final Sound? sound = _soundByIndex[index];
    if (sound == null) return false;
    return isLoaded(sound);
  }

  @override
  bool resourceIsLoading(int index) {
    final Sound? sound = _soundByIndex[index];
    if (sound == null) return false;
    return isLoaded(sound) || _loadingSounds.containsKey(sound.url);
  }

  @override
  String getResourceDataUrl(int index) {
    final String? raw = _rawSoundDataUrls[index];
    if (raw == null) {
      throw StateError("Sound data URL not available for $index");
    }
    return raw;
  }

  @override
  Future addFromResourceData(int index, String data, bool allowCaching) =>
      addFromSoundData(index, data, allowCaching);

  @override
  Future addSingleResourceByIndex(int index) {
    final Sound? sound = _soundByIndex[index];
    if (sound == null) return Future.value();
    return _startServerLoad(sound, allowCaching: true);
  }

  @override
  String resourceNameFromIndex(int index) {
    final Sound? sound = _soundByIndex[index];
    if (sound == null) {
      throw "Missing sound with index $index";
    }
    return sound.url;
  }

  @override
  List<int> orderedResourceIds() => _orderedSoundIds;

  @override
  void ensureIndexedForNetwork() {
    loadSoundsFromNetwork();
  }

  @override
  void loadAllFromServer() {
    preloadSounds();
  }
}
