/// The 12 playable ZooBlast world themes featured in the 4x3 world selector
/// and procedural cartoon world generator.
enum WorldThemeId {
  villa,
  spooky,
  volcano,
  glacier,
  candy,
  lunar,
  toyland,
  jungle,
  ocean,
  desert,
  farm,
  city,
}

const int DEFAULT_THEME_WIDTH = 2080;
const int DEFAULT_THEME_HEIGHT = 900;

class WorldThemeSpec {
  final WorldThemeId id;
  final String key;
  final String name;
  final String subtitle;
  final double gravity;
  final int width;
  final int height;
  final String accentColor;
  final String badgeText;
  final List<String> skyColors;

  const WorldThemeSpec({
    required this.id,
    required this.key,
    required this.name,
    required this.subtitle,
    this.gravity = 300.0,
    this.width = DEFAULT_THEME_WIDTH,
    this.height = DEFAULT_THEME_HEIGHT,
    required this.accentColor,
    this.badgeText = '',
    required this.skyColors,
  });

  bool get isLowGravity => gravity < 250.0;
}

const double DEFAULT_WORLD_GRAVITY = 300.0;
const double LUNAR_WORLD_GRAVITY = 145.0;

const List<WorldThemeSpec> WORLD_THEMES = [
  WorldThemeSpec(
    id: WorldThemeId.villa,
    key: 'villa',
    name: 'VILLA',
    subtitle: 'Crooked Garden',
    gravity: DEFAULT_WORLD_GRAVITY,
    accentColor: '#ffd23f',
    skyColors: ['#3eaef8', '#8adfff', '#fff9d6'],
  ),
  WorldThemeSpec(
    id: WorldThemeId.spooky,
    key: 'spooky',
    name: 'SPOOKY',
    subtitle: 'Haunted Keep',
    gravity: DEFAULT_WORLD_GRAVITY,
    accentColor: '#b96cff',
    skyColors: ['#241645', '#4c2b7a', '#7c4e96'],
  ),
  WorldThemeSpec(
    id: WorldThemeId.volcano,
    key: 'volcano',
    name: 'VOLCANO',
    subtitle: 'Lava Crater',
    gravity: DEFAULT_WORLD_GRAVITY,
    accentColor: '#ff6c36',
    skyColors: ['#3a1830', '#a6382c', '#ffb24c'],
  ),
  WorldThemeSpec(
    id: WorldThemeId.glacier,
    key: 'glacier',
    name: 'GLACIER',
    subtitle: 'Frosty Peaks',
    gravity: DEFAULT_WORLD_GRAVITY,
    accentColor: '#66ecff',
    skyColors: ['#3284d8', '#7ed8ff', '#e4fbff'],
  ),
  WorldThemeSpec(
    id: WorldThemeId.candy,
    key: 'candy',
    name: 'CANDY',
    subtitle: 'Sugar Rush',
    gravity: DEFAULT_WORLD_GRAVITY,
    accentColor: '#ff74b8',
    skyColors: ['#69c8ff', '#ffb8e0', '#fff4cc'],
  ),
  WorldThemeSpec(
    id: WorldThemeId.lunar,
    key: 'lunar',
    name: 'LUNAR',
    subtitle: 'Moon Mine Labyrinth',
    gravity: LUNAR_WORLD_GRAVITY,
    width: 2500,
    accentColor: '#ffe054',
    badgeText: 'LOW G',
    skyColors: ['#0a1026', '#16224a', '#263870'],
  ),
  WorldThemeSpec(
    id: WorldThemeId.toyland,
    key: 'toyland',
    name: 'TOY LAND',
    subtitle: 'Playroom Blocks',
    gravity: DEFAULT_WORLD_GRAVITY,
    accentColor: '#ff5252',
    skyColors: ['#36b2ff', '#9be4ff', '#fff7d4'],
  ),
  WorldThemeSpec(
    id: WorldThemeId.jungle,
    key: 'jungle',
    name: 'JUNGLE',
    subtitle: 'Ancient Ruins',
    gravity: DEFAULT_WORLD_GRAVITY,
    accentColor: '#a4e644',
    skyColors: ['#2e9c9a', '#6dd8a8', '#fff0b8'],
  ),
  WorldThemeSpec(
    id: WorldThemeId.ocean,
    key: 'ocean',
    name: 'OCEAN',
    subtitle: 'Sunken Ruins',
    gravity: DEFAULT_WORLD_GRAVITY,
    accentColor: '#38d8ff',
    badgeText: 'DEEP WATER',
    skyColors: ['#042b42', '#0b6485', '#2ec4d4'],
  ),
  WorldThemeSpec(
    id: WorldThemeId.desert,
    key: 'desert',
    name: 'DESERT',
    subtitle: 'Pyramid Dunes',
    gravity: DEFAULT_WORLD_GRAVITY,
    width: 2704, // +30% wider
    height: DEFAULT_THEME_HEIGHT,
    accentColor: '#ffae42',
    badgeText: 'WIDE',
    skyColors: ['#1b56b0', '#489cd4', '#ffd87a'],
  ),
  WorldThemeSpec(
    id: WorldThemeId.farm,
    key: 'farm',
    name: 'FARM',
    subtitle: 'Barnyard Bash',
    gravity: DEFAULT_WORLD_GRAVITY,
    accentColor: '#f26b3a',
    skyColors: ['#3eb0ff', '#98e2ff', '#fff7d4'],
  ),
  WorldThemeSpec(
    id: WorldThemeId.city,
    key: 'city',
    name: 'CITY',
    subtitle: 'Rooftops & Sewers',
    gravity: DEFAULT_WORLD_GRAVITY,
    width: 2160, // wider right-hand street for Big Rigs racing truck
    height: 1800, // +100% taller (3-level sewer system)
    accentColor: '#ff4dc4',
    badgeText: 'TALL',
    skyColors: ['#243566', '#724678', '#f28c54'],
  ),
];

const String GENERATED_MAP_PREFIX = 'gen:';

String encodeGeneratedMapName(WorldThemeId themeId, int seed) {
  final WorldThemeSpec spec = worldThemeById(themeId);
  return '$GENERATED_MAP_PREFIX${spec.key}:$seed';
}

WorldThemeSpec worldThemeById(WorldThemeId id) {
  for (final WorldThemeSpec spec in WORLD_THEMES) {
    if (spec.id == id) return spec;
  }
  return WORLD_THEMES.first;
}

WorldThemeSpec? worldThemeByKey(String key) {
  for (final WorldThemeSpec spec in WORLD_THEMES) {
    if (spec.key == key) return spec;
  }
  return null;
}

class ParsedGeneratedMap {
  final WorldThemeSpec theme;
  final int seed;

  const ParsedGeneratedMap(this.theme, this.seed);
}

ParsedGeneratedMap? parseGeneratedMapName(String? mapName) {
  if (mapName == null || !mapName.startsWith(GENERATED_MAP_PREFIX)) {
    return null;
  }
  final List<String> parts = mapName.split(':');
  if (parts.length < 3) return null;
  final WorldThemeSpec? theme = worldThemeByKey(parts[1]);
  final int? seed = int.tryParse(parts[2]);
  if (theme == null || seed == null) return null;
  return ParsedGeneratedMap(theme, seed);
}

WorldThemeSpec? themeFromMapName(String? mapName) {
  return parseGeneratedMapName(mapName)?.theme;
}
