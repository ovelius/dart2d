import 'dart:math';

/// Curated death score taunt pools keyed by highlight category, mixing
/// classic quips with 2021-2026 pop-culture references.
const Map<String, List<String>> DEATH_SCORE_TAUNTS = <String, List<String>>{
  'chain_5': <String>[
    'Everything that could go wrong just did!',
    'Everything Everywhere All at Once—and you died in all of them!',
    'Rolled a natural 1 in Baldur\'s Gate 3 five times in a row!',
    'We got a 5-step disaster before GTA 6!',
  ],
  'chain_3': <String>[
    'What a chain reaction of chaos!',
    'Pure Squid Game dominoes—and you were glass tile #1!',
    'Straight out of a Spider-Verse multiverse collision!',
  ],
  'Roped Killer Shot': <String>[
    'Good job attaching your rope to that projectile!',
    'Your Innie forgot how grappling hooks work!',
    'Held onto that rocket like a Helldiver riding a 500kg bomb!',
    'Bro really tried to ride the rocket to Arrakis!',
  ],
  'Rope-to-Shot': <String>[
    'Why did you grapple a flying projectile?!',
    'Spider-Man would NOT approve that web-swing!',
    'Grappling a live missile—zero survival instincts!',
  ],
  'Player Grapple': <String>[
    'Maybe don\'t grapple that player next time!',
    'Red Light, Green Light—you grappled on Red!',
    'Attached yourself to the main character and paid for it!',
  ],
  'Clutch Revenge': <String>[
    'They grabbed a powerup at 1 HP and sent you packing!',
    'You triggered their Elden Ring second phase!',
    'Call an ambulance... but not for them!',
    'Anime protagonist power-up at 1 HP—gg!',
  ],
  'Near-Death Clutch': <String>[
    'Grabbed a powerup at death\'s door—almost!',
    'Rolled a nat 19 on the death save, still went down!',
    'Used the last Estus flask a split second too late!',
  ],
  'Mutual Karma': <String>[
    'Instant karma: you both went down together!',
    'True Barbenheimer energy—nobody walked away!',
    'Mutual destruction! Both Eliminated in Round 1!',
  ],
  'Total Chaos': <String>[
    'Absolute mayhem—everyone was catching strays!',
    'Friendly fire isn\'t! Welcome to Helldivers!',
    'Pure Arcane Season 2 finale energy in here!',
    'Emergency Meeting! Everyone is taking damage!',
  ],
  'Multi-Hit Chaos': <String>[
    'Caught in the crossfire of pure chaos!',
    'Wrong place, wrong timeline!',
    'Just collateral damage in somebody else\'s highlight reel!',
  ],
  'Self-Own': <String>[
    'Congratulations, you played yourself!',
    'Ejected yourself—and you weren\'t even the Impostor!',
    'YOU DIED (to yourself, Tarnished)!',
    'Friendly fire is definitely on!',
  ],
  'Crossfire': <String>[
    'Everyone wanted a piece of you!',
    'Got jumped like a boss fight in Elden Ring!',
    'Whole lobby teamed up like an Avengers cameo!',
  ],
  'Mid-Air': <String>[
    'Style points for dying mid-air!',
    'Didn\'t stick the superhero landing!',
    'Sniped out of the sky like a supply drop!',
  ],
  'High-Speed': <String>[
    'Mach 5 faceplant!',
    'Too fast, too furious—straight into the wall!',
    'Hit the ground at Top Gun Maverick speed!',
  ],
  'Overkill': <String>[
    'Did you really need THAT much damage?!',
    '500kg bomb for a single bug—respect!',
    'Zero chill—that was a Mortal Kombat Fatality!',
  ],
  'Turbo Shark Backfire': <String>[
    'You really jumped the shark—after boosting it!',
    'Fed the shark nitro and became its DoorDash!',
    'Baby Shark got a turbo boost and chose violence!',
  ],
  'Turbo Shark': <String>[
    'That shark went full turbo on you!',
    'Faster than Jaws on an energy drink!',
    'Shai-Hulud? Nope—turbo shark with sunglasses!',
  ],
  'Spin Interrupted': <String>[
    'Died before the mystery wheel even stopped!',
    'Lost the gacha pull AND your life!',
    'Wordle streak broken on guess #1!',
  ],
  'Famous Last Words': <String>[
    'Famous last words—mid-emoji!',
    'Sent an emoji instead of dodging—peak cinema!',
    'Taunted first, respawned second!',
  ],
  'Spawn Speedrun': <String>[
    'New personal best: died right off spawn!',
    'Any% death speedrun—new world record!',
    'Spawned in, immediately got Squid Game\'d!',
  ],
  'Icarus': <String>[
    'Flew too close to the sun and ran out of fuel!',
    'Skywalker with no fuel left in the tank!',
    'Jetpack battery hit 0% at the worst possible moment!',
  ],
  'From Beyond': <String>[
    'Killed from beyond the grave!',
    'Posthumous elimination—their ghost sends regards!',
    'Dead men DO tell tales... with explosives!',
  ],
  'Floor Removed': <String>[
    'Look down next time—the floor left the chat!',
    'Wile E. Coyote called—he wants his gravity back!',
    'Squid Game glass bridge moment right there!',
  ],
  'Double Ambush': <String>[
    'Hit with the old bait-and-switch combo!',
    'Wombo combo! Happy feet, that ain\'t Falco!',
    'Tag-teamed like a Spider-Verse villain squad!',
  ],
};

final Random _defaultTauntRandom = Random();

/// Picks a random taunt variant for [key], or returns `null` if unknown.
String? pickDeathScoreTaunt(String key, [Random? random]) {
  final List<String>? variants = DEATH_SCORE_TAUNTS[key];
  if (variants == null || variants.isEmpty) {
    return null;
  }
  final Random rng = random ?? _defaultTauntRandom;
  return variants[rng.nextInt(variants.length)];
}
