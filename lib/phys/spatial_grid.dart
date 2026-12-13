import 'package:dart2d/sprites/sprites.dart';

class SpatialGrid {
  final double cellSize;
  final Map<int, List<Sprite>> _grid = {};

  SpatialGrid(this.cellSize);

  void clear() {
    for (final List<Sprite> cell in _grid.values) {
      cell.clear();
    }
  }

  void insert(Sprite sprite) {
    int x1 = (sprite.position.x / cellSize).floor();
    int y1 = (sprite.position.y / cellSize).floor();
    int x2 = ((sprite.position.x + sprite.size.x) / cellSize).floor();
    int y2 = ((sprite.position.y + sprite.size.y) / cellSize).floor();

    for (int x = x1; x <= x2; x++) {
      for (int y = y1; y <= y2; y++) {
        int key = _hash(x, y);
        (_grid[key] ??= <Sprite>[]).add(sprite);
      }
    }
  }

  Iterable<Sprite> query(Sprite sprite) {
    int x1 = (sprite.position.x / cellSize).floor();
    int y1 = (sprite.position.y / cellSize).floor();
    int x2 = ((sprite.position.x + sprite.size.x) / cellSize).floor();
    int y2 = ((sprite.position.y + sprite.size.y) / cellSize).floor();

    if (x1 == x2 && y1 == y2) {
      final List<Sprite>? cell = _grid[_hash(x1, y1)];
      if (cell == null || cell.isEmpty) return const <Sprite>[];
      if (cell.length == 1 && identical(cell[0], sprite)) {
        return const <Sprite>[];
      }
      return cell.where((Sprite s) => !identical(s, sprite));
    }

    final Set<Sprite> result = <Sprite>{};
    for (int x = x1; x <= x2; x++) {
      for (int y = y1; y <= y2; y++) {
        final List<Sprite>? cell = _grid[_hash(x, y)];
        if (cell != null) {
          for (int i = 0; i < cell.length; i++) {
            final Sprite s = cell[i];
            if (!identical(s, sprite)) {
              result.add(s);
            }
          }
        }
      }
    }
    return result;
  }

  Iterable<Sprite> queryArea(double xCenter, double yCenter, double radius) {
    int x1 = ((xCenter - radius) / cellSize).floor();
    int y1 = ((yCenter - radius) / cellSize).floor();
    int x2 = ((xCenter + radius) / cellSize).floor();
    int y2 = ((yCenter + radius) / cellSize).floor();

    Set<Sprite> result = {};
    for (int x = x1; x <= x2; x++) {
      for (int y = y1; y <= y2; y++) {
        int key = _hash(x, y);
        List<Sprite>? cell = _grid[key];
        if (cell != null) {
          result.addAll(cell);
        }
      }
    }
    return result;
  }

  int _hash(int x, int y) {
    // A simple hash function for grid coordinates.
    // Using a large prime to spread out the values.
    return x * 73856093 ^ y * 19349663;
  }

  String toString() {
    return "SpatialGrid[$cellSize] - sprites - ${_grid}";
  }
}
