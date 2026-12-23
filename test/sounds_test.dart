import 'package:dart2d/res/sounds.dart';
import 'package:dart2d/util/util.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:test/test.dart';
import 'lib/logging_helper.dart';
import 'lib/test_env.dart';
import 'lib/test_factories.dart';

void main() {

  late Sounds sounds;
  late FakeSoundFactory fakeSoundFactory;

  setUp(() {
    logOutputForTest();
    fakeSoundFactory = FakeSoundFactory();
    fakeSoundFactory.resetPlayedSounds();
    sounds = Sounds(fakeSoundFactory);
  });

  tearDown(() {
    assertNoLoggedWarnings();
  });

  test('preloadSounds_loadsAllSounds', () async {
    sounds.preloadSounds();
    await fakeSoundFactory.loadAllAudio();

    for (Sound s in Sound.values) {
      if (s != Sound.SILENCE) {
        expect(sounds.isLoaded(s), isTrue);
      }
    }
  });

  test('playOneSound_playsSameSound', () async {
    sounds.preloadSounds();
    await fakeSoundFactory.loadAllAudio();

    await sounds.playSound(Sound.BUZZ);
    await sounds.playSound(Sound.BUZZ);

    expect(fakeSoundFactory.getTotalPlayOuts(Sound.BUZZ), 2);
    expect(fakeSoundFactory.getCreatedAudioElements(Sound.BUZZ), 1);
  });

  test('soundDisabled_nothingPlays', () async {
    sounds.preloadSounds();
    await fakeSoundFactory.loadAllAudio();
    sounds.soundEnabled = false;

    await sounds.playSound(Sound.BUZZ);
    await sounds.playSound(Sound.BUZZ);

    expect(fakeSoundFactory.getTotalPlayOuts(Sound.BUZZ), 0);
    expect(fakeSoundFactory.getCreatedAudioElements(Sound.BUZZ), 1);
  });


  test('playMultipleSounds_playsDifferentElement', () async {
    sounds.preloadSounds();
    await fakeSoundFactory.loadAllAudio();

    await sounds.playSound(Sound.BUZZ, multiPlay: true);
    await sounds.playSound(Sound.BUZZ, multiPlay: true);
    await sounds.playSound(Sound.BUZZ, multiPlay: true);

    expect(fakeSoundFactory.getTotalPlayOuts(Sound.BUZZ), 3);
    expect(fakeSoundFactory.getCreatedAudioElements(Sound.BUZZ), 3);
  });


  test('playUsingPlayId_canCancelPlay', () async {
    sounds.preloadSounds();
    await fakeSoundFactory.loadAllAudio();

    await sounds.playSound(Sound.BUZZ, playId: "test");
    expect(fakeSoundFactory.getAudioElements(Sound.BUZZ)![0].paused, isFalse);
    sounds.stopPlayId("test");

    // Got paused.
    expect(fakeSoundFactory.getAudioElements(Sound.BUZZ)![0].paused, isTrue);
  });

  test('distinctPlayIds_doNotCutEachOtherOff', () async {
    sounds.preloadSounds();
    await fakeSoundFactory.loadAllAudio();

    await sounds.playSound(Sound.SNAKE_CLOUD_LOOP, playId: "sprite:1", pan: -0.5);
    await sounds.playSound(Sound.SNAKE_CLOUD_LOOP, playId: "sprite:2", pan: 0.5);

    final elements = fakeSoundFactory.getAudioElements(Sound.SNAKE_CLOUD_LOOP)!;
    expect(elements.length, 2);
    expect(elements[0].paused, isFalse);
    expect(elements[1].paused, isFalse);

    sounds.stopPlayId("sprite:1");
    expect(elements[0].paused, isTrue);
    expect(elements[1].paused, isFalse);
  });

  test('spriteSoundPlayId matches format stopped by removeSprite', () async {
    final String playId = WormWorld.spriteSoundPlayId(42);
    expect(playId, equals('sprite:42'));

    sounds.preloadSounds();
    await fakeSoundFactory.loadAllAudio();
    await sounds.playSound(Sound.SNAKE_CLOUD_LOOP, playId: playId);

    final elements = fakeSoundFactory.getAudioElements(Sound.SNAKE_CLOUD_LOOP)!;
    expect(elements.single.paused, isFalse);
    sounds.stopPlayId(WormWorld.spriteSoundPlayId(42));
    expect(elements.single.paused, isTrue);
  });

  test('prunes stale snd and tsnd keys from localStorage while keeping valid and unrelated keys', () {
    final TestLocalStorage storage = TestLocalStorage();
    final String nowMillis = DateTime.now().millisecondsSinceEpoch.toString();
    final String validUrl = Sound.BUZZ.url;
    storage[Sounds.cacheKeyFor('removed_old_sound.mp3')] =
        'data:audio/mp3;base64,AAAA';
    storage[Sounds.cacheTimestampKeyFor('removed_old_sound.mp3')] = nowMillis;
    storage[Sounds.cacheKeyFor(validUrl)] = 'data:audio/mp3;base64,BBBB';
    storage[Sounds.cacheTimestampKeyFor(validUrl)] = nowMillis;
    storage['playerName'] = 'Tester';
    storage['imglion88.png'] = 'data:image/png;base64,CCCC';

    final Sounds cachedSounds = Sounds(fakeSoundFactory, storage, ConfigParams({}));
    cachedSounds.verifySoundHashes = false;
    cachedSounds.loadSoundsFromNetwork();

    expect(storage[Sounds.cacheKeyFor('removed_old_sound.mp3')], isNull);
    expect(storage[Sounds.cacheTimestampKeyFor('removed_old_sound.mp3')], isNull);
    expect(storage[Sounds.cacheKeyFor(validUrl)],
        equals('data:audio/mp3;base64,BBBB'));
    expect(storage[Sounds.cacheTimestampKeyFor(validUrl)], equals(nowMillis));
    expect(storage['playerName'], equals('Tester'));
    expect(storage['imglion88.png'], equals('data:image/png;base64,CCCC'));
  });
}