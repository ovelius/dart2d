library phys;

import 'dart:math';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/phys/vec2.dart';

const double MIN =  0.000001;

bool collision(MovingSprite sprite1, MovingSprite sprite2, double duration) {
  if (sprite1 is PixelCollidable) {
    return (sprite1 as PixelCollidable).overlapsSpritePerPixel(sprite2);
  }
  if (sprite2 is PixelCollidable) {
    return (sprite2 as PixelCollidable).overlapsSpritePerPixel(sprite1);
  }
  Vec2 center1 = sprite1.centerPoint();
  Vec2 center2 = sprite2.centerPoint();

  Vec2 deltaPosition = new Vec2(
      center1.x - center2.x,
      center1.y - center2.y);

  Vec2 vel1 = sprite1.velocity.multiply(duration);
  Vec2 vel2 = sprite2.velocity.multiply(duration);


  Vec2 deltaVelocity = new Vec2(
      vel1.x - vel2.x,
      vel1.y - vel2.y);
  
  final double criticalDistance = sprite1.getRadius() + sprite2.getRadius();
  double deltaVSum = deltaVelocity.sum();
  deltaVSum *= deltaVSum;
  if (deltaVSum < MIN) {
    return deltaPosition.sum() < criticalDistance;
  }

  double timeCheck =
      Vec2.dotProduct(deltaPosition, deltaVelocity)
      / Vec2.dotProduct(deltaVelocity, deltaVelocity);

  Vec2 deltaRmin = deltaPosition - deltaVelocity.multiply(timeCheck);
  Vec2 deltaRend = deltaPosition - deltaVelocity;
  
  if (timeCheck < 1.0 && timeCheck > 0.0 && deltaRmin.sum() < criticalDistance) {
    return true;
  }
  if (deltaRend.sum() < criticalDistance) {
    return true;
  }
  return false;
}

const double EXPLOSION_FALLOFF_EXPONENT = 1.25;
const double EXPLOSION_VELOCITY_SCALE = 25.0;

int velocityForSingleSprite(
  MovingSprite sprite, Vec2 location, double radius, int radiusDamage) {
  if (radiusDamage <= 0 || radius <= 0.0) {
    return 0;
  }
  Vec2 angle = sprite.centerPoint() - location;
  double distance = angle.sum() - sprite.getRadius();
  if (distance < 0.0) {
    distance = 0.0;
  }
  if (distance < radius) {
    final double normalizedDistance = (distance / radius).clamp(0.0, 1.0);
    final double falloff =
        pow(1.0 - normalizedDistance, EXPLOSION_FALLOFF_EXPONENT).toDouble();
    int damage = min(radiusDamage, (radiusDamage * falloff).round());
    sprite.velocity +=
        angle.normalize().multiply(damage.toDouble() * EXPLOSION_VELOCITY_SCALE);
    return damage;
  }
  return 0;
}

class NetworkSnapshot {
  final double time;
  final Vec2 position;
  final Vec2 velocity;
  final double angle;

  NetworkSnapshot(this.time, this.position, this.velocity, this.angle);
}

/// Quake 2-style snapshot buffer & interpolator for smoothing remote sprites
/// between discrete network updates without affecting authoritative physics.
///
/// Step-by-step flow:
/// 1. [push] records each incoming network packet `(time, pos, vel, angle)` in a
///    small ring buffer (up to 4 snapshots) and adapts [_interpDelay] to the
///    observed packet interval + 15 ms jitter cushion (clamped to 40–140 ms).
///    If the sprite teleports (> 180 px), the buffer resets and snaps immediately.
/// 2. [advance] steps the local clock and computes `renderTime = _clock - _interpDelay`,
///    intentionally rendering slightly in the past so two packets bracket `renderTime`.
/// 3. **Interpolation**: When `renderTime` falls between two buffered snapshots `[a, b]`,
///    [renderPosition] and [renderAngle] are linearly interpolated between `a` and `b`
///    (preserving `angle > 2*pi` horizontal flip encoding without wrapping).
/// 4. **Switch to extrapolation**: Once `renderTime > latest.time` (we ran out of
///    newer snapshots due to packet delay/loss), we switch smoothly from `latest`
///    using kinematics (`pos + vel * extra + 0.5 * gravity * extra^2`,
///    `angle + rotationVelocity * extra`), capped at [MAX_EXTRAPOLATION_SECONDS] (500 ms).
class SnapshotInterpolator {
  static const double MAX_EXTRAPOLATION_SECONDS = 0.50;
  static const double TELEPORT_SNAP_DISTANCE_SQ = 180.0 * 180.0;

  final List<NetworkSnapshot> _snapshots = [];
  double _clock = 0.0;
  double _interpDelay = 0.065;
  double? _lastRenderTime;
  Vec2? renderPosition;
  double? renderAngle;

  bool get hasSnapshots => _snapshots.isNotEmpty;

  /// Records a new authoritative snapshot; returns true if the sprite snapped
  /// (first sample or teleport jump).
  bool push(Vec2 pos, Vec2 vel, double angle) {
    if (_snapshots.isEmpty) {
      renderPosition = null;
      renderAngle = null;
      _lastRenderTime = null;
      _snapshots.add(
          NetworkSnapshot(_clock, Vec2.copy(pos), Vec2.copy(vel), angle));
      return true;
    }
    final NetworkSnapshot latest = _snapshots.last;
    final double dx = pos.x - latest.position.x;
    final double dy = pos.y - latest.position.y;
    if (dx * dx + dy * dy > TELEPORT_SNAP_DISTANCE_SQ) {
      _snapshots.clear();
      renderPosition = null;
      renderAngle = null;
      _lastRenderTime = null;
      _snapshots.add(
          NetworkSnapshot(_clock, Vec2.copy(pos), Vec2.copy(vel), angle));
      return true;
    }
    final double arrivalDt = _clock - latest.time;
    if (arrivalDt > 0.005 && arrivalDt < 0.5) {
      final double targetDelay = (arrivalDt + 0.015).clamp(0.04, 0.14);
      _interpDelay = _interpDelay * 0.7 + targetDelay * 0.3;
    }
    if (arrivalDt < 0.0001) {
      _snapshots[_snapshots.length - 1] =
          NetworkSnapshot(_clock, Vec2.copy(pos), Vec2.copy(vel), angle);
      return false;
    }
    _snapshots
        .add(NetworkSnapshot(_clock, Vec2.copy(pos), Vec2.copy(vel), angle));
    if (_snapshots.length > 4) {
      _snapshots.removeAt(0);
    }
    return false;
  }

  /// Advances the local interpolation clock and updates [renderPosition] and
  /// [renderAngle] once at least 2 snapshots have arrived, extrapolating with
  /// velocity, [gravity], and [rotationVelocity] if snapshots run out.
  void advance(
    double duration, {
    Vec2? gravity,
    double rotationVelocity = 0.0,
  }) {
    if (_snapshots.isEmpty) {
      return;
    }
    _clock += duration;
    if (_snapshots.length < 2) {
      renderPosition = Vec2.copy(_snapshots.first.position);
      renderAngle = _snapshots.first.angle;
      return;
    }
    // Keep renderTime monotonic even if _interpDelay grows on jitter so
    // interpolated sprites never snap backward.
    double renderTime = _clock - _interpDelay;
    if (_lastRenderTime != null && renderTime < _lastRenderTime!) {
      renderTime = _lastRenderTime! + duration * 0.5;
    }
    _lastRenderTime = renderTime;
    // Step 1: Before the oldest buffered snapshot, hold at the first snapshot.
    if (renderTime <= _snapshots.first.time) {
      renderPosition = Vec2.copy(_snapshots.first.position);
      renderAngle = _snapshots.first.angle;
      return;
    }
    // Step 2: Interpolate between the two snapshots bracketing renderTime.
    for (int i = 0; i < _snapshots.length - 1; i++) {
      final NetworkSnapshot a = _snapshots[i];
      final NetworkSnapshot b = _snapshots[i + 1];
      if (renderTime <= b.time) {
        final double span = b.time - a.time;
        final double t =
            span > 0.0001 ? ((renderTime - a.time) / span).clamp(0.0, 1.0) : 1.0;
        renderPosition = Vec2(
          a.position.x + (b.position.x - a.position.x) * t,
          a.position.y + (b.position.y - a.position.y) * t,
        );
        // Preserve dart2d's angle > 2*pi horizontal flip encoding without wrapping.
        renderAngle = (b.angle - a.angle).abs() <= pi * 1.5
            ? a.angle + (b.angle - a.angle) * t
            : (t >= 0.5 ? b.angle : a.angle);
        return;
      }
    }
    // Step 3: Ran out of snapshots (renderTime > latest.time) — switch to
    // kinematic extrapolation from the latest snapshot, capped at 500 ms.
    final NetworkSnapshot latest = _snapshots.last;
    final double extra = min(renderTime - latest.time, MAX_EXTRAPOLATION_SECONDS);
    final double gx = gravity != null ? gravity.x : 0.0;
    final double gy = gravity != null ? gravity.y : 0.0;
    renderPosition = Vec2(
      latest.position.x +
          latest.velocity.x * extra +
          0.5 * gx * extra * extra,
      latest.position.y +
          latest.velocity.y * extra +
          0.5 * gy * extra * extra,
    );
    renderAngle = latest.angle + rotationVelocity * extra;
  }
}

