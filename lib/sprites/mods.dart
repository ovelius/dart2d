import 'dart:math';
import 'package:logging/logging.dart' show Logger;

final Logger log_ = new Logger('Mod');
final Random _modRandom = new Random();

enum Mod {
  ZOOKA,
  DARTGUN,
  TV,
  BANANA,
  HYPER,
  COFFEE,
  LITTER,
  KITTEN,
  SNAIL,
  BRICK,
  SHOTGUN,
  HEDGEHOG,
  MOLE,
  BEEHIVE,
  PIGEON,
  SHARK,
  SKUNK,
  BLUEBOTTLE,
  PENCIL_YETI,
  ANVIL_PORTAL,
  DROWNING,
  LAVA,
  UNKNOWN,
}

typedef KillMessageBuilder = String Function(String killed, String killer);

Map<Mod, List<KillMessageBuilder>> _killedMessages = {
  Mod.ZOOKA: [
    (killed, killer) => "$killed got chomped by $killer's tiger rocket!",
    (killed, killer) => "$killed couldn't outrun $killer's Zooka tiger!",
    (killed, killer) => "$killed booped the snoot of $killer's Zooka!",
    (killed, killer) => "$killer's tiger rocket gave $killed a roaring blast!",
  ],
  Mod.DARTGUN: [
    (killed, killer) => "$killed was a bullseye for $killer's dart gun!",
    (killed, killer) => "$killer turned $killed into a dartboard!",
    (killed, killer) => "$killed got pinned by $killer's sharp dart!",
    (killed, killer) => "$killer scored triple-20 on $killed!",
  ],
  Mod.TV: [
    (killed, killer) => "$killed got a sugar rush from $killer's Jellybean Jet!",
    (killed, killer) => "$killed couldn't dodge $killer's bouncy jellybeans!",
    (killed, killer) => "$killer served $killed way too many jellybeans!",
    (killed, killer) => "$killed got beaned by $killer's Jellybean Jet!",
  ],
  Mod.BANANA: [
    (killed, killer) => "$killed went bananas over $killer's banana pancake!",
    (killed, killer) => "$killer served $killed an explosive pancake breakfast!",
    (killed, killer) => "$killed slipped right into $killer's banana stack!",
    (killed, killer) => "$killed got extra syrup from $killer's banana pancake!",
  ],
  Mod.COFFEE: [
    (killed, killer) => "$killed got charbroiled by $killer's Dragon Breath!",
    (killed, killer) => "$killer turned $killed into crispy ashes!",
    (killed, killer) => "$killed couldn't handle $killer's dragon fire!",
    (killed, killer) => "$killed got scorched by $killer's Dragon Breath!",
  ],
  Mod.LITTER: [
    (killed, killer) => "$killed got buried in $killer's cat litter box!",
    (killed, killer) => "$killer scooped $killed straight into the litter box!",
    (killed, killer) => "$killed had a catastrophic run-in with $killer's litter box!",
  ],
  Mod.KITTEN: [
    (killed, killer) => "$killed got pounced by $killer's runaway kitten!",
    (killed, killer) => "$killer's zoomie kitten blasted $killed to smithereens!",
    (killed, killer) => "$killed couldn't resist petting $killer's explosive kitten!",
    (killed, killer) => "$killed got purr-minated by $killer's escaped kitten!",
  ],
  Mod.BRICK: [
    (killed, killer) => "$killed ran straight into $killer's brick wall!",
    (killed, killer) => "$killer dropped a ton of bricks on $killed!",
    (killed, killer) => "$killed got bricked by $killer's masonry!",
  ],
  Mod.HYPER: [
    (killed, killer) => "$killed got swarmed by $killer's Snake pit!",
    (killed, killer) => "$killer's death-loop of snakes bit $killed to pieces!",
    (killed, killer) => "$killed wandered into $killer's Snake pit!",
    (killed, killer) => "$killed couldn't shake off $killer's biting snakes!",
  ],
  Mod.SNAIL: [
    (killed, killer) => "$killed got outrun by $killer's turbo snails!",
    (killed, killer) => "$killed got shell-shocked by $killer's Snailgun!",
    (killed, killer) => "$killer's rocket snails left $killed in the slime!",
    (killed, killer) => "$killed was way too slow for $killer's snails!",
  ],
  Mod.SHOTGUN: [
    (killed, killer) => "$killed got clucked out by $killer's Chicken shooter!",
    (killed, killer) => "$killer unleashed a furious flock of chickens on $killed!",
    (killed, killer) => "$killed was pecked to pieces by $killer's Chicken shooter!",
  ],
  Mod.HEDGEHOG: [
    (killed, killer) => "$killed stepped right on $killer's snoozing hedgehog!",
    (killed, killer) => "$killer's Spiky Hedgehog turned $killed into a pincushion!",
    (killed, killer) => "$killed woke up $killer's grumpy hedgehog mine!",
  ],
  Mod.MOLE: [
    (killed, killer) => "$killed got bunker-busted by $killer's Turbo Mole!",
    (killed, killer) => "$killer's hard-hat mole tunneled right under $killed!",
    (killed, killer) => "$killed couldn't hide behind walls from $killer's Turbo Mole!",
  ],
  Mod.BEEHIVE: [
    (killed, killer) => "$killed got swarmed by $killer's angry bees!",
    (killed, killer) => "$killer's buzzing beehive stung $killed into orbit!",
    (killed, killer) => "$killed poked $killer's Angry Beehive!",
  ],
  Mod.PIGEON: [
    (killed, killer) => "$killed got carpet-bombed by $killer's chubby pigeons!",
    (killed, killer) => "$killer called a Pigeon Strike right on $killed's head!",
    (killed, killer) => "$killed forgot to bring an umbrella for $killer's pigeons!",
  ],
  Mod.SHARK: [
    (killed, killer) => "$killed got chomped by $killer's Mega Shark!",
    (killed, killer) => "$killer's sunglasses shark made lunch out of $killed!",
    (killed, killer) => "$killed couldn't escape $killer's land shark!",
  ],
  Mod.SKUNK: [
    (killed, killer) => "$killed choked on $killer's Skunk cloud!",
    (killed, killer) => "$killer's toxic Skunk cloud knocked $killed out cold!",
    (killed, killer) => "$killed couldn't hold their breath in $killer's stink zone!",
  ],
  Mod.BLUEBOTTLE: [
    (killed, killer) => "$killed got splashed by $killer's BlueBottle Popper!",
    (killed, killer) => "$killer popped a jellyfish right in $killed's face!",
    (killed, killer) => "$killed got stung by $killer's floating bluebottle!",
  ],
  Mod.PENCIL_YETI: [
    (killed, killer) => "$killed got scribbled out by $killer's ugly Yeti!",
    (killed, killer) => "$killer's sketchy Yeti chewed up $killed!",
    (killed, killer) => "$killed was erased by $killer's Pencil Twist!",
    (killed, killer) => "$killer forgot a stencil and drew a Yeti that ate $killed!",
    (killed, killer) => "$killed became a snack in $killer's 2B pencil masterpiece!",
    (killed, killer) => "$killer's stick-figure Yeti thought $killed looked delicious!",
    (killed, killer) => "$killed couldn't outrun $killer's abominable doodle!",
    (killed, killer) => "$killer traced outside the lines and unleashed a Yeti on $killed!",
  ],
  Mod.ANVIL_PORTAL: [
    (killed, killer) => "$killed got flattened like a Looney Tune by $killer's Anvil Portal!",
    (killed, killer) => "$killer dropped a literal ton of iron on $killed!",
    (killed, killer) => "$killed looked up just in time for $killer's Anvil Portal!",
    (killed, killer) => "CLANG! $killer's sky anvil turned $killed into a pancake!",
  ],
  Mod.DROWNING: [
    (killed, killer) => "$killed got knocked into the deep blue by $killer!",
    (killed, killer) => "$killer sent $killed sleeping with the fishes!",
  ],
  Mod.LAVA: [
    (killed, killer) => "$killed got knocked into the molten lava by $killer!",
    (killed, killer) => "$killer turned $killed into volcano fondue!",
  ],
  Mod.UNKNOWN: [
    (killed, killer) => "$killed went poof thanks to $killer!",
    (killed, killer) => "$killed met a cartoon end courtesy of $killer!",
  ],
};

Map<Mod, String Function(String player)> _selfKillMessages = {
  Mod.ZOOKA: (p) => "$p got chomped by their own tiger rocket!",
  Mod.BANANA: (p) => "$p ate too much of their own banana pancake!",
  Mod.COFFEE: (p) => "$p breathed dragon fire on themselves!",
  Mod.LITTER: (p) => "$p jumped into their own cat litter box!",
  Mod.KITTEN: (p) => "$p got pounced by their own runaway kitten!",
  Mod.HYPER: (p) => "$p got bitten by their own Snake pit!",
  Mod.TV: (p) => "$p bounced into their own jellybeans!",
  Mod.SNAIL: (p) => "$p got caught by their own snails!",
  Mod.HEDGEHOG: (p) => "$p tripped over their own Spiky Hedgehog!",
  Mod.MOLE: (p) => "$p tunneled into their own Turbo Mole blast!",
  Mod.BEEHIVE: (p) => "$p got stung by their own Angry Beehive!",
  Mod.PIGEON: (p) => "$p stood right under their own Pigeon Strike!",
  Mod.SHARK: (p) => "$p got mistaken for bait by their own Mega Shark!",
  Mod.SKUNK: (p) => "$p forgot a gas mask for their own Skunk cloud!",
  Mod.BLUEBOTTLE: (p) => "$p popped their own BlueBottle Popper!",
  Mod.PENCIL_YETI: (p) => _yetiSelfMessages[_modRandom.nextInt(_yetiSelfMessages.length)](p),
  Mod.ANVIL_PORTAL: (p) => "$p stood right under their own Anvil Portal!",
  Mod.DROWNING: (p) => _drowningSelfMessages[_modRandom.nextInt(_drowningSelfMessages.length)](p),
  Mod.LAVA: (p) => _lavaSelfMessages[_modRandom.nextInt(_lavaSelfMessages.length)](p),
};

final List<String Function(String player)> _yetiSelfMessages = [
  (p) => "$p got eaten by their own sketchy drawing!",
  (p) => "$p should've used a stencil—their ugly Yeti ate them instead!",
  (p) => "$p's art teacher gave an F, and their Yeti gave a chomp!",
  (p) => "$p drew a Yeti so bad it decided to eat its creator!",
  (p) => "$p tried to shade a Yeti and got swallowed whole!",
  (p) => "$p's abominable doodle turned on its artist!",
  (p) => "$p clearly skipped art class—their own Yeti ate them!",
  (p) => "$p forgot the eraser and got chewed up by their own sketch!",
];

final List<String Function(String player)> _drowningSelfMessages = [
  (p) => "$p forgot their floaties!",
  (p) => "$p slept with the fishes!",
  (p) => "$p tried to breathe underwater!",
  (p) => "$p sank like an anchor!",
];

final List<String Function(String player)> _lavaSelfMessages = [
  (p) => "$p took a dip in molten lava!",
  (p) => "$p dug straight into the magma!",
  (p) => "$p tried to swim in lava!",
  (p) => "$p became extra crispy in the volcano!",
];

final List<String Function(String player)> _genericSelfKillMessages = [
  (p) => "$p outplayed themselves!",
  (p) => "$p went kaboom all by themselves!",
  (p) => "$p forgot which end of the gun points out!",
];

String killedMessage(String killed, String killer, Mod mod) {
  List<KillMessageBuilder>? options = _killedMessages[mod];
  if (options != null && options.isNotEmpty) {
    return options[_modRandom.nextInt(options.length)](killed, killer);
  }
  return "$killed was knocked out by $killer!";
}

String selfKillMessage(String player, Mod mod) {
  String Function(String)? specific = _selfKillMessages[mod];
  if (specific != null) {
    return specific(player);
  }
  return _genericSelfKillMessages[_modRandom.nextInt(_genericSelfKillMessages.length)](player);
}

const Map<Mod, String> _modDisplayNames = <Mod, String>{
  Mod.ZOOKA: "Zooka",
  Mod.DARTGUN: "Dart gun",
  Mod.TV: "Jellybean Jet",
  Mod.BANANA: "Banana pancake",
  Mod.HYPER: "Snake pit",
  Mod.COFFEE: "Dragon Breath",
  Mod.LITTER: "Cat litter box",
  Mod.KITTEN: "Runaway kitten",
  Mod.SNAIL: "Snailgun",
  Mod.BRICK: "Brick builder",
  Mod.SHOTGUN: "Chicken shooter",
  Mod.HEDGEHOG: "Spiky Hedgehog",
  Mod.MOLE: "Turbo Mole",
  Mod.BEEHIVE: "Angry Beehive",
  Mod.PIGEON: "Pigeon Strike",
  Mod.SHARK: "Mega Shark",
  Mod.SKUNK: "Skunk cloud",
  Mod.BLUEBOTTLE: "BlueBottle Popper",
  Mod.PENCIL_YETI: "Pencil twist",
  Mod.ANVIL_PORTAL: "Anvil Portal",
  Mod.DROWNING: "Water",
  Mod.LAVA: "Lava",
  Mod.UNKNOWN: "Unknown",
};

/// Returns a human-readable display name for [mod].
String modDisplayName(Mod mod) => _modDisplayNames[mod] ?? mod.name;

/// Returns a human-readable display name for [modIndex], or `"Unknown"` if out
/// of range.
String modDisplayNameFromIndex(int modIndex) {
  if (modIndex < 0 || modIndex >= Mod.values.length) {
    return "Unknown";
  }
  return modDisplayName(Mod.values[modIndex]);
}

const Map<Mod, int> _modWeaponIconIndices = <Mod, int>{
  Mod.SHOTGUN: 0,
  Mod.DARTGUN: 1,
  Mod.SNAIL: 3,
  Mod.BANANA: 4,
  Mod.LITTER: 5,
  Mod.KITTEN: 5,
  Mod.ZOOKA: 6,
  Mod.HYPER: 7,
  Mod.TV: 8,
  Mod.BRICK: 9,
  Mod.HEDGEHOG: 10,
  Mod.MOLE: 11,
  Mod.BEEHIVE: 12,
  Mod.PIGEON: 13,
  Mod.SKUNK: 14,
  Mod.SHARK: 15,
  Mod.COFFEE: 16,
  Mod.BLUEBOTTLE: 17,
  Mod.PENCIL_YETI: 18,
  Mod.ANVIL_PORTAL: 19,
};

/// Returns the weapon icon index for [modIndex], or `null` for non-weapon mods
/// or out-of-range indices.
int? modWeaponIconIndex(int modIndex) {
  if (modIndex < 0 || modIndex >= Mod.values.length) {
    return null;
  }
  return _modWeaponIconIndices[Mod.values[modIndex]];
}