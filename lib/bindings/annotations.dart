import 'dart:async';

import 'package:dart2d/net/connection.dart';
import 'package:dart2d/net/negotiator.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:web/web.dart';
import 'package:dart2d/res/sounds.dart';


const WORLD_WIDTH = "world_width";
const WORLD_HEIGHT= "world_height";
const SERVER_FPS_COUNTER = "server_fps_counter";
const RELOAD_FUNCTION = "reload_function";
const URI_PARAMS_MAP = 'uri_params_map';
const TOUCH_SUPPORTED = 'touch_supported';

abstract class WorldCanvas {
  dynamic get context2D;
  int get width;
  int get height;
}

abstract class LocalStorage {
  void setItem(String key, String value);
  String? getItem(String key);
  void remove(String key);
  Iterable<String> keys() => const <String>[];
  bool containsKey(String key) {
    return getItem(key) != null;
  }
  operator [](String key) => getItem(key);
  operator []=(String key, String value) => setItem(key, value);
}

abstract class SessionStorage extends LocalStorage {}

abstract class ByteWorldCanvas implements WorldCanvas {
}

abstract class HtmlScreen {
  dynamic get orientation;
}

abstract class CanvasFactory {
  dynamic createCanvas(int width, height);
}

class RtcPeerConnectionFactory {
  const RtcPeerConnectionFactory();
}

abstract class ImageDataFactory {
  dynamic createWithSize(int x,y);
}

abstract class ImageFactory {
  dynamic create();
  dynamic createWithSrc(String src);
  dynamic createWithSize(int x,y);
  bool get supportsRawFetch => false;
  Future<String?> fetchImageDataUrl(String url) async => null;
}

abstract class SoundFactory {
  HTMLAudioElement clone(HTMLAudioElement other, Sound s);
  HTMLAudioElement createWithSrc(String src, Sound s);
  bool get supportsRawFetch => false;
  Future<String?> fetchSoundDataUrl(String url, Sound s) async => null;
}

abstract class GaReporter {
  static const int MAX_ERRORS_PER_SESSION = 10;
  static const int MAX_ERROR_DESCRIPTION_CHARS = 100;

  final Set<String> _reportedErrorKeys = <String>{};

  reportEvent(String action, [String category, int count, String label]);

  /// Reports an error or uncaught exception via GA4 `exception` events,
  /// deduplicating repeated errors and truncating to GA4's 100-char limit.
  void reportError(String source, Object error,
      {StackTrace? stackTrace, bool fatal = false}) {
    if (_reportedErrorKeys.length >= MAX_ERRORS_PER_SESSION) {
      return;
    }
    final String description =
        formatErrorDescription(source, error, stackTrace: stackTrace);
    final String key = '${fatal ? '1' : '0'}:$description';
    if (!_reportedErrorKeys.add(key)) {
      return;
    }
    reportEvent(
      'exception',
      fatal ? 'fatal' : 'error',
      fatal ? 1 : 0,
      description,
    );
  }

  static String formatErrorDescription(String source, Object error,
      {StackTrace? stackTrace}) {
    final String msg = error.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    String text = source.isEmpty ? msg : '$source: $msg';
    String suffix = '';
    if (stackTrace != null) {
      final List<String> coords = <String>[];
      final RegExp coordPattern = RegExp(r':(\d+:\d+)');
      for (final String line in stackTrace.toString().split('\n')) {
        final Match? m = coordPattern.firstMatch(line);
        if (m != null) {
          final String loc = m.group(1)!;
          if (!coords.contains(loc)) {
            coords.add(loc);
            if (coords.length >= 3) {
              break;
            }
          }
        }
      }
      if (coords.isNotEmpty) {
        suffix = ' @ ${coords.join('<')}';
      } else {
        final String firstFrame = stackTrace
            .toString()
            .split('\n')
            .map((String line) => line.trim())
            .firstWhere((String line) => line.isNotEmpty, orElse: () => '');
        if (firstFrame.isNotEmpty) {
          suffix = ' @ $firstFrame';
        }
      }
    }
    if (suffix.isNotEmpty && suffix.length < MAX_ERROR_DESCRIPTION_CHARS) {
      final int maxPrefix = MAX_ERROR_DESCRIPTION_CHARS - suffix.length;
      if (text.length > maxPrefix) {
        text = text.substring(0, maxPrefix);
      }
      return '$text$suffix';
    }
    if (text.length > MAX_ERROR_DESCRIPTION_CHARS) {
      return text.substring(0, MAX_ERROR_DESCRIPTION_CHARS);
    }
    return text;
  }
}

class PeerGameInfo {
  final String gameId;
  final String mapName;
  final int protocolVersion;
  final int playerCount;
  final bool inLobby;

  const PeerGameInfo({
    required this.gameId,
    required this.mapName,
    required this.protocolVersion,
    this.playerCount = 1,
    this.inLobby = false,
  });

  Map<String, dynamic> toJson() => {
        'gameId': gameId,
        'mapName': mapName,
        'protocolVersion': protocolVersion,
        'playerCount': playerCount,
        'inLobby': inLobby,
      };

  static PeerGameInfo? fromJson(dynamic raw) {
    if (raw is! Map) {
      return null;
    }
    final dynamic gameId = raw['gameId'];
    final dynamic mapName = raw['mapName'];
    final dynamic version = raw['protocolVersion'];
    final dynamic playerCount = raw['playerCount'];
    final dynamic inLobby = raw['inLobby'];
    if (gameId is! String ||
        mapName is! String ||
        version is! num) {
      return null;
    }
    return PeerGameInfo(
      gameId: gameId,
      mapName: mapName,
      protocolVersion: version.toInt(),
      playerCount: playerCount is num ? playerCount.toInt() : 1,
      inLobby: inLobby is bool ? inLobby : false,
    );
  }
}

abstract class ServerChannel {
  /*
   The first item returned is expected to be our own PeerId.
   */
  Future<List<String>> openAndReadExistingPeers();
  sendData(String dst, String type, String payload);
  Stream<Map<String, String>> dataStream();
  Stream<String> peerAddedStream() => const Stream.empty();
  void setListenForNewPeers(bool enabled) {}
  Map<String, PeerGameInfo> get peerGameInfo => const {};
  void updateGameInfo(PeerGameInfo? info) {}

  void disconnect();
  void reconnect(String id);
  bool isConnected();
}

abstract class ConnectionFactory {
  /**
   * Us trying to connect to someone.
   */
  connectTo(ConnectionWrapper wrapper, Negotiator negotiator);
  /**
   * Callback for someone trying to connection to us.
   */
  createInboundConnection(ConnectionWrapper wrapper, Negotiator negotiator, WebRtcDanceProto proto);
  /**
   * Handle receiving that answer.
   */
  handleGotAnswer(dynamic connection, WebRtcDanceProto proto);

  Future<String> getStats(dynamic connection);
}

