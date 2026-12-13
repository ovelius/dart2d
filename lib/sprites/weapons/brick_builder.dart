import 'dart:math';
import 'dart:typed_data';

import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/worlds/byteworld.dart';
import 'package:dart2d/worlds/worm_world.dart';
class BrickBuilder extends WorldDamageProjectile {
  static const String COLOR = "#aa3311";
  static const int COLOR_R = 170;
  static const int COLOR_G = 51;
  static const int COLOR_B = 17;
  static const int BRICK_WIDTH = 54;
  static const int BRICK_HEIGHT = 18;
  static const int MORTAR_WIDTH = 1;
  // Adjacent bricks share the 1px white mortar seam so interiors stay intact.
  static const int STEP_X = BRICK_WIDTH + MORTAR_WIDTH;
  static const int STEP_Y = BRICK_HEIGHT + MORTAR_WIDTH;
  static const int COLOR_TOLERANCE = 3;
  static const int SNAP_SEARCH_X = 34;
  static const int SNAP_SEARCH_Y = 18;

  BrickBuilder.createWithOwner(WormWorld world, LocalPlayerSprite owner, int damage, MovingSprite positionBase)
      : super(world, 0.0, 0.0, world.imageIndex().getImageIdByName("cake.png"), world.imageIndex()) {
    this.world = world;
    this.owner = owner;
    this.damage = damage;
    Vec2 ownerCenter = owner.centerPoint();
    this.size = new Vec2(5.0, 5.0);
    this.position.x = ownerCenter.x - size.x / 2;
    this.position.y = ownerCenter.y - size.y / 2;
    this.spriteType = SpriteType.CIRCLE;
    this.color = COLOR;
    this.velocity.x = cos(positionBase.angle);
    this.velocity.y = sin(positionBase.angle);
    this.velocity = this.velocity.multiply(500.0);
    this.velocity = owner.velocity + this.velocity;
  }

  static bool _matchesBrickRgb(int r, int g, int b, int a) {
    return a > 200 &&
        (r - COLOR_R).abs() <= COLOR_TOLERANCE &&
        (g - COLOR_G).abs() <= COLOR_TOLERANCE &&
        (b - COLOR_B).abs() <= COLOR_TOLERANCE;
  }

  static bool _matchesMortarRgb(int r, int g, int b, int a) {
    return a > 200 && r >= 250 && g >= 250 && b >= 250;
  }

  static bool _isBrickInBuffer(Uint8ClampedList data, int bufW, int bufH, int lx, int ly) {
    if (lx < 0 || ly < 0 || lx >= bufW || ly >= bufH) {
      return false;
    }
    int idx = (ly * bufW + lx) * 4;
    return _matchesBrickRgb(data[idx], data[idx + 1], data[idx + 2], data[idx + 3]);
  }

  static bool _isMortarInBuffer(Uint8ClampedList data, int bufW, int bufH, int lx, int ly) {
    if (lx < 0 || ly < 0 || lx >= bufW || ly >= bufH) {
      return false;
    }
    int idx = (ly * bufW + lx) * 4;
    return _matchesMortarRgb(data[idx], data[idx + 1], data[idx + 2], data[idx + 3]);
  }

  static bool _isBrickAtWorld(ByteWorld byteWorld, int wx, int wy, Uint8ClampedList? data, int minX, int minY, int bufW, int bufH) {
    if (data == null) {
      return byteWorld.matchesCpuTerrainRgb(
          wx, wy, COLOR_R, COLOR_G, COLOR_B, COLOR_TOLERANCE);
    }
    int lx = wx - minX;
    int ly = wy - minY;
    if (lx >= 0 && ly >= 0 && lx < bufW && ly < bufH) {
      return _isBrickInBuffer(data, bufW, bufH, lx, ly);
    }
    if (wx < 0 || wy < 0 || wx >= byteWorld.width || wy >= byteWorld.height) {
      return false;
    }
    Uint8ClampedList px = byteWorld.getImageDataFor(wx, wy, 1, 1);
    return _matchesBrickRgb(px[0], px[1], px[2], px[3]);
  }

  static bool _isMortarAtWorld(ByteWorld byteWorld, int wx, int wy, Uint8ClampedList? data, int minX, int minY, int bufW, int bufH) {
    if (data == null) {
      return byteWorld.isCpuTerrainWhite(wx, wy);
    }
    return _isMortarInBuffer(data, bufW, bufH, wx - minX, wy - minY);
  }

  static bool _isSlotOccupied(ByteWorld byteWorld, Point<int> slot, Uint8ClampedList? data, int minX, int minY, int bufW, int bufH) {
    // Sample the intact 2px perimeter edges (where exact COLOR is preserved for
    // pattern matching) so textured realistic brick centers still report occupied.
    final List<Point<int>> samples = [
      Point(slot.x + 1, slot.y + 1),
      Point(slot.x + BRICK_WIDTH - 2, slot.y + 1),
      Point(slot.x + 1, slot.y + BRICK_HEIGHT - 2),
      Point(slot.x + BRICK_WIDTH - 2, slot.y + BRICK_HEIGHT - 2),
      Point(slot.x + BRICK_WIDTH ~/ 2, slot.y + 1),
      Point(slot.x + BRICK_WIDTH ~/ 2, slot.y + BRICK_HEIGHT - 2),
    ];
    int hits = 0;
    for (Point<int> s in samples) {
      if (_isBrickAtWorld(byteWorld, s.x, s.y, data, minX, minY, bufW, bufH)) {
        hits++;
        if (hits >= 2) {
          return true;
        }
      }
    }
    return false;
  }

  /// Computes where a brick fired at [impact] with [velocity] would land, and
  /// whether it snapped onto an existing nearby brick in [byteWorld].
  static ({Point<int> origin, bool snappedToBrick}) previewAlignedOrigin(
      ByteWorld byteWorld, Vec2 impact, Vec2 velocity) {
    int impactX = impact.x.round();
    int impactY = impact.y.round();
    Point<int> defaultOrigin = Point(
      (impact.x - BRICK_WIDTH / 2).round(),
      (impact.y - BRICK_HEIGHT / 2).round(),
    );

    int bwWidth = byteWorld.width;
    int bwHeight = byteWorld.height;
    int padX = SNAP_SEARCH_X + BRICK_WIDTH + 2;
    int padY = SNAP_SEARCH_Y + BRICK_HEIGHT + 2;
    int minX = max(0, impactX - padX);
    int minY = max(0, impactY - padY);
    int maxX = min(bwWidth, impactX + padX);
    int maxY = min(bwHeight, impactY + padY);
    int bufW = maxX - minX;
    int bufH = maxY - minY;
    if (bufW <= 0 || bufH <= 0) {
      return (origin: defaultOrigin, snappedToBrick: false);
    }

    final Uint8ClampedList? data;
    if (byteWorld.hasCpuTerrainRgba) {
      data = null;
    } else {
      try {
        data = byteWorld.getImageDataFor(minX, minY, bufW, bufH);
      } catch (_) {
        return (origin: defaultOrigin, snappedToBrick: false);
      }
      if (data.length < bufW * bufH * 4) {
        return (origin: defaultOrigin, snappedToBrick: false);
      }
    }

    // Find the closest brick-colored pixel to the impact point within snap range.
    int searchMinX = max(minX, impactX - SNAP_SEARCH_X);
    int searchMaxX = min(maxX - 1, impactX + SNAP_SEARCH_X);
    int searchMinY = max(minY, impactY - SNAP_SEARCH_Y);
    int searchMaxY = min(maxY - 1, impactY + SNAP_SEARCH_Y);

    int? seedX;
    int? seedY;
    int bestDistSq = 1 << 30;
    for (int wy = searchMinY; wy <= searchMaxY; wy++) {
      int dy = wy - impactY;
      int dySq = dy * dy;
      for (int wx = searchMinX; wx <= searchMaxX; wx++) {
        int dx = wx - impactX;
        int distSq = dx * dx + dySq;
        if (distSq >= bestDistSq) {
          continue;
        }
        if (_isBrickAtWorld(byteWorld, wx, wy, data, minX, minY, bufW, bufH)) {
          bestDistSq = distSq;
          seedX = wx;
          seedY = wy;
          if (bestDistSq == 0) {
            break;
          }
        }
      }
      if (bestDistSq == 0) {
        break;
      }
    }

    if (seedX == null || seedY == null) {
      return (origin: defaultOrigin, snappedToBrick: false);
    }

    // Trace the detected brick's horizontal and vertical brick-colored spans.
    int leftX = seedX;
    while (leftX - seedX > -BRICK_WIDTH &&
        _isBrickAtWorld(byteWorld, leftX - 1, seedY, data, minX, minY, bufW, bufH)) {
      leftX--;
    }
    int rightX = seedX;
    while (rightX - leftX + 1 < BRICK_WIDTH &&
        _isBrickAtWorld(byteWorld, rightX + 1, seedY, data, minX, minY, bufW, bufH)) {
      rightX++;
    }
    int topY = seedY;
    while (topY - seedY > -BRICK_HEIGHT &&
        _isBrickAtWorld(byteWorld, seedX, topY - 1, data, minX, minY, bufW, bufH)) {
      topY--;
    }
    int bottomY = seedY;
    while (bottomY - topY + 1 < BRICK_HEIGHT &&
        _isBrickAtWorld(byteWorld, seedX, bottomY + 1, data, minX, minY, bufW, bufH)) {
      bottomY++;
    }

    // Recover the reference brick's top-left origin (even if one edge was cratered).
    int refX;
    if (rightX - leftX + 1 == BRICK_WIDTH ||
        _isMortarAtWorld(byteWorld, leftX - 1, seedY, data, minX, minY, bufW, bufH)) {
      refX = leftX;
    } else if (_isMortarAtWorld(byteWorld, rightX + 1, seedY, data, minX, minY, bufW, bufH)) {
      refX = rightX - BRICK_WIDTH + 1;
    } else {
      refX = leftX;
    }

    int refY;
    if (bottomY - topY + 1 == BRICK_HEIGHT ||
        _isMortarAtWorld(byteWorld, seedX, topY - 1, data, minX, minY, bufW, bufH)) {
      refY = topY;
    } else if (_isMortarAtWorld(byteWorld, seedX, bottomY + 1, data, minX, minY, bufW, bufH)) {
      refY = bottomY - BRICK_HEIGHT + 1;
    } else {
      refY = topY;
    }

    Point<int> above = Point(refX, refY - STEP_Y);
    Point<int> below = Point(refX, refY + STEP_Y);
    Point<int> left = Point(refX - STEP_X, refY);
    Point<int> right = Point(refX + STEP_X, refY);

    // Determine which face of the reference brick was hit.
    Point<int> primary;
    bool insideRef = impact.x >= refX &&
        impact.x < refX + BRICK_WIDTH &&
        impact.y >= refY &&
        impact.y < refY + BRICK_HEIGHT;
    if (insideRef && (velocity.x != 0.0 || velocity.y != 0.0)) {
      // Trace backwards along -velocity to find the exact entry face.
      double tX = double.infinity;
      Point<int> xSlot = left;
      if (velocity.x > 0) {
        tX = (impact.x - refX) / velocity.x;
        xSlot = left;
      } else if (velocity.x < 0) {
        tX = (refX + BRICK_WIDTH - impact.x) / (-velocity.x);
        xSlot = right;
      }
      double tY = double.infinity;
      Point<int> ySlot = above;
      if (velocity.y > 0) {
        tY = (impact.y - refY) / velocity.y;
        ySlot = above;
      } else if (velocity.y < 0) {
        tY = (refY + BRICK_HEIGHT - impact.y) / (-velocity.y);
        ySlot = below;
      }
      primary = tX < tY ? xSlot : ySlot;
    } else {
      double dx = impact.x - (refX + BRICK_WIDTH / 2.0);
      double dy = impact.y - (refY + BRICK_HEIGHT / 2.0);
      double normX = dx.abs() / (BRICK_WIDTH / 2.0);
      double normY = dy.abs() / (BRICK_HEIGHT / 2.0);
      if (normX > normY) {
        primary = dx < 0 ? left : right;
      } else {
        primary = dy <= 0 ? above : below;
      }
    }

    List<Point<int>> candidates = [above, below, left, right];
    candidates.remove(primary);
    candidates.sort((a, b) {
      double adx = (a.x + BRICK_WIDTH / 2.0) - impact.x;
      double ady = (a.y + BRICK_HEIGHT / 2.0) - impact.y;
      double bdx = (b.x + BRICK_WIDTH / 2.0) - impact.x;
      double bdy = (b.y + BRICK_HEIGHT / 2.0) - impact.y;
      return (adx * adx + ady * ady).compareTo(bdx * bdx + bdy * bdy);
    });
    candidates.insert(0, primary);

    for (Point<int> slot in candidates) {
      if (!_isSlotOccupied(byteWorld, slot, data, minX, minY, bufW, bufH)) {
        return (origin: slot, snappedToBrick: true);
      }
    }
    return (origin: primary, snappedToBrick: true);
  }

  explode() {
    Vec2 brickSize = new Vec2(BRICK_WIDTH.toDouble(), BRICK_HEIGHT.toDouble());
    Point<int> origin =
        previewAlignedOrigin(world.byteWorld, centerPoint(), velocity).origin;
    Vec2 brickPosition = new Vec2(origin.x.toDouble(), origin.y.toDouble());
    Vec2 outerPosition = new Vec2(
        (origin.x - MORTAR_WIDTH).toDouble(),
        (origin.y - MORTAR_WIDTH).toDouble());

    world.fillRectAt(
        outerPosition,
        new Vec2(
            (BRICK_WIDTH + MORTAR_WIDTH * 2).toDouble(),
            (BRICK_HEIGHT + MORTAR_WIDTH * 2).toDouble()),
        "#ffffff");
    world.fillRectAt(brickPosition, brickSize, COLOR);
    this.remove = true;
  }
}

