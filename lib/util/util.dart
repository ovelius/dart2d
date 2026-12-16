library util;

import 'package:dart2d/net/state_updates.pb.dart';
import 'package:injectable/injectable.dart';

import 'package:dart2d/net/net.dart';
export 'fps_counter.dart';
export 'canvas_text_cache.dart';
export 'performance_governor.dart';
export 'hud_messages.dart';
export 'keystate.dart';
export 'mobile_controls.dart';
export 'bot.dart';
export 'gamestate.dart';
export 'config_params.dart';
export 'emojis.dart';
export 'random_names.dart';
export 'death_score_reporter.dart';
export 'death_score_taunts.dart';
export 'death_clip_recorder.dart';

@Singleton(scope: 'world')
class SelfPlayerInfoProvider {
  Network _network;
  SelfPlayerInfoProvider(this._network);

  PlayerInfoProto? getSelfInfo() {
    String peerId = _network.getPeer().getId();
    return _network.getGameState().playerInfoByConnectionId(peerId);
  }
}

T checkNotNull<T>(T t) {
  if (t == null) {
    throw new ArgumentError.notNull("Null not allowed!");
  }
  return t;
}

String formatBytes(int bytes) {
  if (bytes > 4 * 1024 * 1024) {
    return "${bytes ~/ (1024 * 1024)} MB";
  }
  if (bytes > 4 * 1024) {
    return "${bytes ~/ 1024} kB";
  }
  return "${bytes} B";
}

/// Returns true when the page is served from a local/debug origin
/// (`localhost` or port `8080`).
bool isDebugLocation(String hostname, String port) {
  return hostname.trim().toLowerCase() == 'localhost' || port.trim() == '8080';
}
