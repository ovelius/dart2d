import 'package:dart2d/bindings/annotations.dart';
import 'package:injectable/injectable.dart';

enum ConfigParam {
  MAX_FRAGS,
  EXPLICIT_PEERS,
  BOT_ENABLED,
  INGRESS_BANDWIDTH,
  EGRESS_BANDWIDTH,
  DISABLE_CACHE,
  MAX_NETWORK_FRAMERATE,
  BLOOD,
  SANDBOX,
  MAX_QUALITY,
  TURN_RELAY_ONLY,
  GAME,
  PEER,
  AUTOBOT,
}

@LazySingleton(scope: 'world')
class ConfigParams {
  static Map<ConfigParam, String> _names = {
    ConfigParam.MAX_FRAGS: "maxFrags",
    ConfigParam.EXPLICIT_PEERS: "connectTo",
    ConfigParam.BOT_ENABLED: "bot",
    // Ingress bandwidth in kB/s.
    ConfigParam.INGRESS_BANDWIDTH: "ingress",
    // Egress bandwidth in kB/s.
    ConfigParam.EGRESS_BANDWIDTH: "egress",
    // Disabled explicit image caching.
    ConfigParam.DISABLE_CACHE: "nocache",
    ConfigParam.BLOOD: "blood",
    // How often to send data to network.
    ConfigParam.MAX_NETWORK_FRAMERATE: "max_net_frame",
    // Unlock all weapons permanently and disable the mystery weapon powerup.
    ConfigParam.SANDBOX: "sandbox",
    // Bypass device-specific quality tier & resolution caps (e.g. iOS).
    ConfigParam.MAX_QUALITY: "max_quality",
    // Force all WebRTC PeerConnections to be created with TURN and relay-only ICE policy (testing).
    ConfigParam.TURN_RELAY_ONLY: "turn_relay_only",
    // Target game UUID to join (from `#!game=<uuid>&peer=<id>` or query param).
    ConfigParam.GAME: "game",
    // Hint for the acting commander peer ID to connect to first.
    ConfigParam.PEER: "peer",
    // Combined with bot: auto-press Continue on win screen and pick random worlds.
    ConfigParam.AUTOBOT: "autobot",
  };
  static Map<ConfigParam, dynamic> _defaults = {
    ConfigParam.MAX_FRAGS: 10,
    ConfigParam.EXPLICIT_PEERS: [],
    ConfigParam.BOT_ENABLED: "",
    ConfigParam.INGRESS_BANDWIDTH: -1,
    ConfigParam.EGRESS_BANDWIDTH: -1,
    ConfigParam.DISABLE_CACHE: false,
    ConfigParam.BLOOD: -1,
    ConfigParam.MAX_NETWORK_FRAMERATE: -1,
    ConfigParam.SANDBOX: false,
    ConfigParam.MAX_QUALITY: false,
    ConfigParam.TURN_RELAY_ONLY: false,
    ConfigParam.GAME: "",
    ConfigParam.PEER: "",
    ConfigParam.AUTOBOT: false,
  };

  /// Parses both query parameters and `#!` / `#` hash parameters from [uri],
  /// normalizing keys to lowercase for case-insensitive lookup.
  static Map<String, List<String>> parseUriParams(Uri uri) {
    final Map<String, List<String>> merged = <String, List<String>>{};
    uri.queryParametersAll.forEach((String k, List<String> v) {
      merged[k.toLowerCase()] = List<String>.from(v);
    });
    String frag = uri.fragment;
    if (frag.startsWith('!')) {
      frag = frag.substring(1);
    }
    if (frag.startsWith('?')) {
      frag = frag.substring(1);
    }
    if (frag.contains('=')) {
      final Map<String, List<String>> fragParams =
          Uri(query: frag).queryParametersAll;
      fragParams.forEach((String k, List<String> v) {
        merged[k.toLowerCase()] = List<String>.from(v);
      });
    }
    return merged;
  }

  late Map<String, List<String>> _uriParams;

  ConfigParams(@Named(URI_PARAMS_MAP) Map<String, List<String>> uriParams) {
    _uriParams = <String, List<String>>{
      for (final MapEntry<String, List<String>> e in uriParams.entries)
        e.key.toLowerCase(): e.value,
    };
  }

  List<String>? _getParam(ConfigParam p) => _uriParams[_names[p]!.toLowerCase()];

  int getInt(ConfigParam p) {
    List<String>? data = _getParam(p);
    if (data != null && data.length > 0 && data[0].isNotEmpty) {
      return int.parse(data[0]);
    }
    return _defaults[p]!;
  }

  String getString(ConfigParam p) {
    List<String>? data = _getParam(p);
    if (data != null && data.length > 0 && data[0].isNotEmpty) {
      return data[0];
    }
    return _defaults[p];
  }

  List<String> getStringList(ConfigParam p) {
    List<String>? data = _getParam(p);
    if (data != null && data.length > 0 && data[0].isNotEmpty) {
      return data;
    }
    return List<String>.from(_defaults[p]);
  }

  bool getBool(ConfigParam p) {
    List<String>? data = _getParam(p);
    if (data != null && data.length > 0) {
      final String raw = data[0].trim().toLowerCase();
      if (raw == "false" || raw == "0") {
        return false;
      }
      return true;
    }
    return _defaults[p];
  }
}