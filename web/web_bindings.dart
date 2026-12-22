import 'dart:convert';
import 'dart:js_interop';
import 'dart:async';
import 'dart:typed_data';
import 'package:dart2d/bindings/annotations.dart';
import 'package:dart2d/net/connection.dart';
import 'package:dart2d/net/negotiator.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/res/sounds.dart';
import 'package:dart2d/util/util.dart';
import 'package:logging/logging.dart';
import 'package:uuid/uuid.dart';
import 'package:injectable/injectable.dart';
import 'package:web/web.dart';

@JS()
external ImageData createImageData(int w, int h);
@JS()
external bool isTouchDevice();
@JS()
external String getRtcConnectionStats(RTCStatsReport stats);
@JS()
external void sendSignalingMessage(String src, String dst,String type, String payload);
@JS()
external void openFirebaseChannel(String id,
    JSFunction existingPeersCallback,
    JSFunction messageCallback,
    JSFunction errorCallback);
@JS()
external void setFireBaseConnection(bool online);

@JS()
external void setFirebasePeerListener(
    bool enabled, JSFunction? peerAddedCallback);
@JS()
external void setFirebaseGameMetadata(String selfId, String? gameJson);
@JS()
external void reportAnalyticsEvent(
    String action, String? category, int? value, String? label);

@Injectable(as : GaReporter)
class RealGaReporter extends GaReporter {
  reportEvent(String action, [String? category, int? count, String? label]) {
    reportAnalyticsEvent(action, category, count, label);
  }
}


@Singleton(as: ServerChannel)
class WebSocketServerChannel extends ServerChannel {
  late String id;
  bool _isConnected = false;
  final Map<String, PeerGameInfo> _peerGameInfo = {};
  PeerGameInfo? _selfGameInfo;
  StreamController<Map<String, String>> _eventStream = StreamController();
  StreamController<String> _peerAddedStream = StreamController();
  Completer<List<String>> _existingPeers = Completer();

  WebSocketServerChannel() {
    id = "peer-${Uuid().v4()}";
  }

  @override
  Map<String, PeerGameInfo> get peerGameInfo =>
      Map.unmodifiable(_peerGameInfo);

  @override
  void updateGameInfo(PeerGameInfo? info) {
    _selfGameInfo = info;
    if (_isConnected) {
      setFirebaseGameMetadata(
          id, info == null ? null : jsonEncode(info.toJson()));
    }
  }

  Future<List<String>> openAndReadExistingPeers() {
    openFirebaseChannel(id,
      this.existingPeersCallback.toJS,
      this.signalingMessageReceived.toJS,
      this.errorCallback.toJS);
    return _existingPeers.future;
  }

  void errorCallback(JSString err) {
    if (!_existingPeers.isCompleted) {
      _existingPeers.completeError(err.toDart);
    }
  }

  void existingPeersCallback(JSString json) {
    List<dynamic> existing = JsonCodec().decoder.convert(json.toDart);
    List<String> peers = [id];
    _peerGameInfo.clear();
    for (dynamic d in existing) {
      if (d is Map) {
        final dynamic peerId = d["id"];
        if (peerId is String) {
          peers.add(peerId);
          final PeerGameInfo? gameInfo = PeerGameInfo.fromJson(d["game"]);
          if (gameInfo != null) {
            _peerGameInfo[peerId] = gameInfo;
          }
        }
      }
    }
    _isConnected = true;
    if (_selfGameInfo != null) {
      setFirebaseGameMetadata(id, jsonEncode(_selfGameInfo!.toJson()));
    }
    if (!_existingPeers.isCompleted) {
      _existingPeers.complete(peers);
    }
  }

  void signalingMessageReceived(JSString json) {
    Map<dynamic, dynamic> message = JsonCodec().decoder.convert(json.toDart);
    _eventStream.sink.add(Map<String, String>.from(message));
  }

  void peerAddedReceived(JSString peerId, JSString? gameJson) {
    final String idStr = peerId.toDart;
    if (gameJson != null) {
      final PeerGameInfo? info =
          PeerGameInfo.fromJson(jsonDecode(gameJson.toDart));
      if (info != null) {
        _peerGameInfo[idStr] = info;
      }
    }
    _peerAddedStream.sink.add(idStr);
  }

  @override
  Stream<String> peerAddedStream() => _peerAddedStream.stream;

  @override
  void setListenForNewPeers(bool enabled) {
    setFirebasePeerListener(
        enabled, enabled ? this.peerAddedReceived.toJS : null);
  }

  sendData(String dst, String type, String payload) {
    sendSignalingMessage(id, dst, type, payload);
  }

  Stream<Map<String,String>> dataStream() {
    return _eventStream.stream;
  }

  void disconnect() {
    setFireBaseConnection(false);
    _isConnected = false;
  }

  void reconnect(String id) {
    if (_existingPeers.isCompleted) {
      _existingPeers = Completer();
    }
    setFireBaseConnection(true);
    openFirebaseChannel(id,
        this.existingPeersCallback.toJS,
        this.signalingMessageReceived.toJS,
        this.errorCallback.toJS);
  }

  bool isConnected() => _isConnected;
}

@Injectable(as: ImageFactory)
class HtmlImageFactory implements ImageFactory {
  @override
  bool get supportsRawFetch => true;

  @override
  Future<String?> fetchImageDataUrl(String url) async {
    try {
      final Response response = await window.fetch(url.toJS).toDart;
      if (!response.ok) {
        return null;
      }
      final JSArrayBuffer buffer = await response.arrayBuffer().toDart;
      final Uint8List bytes = buffer.toDart.asUint8List();
      return "data:image/png;base64,${base64Encode(bytes)}";
    } catch (_) {
      return null;
    }
  }

  @override
  create() {
    return HTMLImageElement();
  }

  @override
  createWithSrc(String src) {
    HTMLImageElement image = HTMLImageElement();
    image.src = src;
    return image;
  }

  @override
  createWithSize(int x, y) {
    HTMLImageElement image = HTMLImageElement();
    image.width = x;
    image.height = y;
    return image;
  }
}

@Injectable(as: SoundFactory)
class HtmlSoundFactory implements SoundFactory {
  @override
  bool get supportsRawFetch => true;

  @override
  Future<String?> fetchSoundDataUrl(String url, Sound s) async {
    try {
      final Response response = await window.fetch(url.toJS).toDart;
      if (!response.ok) {
        return null;
      }
      final JSArrayBuffer buffer = await response.arrayBuffer().toDart;
      final Uint8List bytes = buffer.toDart.asUint8List();
      final String mime = _audioMimeType(s.url);
      return "data:$mime;base64,${base64Encode(bytes)}";
    } catch (_) {
      return null;
    }
  }

  static String _audioMimeType(String filename) {
    if (filename.endsWith('.mp3')) return 'audio/mpeg';
    if (filename.endsWith('.wav')) return 'audio/wav';
    return 'audio/ogg';
  }

  @override
  HTMLAudioElement createWithSrc(String src, _) {
    HTMLAudioElement audioElement = HTMLAudioElement();
    audioElement.src = src;
    return audioElement;
  }
  @override
  HTMLAudioElement clone(HTMLAudioElement other, _) {
    return other.cloneNode() as HTMLAudioElement;
  }
}

@Injectable(as : ImageDataFactory)
class HtmlImageDataFactory implements ImageDataFactory {
  @override
  createWithSize(int w, h) {
    return createImageData(w, h);
  }
}

@Injectable(as: CanvasFactory)
class HtmlCanvasFactory implements CanvasFactory {
  @override
  createCanvas(int width, height) {
    HTMLCanvasElement canvas = HTMLCanvasElement();
    canvas.width = width;
    canvas.height = height;
    return canvas;
  }

}

class _HtmlBrowserStorage extends SessionStorage {
  final Storage _storage;
  _HtmlBrowserStorage(this._storage);

  @override
  String? getItem(String key) => _storage.getItem(key);

  @override
  void remove(String key) => _storage.removeItem(key);

  @override
  void setItem(String key, String value) => _storage.setItem(key, value);

  @override
  Iterable<String> keys() {
    final List<String> result = <String>[];
    for (int i = 0; i < _storage.length; i++) {
      final String? k = _storage.key(i);
      if (k != null) {
        result.add(k);
      }
    }
    return result;
  }
}

@Injectable(as : LocalStorage)
class HtmlLocalStorage extends _HtmlBrowserStorage {
  HtmlLocalStorage() : super(window.localStorage);
}

@Injectable(as : SessionStorage)
class HtmlSessionStorage extends _HtmlBrowserStorage {
  HtmlSessionStorage() : super(window.sessionStorage);
}

class HtmlCanvasWrapper implements WorldCanvas {
  HTMLCanvasElement htmlCanvasElement;
  HtmlCanvasWrapper(this.htmlCanvasElement);
  @override
  get context2D => htmlCanvasElement.context2D;
  @override
  int get height => htmlCanvasElement.height;
  @override
  int get width => htmlCanvasElement.width;
}

class HtmlScreenWrapper implements HtmlScreen {
  Screen screen;
  HtmlScreenWrapper(this.screen);
  @override
  get orientation => screen.orientation;
}

@module
abstract class HtmlDomBindingsModule {
  HtmlScreen get screen => HtmlScreenWrapper(window.screen);
  WorldCanvas getCanvas() {
    Element? canvasElement = (document.querySelector(
        "#canvas"));
    if (!(canvasElement is HTMLCanvasElement)) {
      throw "CanvasElement missing, expect to find it a #canvas";
    }
    return HtmlCanvasWrapper(canvasElement);
  }
  @Named(RELOAD_FUNCTION)
  Function get reload => () { window.location.reload(); };

  @Named(WORLD_WIDTH)
  int get worldWidth => getCanvas().width;

  @Named(WORLD_HEIGHT)
  int get worldHeight => getCanvas().height;

  @Named(URI_PARAMS_MAP)
  Map<String, List<String>> urlParams() => ConfigParams.parseUriParams(Uri.base);

  @Named(TOUCH_SUPPORTED)
  bool touchSupported() => isTouchDevice();
}


List<RTCIceServer> getIceServers() => [RTCIceServer(urls:'stun:turn.goog'.toJS)];

RTCConfiguration getRtcConfiguration() {
  return RTCConfiguration(iceServers:  getIceServers().toJS);
}

/**
 * This is where the WebRTC magic happens.
 */
@Injectable(as: ConnectionFactory)
class RtcConnectionFactory extends ConnectionFactory {
  final Logger log = new Logger('RtcConnectionFactory');
  /**
   * Try to connect to a remote peer.
   */
  connectTo(ConnectionWrapper wrapper, Negotiator negotiator) {
    final RTCConfiguration config = wrapper.forceTurnRelayOnly
        ? getRtcConfigurationWithTurn(relayOnly: true)
        : getRtcConfiguration();
    RTCPeerConnection connection = new RTCPeerConnection(config);
    _addConnectionListeners(wrapper, connection);
    RTCDataChannelInit init = RTCDataChannelInit(ordered: false, maxRetransmits: 0);
    RTCDataChannel channel = connection.createDataChannel('dart2d', init);
    channel.onopen = (Event event) {
      wrapper.readyDataChannel(channel);
      log.info("Outbound datachannel to ${wrapper.id} ready.");
    }.toJS;
    channel.onclose = (Event _) {
      wrapper.close("DataChannel closed");
    }.toJS;
    channel.onerror = (Event _) {
      log.warning(
          "Outbound datachannel error for ${wrapper.id} (readyState=${channel.readyState}).");
    }.toJS;
    channel.onmessage = (MessageEvent e) {
      if (!wrapper.hasReadyDataChannel()) {
        log.warning(
            "Receiving data on channel not marked as open, forcing open!");
        wrapper.readyDataChannel(channel);
      }
      wrapper.receiveData(e.data);
    }.toJS;

    _listenForAndSendIceCandidatesToPeer(connection, negotiator);
    connection.createOffer().toDart.then((desc) {
      RTCLocalSessionDescriptionInit localInit =
      RTCLocalSessionDescriptionInit();
      localInit.sdp = desc!.sdp;
      localInit.type = desc.type;
      connection.setLocalDescription(localInit).toDart.then((_) {
        negotiator.sdpReceived(desc.sdp, desc.type);
      });
    });
    return connection;
  }

  /**
   * Someone sent us an offer and wants to connect.
   */
  createInboundConnection(ConnectionWrapper wrapper,
      Negotiator negotiator, WebRtcDanceProto proto) {
    // Create a local peer object.
    final RTCConfiguration config = wrapper.forceTurnRelayOnly
        ? getRtcConfigurationWithTurn(relayOnly: true)
        : getRtcConfiguration();
    RTCPeerConnection connection = new RTCPeerConnection(config);
    _addConnectionListeners(wrapper, connection);
    // We expect there to be a datachannel available here eventually.
    connection.ondatachannel = (RTCDataChannelEvent e) {
      e.channel.onopen = (Event openEvent) {
        wrapper.readyDataChannel(e.channel);
        log.info("Inbound datachannel to ${negotiator.otherId} ready.");
      }.toJS;
      e.channel.onclose = (Event _) {
        wrapper.close("DataChannel closed");
      }.toJS;
      e.channel.onerror = (Event _) {
        log.warning(
            "Inbound datachannel error for ${negotiator.otherId} (readyState=${e.channel.readyState}).");
      }.toJS;
      e.channel.onmessage = (MessageEvent messageEvent) {
        if (!wrapper.hasReadyDataChannel()) {
          log.warning(
              "Receiving data on channel not marked as open, forcing open!");
          wrapper.readyDataChannel(e.channel);
        }
        wrapper.receiveData(messageEvent.data);
      }.toJS;
    }.toJS;
    // Set our local peers remote description, what type of data thus the other
    // peer want us to receive?
    RTCSessionDescriptionInit init = RTCSessionDescriptionInit(type: proto.sdpType, sdp: proto.sdp);
    _listenForAndSendIceCandidatesToPeer(connection, negotiator);
    connection.setRemoteDescription(init).toDart.then((_) {
      for (String candidate in proto.candidates) {
        _addIceCandidateReceived(connection, candidate);
      }
      connection.createAnswer().toDart.then((desc) {
        RTCLocalSessionDescriptionInit local = RTCLocalSessionDescriptionInit();
        local.sdp = desc!.sdp;
        local.type = desc.type;
        connection.setLocalDescription(local).toDart.then((_) {
          negotiator.sdpReceived(desc.sdp, desc.type);
        });
      });
    }).catchError((Object e) {
      log.warning("Failed to apply remote offer for ${negotiator.otherId}: $e");
    });
    return connection;
  }

  _addConnectionListeners(
      ConnectionWrapper wrapper, RTCPeerConnection connection) {
    wrapper.setRtcConnection(connection);

    connection.oniceconnectionstatechange = (Event _) {
      wrapper.setIceConnectionState(connection.iceConnectionState);
      if (connection.iceConnectionState == "checking") {
        // Do nothing...
      } else if (connection.iceConnectionState == "connected" ||
          connection.iceConnectionState == "completed") {
        wrapper.open();
      } else if (connection.iceConnectionState == 'closed') {
        wrapper.close("ICE closed!");
      } else if (connection.iceConnectionState == 'failed') {
        wrapper.error("ICE failed!");
      } else if (connection.iceConnectionState == 'disconnected') {
        // This technically not a final state...
        log.warning("Got ICE disconnected on ${wrapper.id} ");
      } else {
        log.warning(
            "Unhandled ICE connection state ${connection.iceConnectionState}");
      }
      log.info(
          "ICE connection to ${wrapper.id} state ${connection.iceConnectionState}");
    }.toJS;
  }

  handleGotAnswer(dynamic connection, WebRtcDanceProto proto) {
    RTCPeerConnection rtcPeerConnection = connection as RTCPeerConnection;
    if (rtcPeerConnection.signalingState != 'have-local-offer') {
      log.info(
          "Ignoring duplicate/stale answer in signalingState=${rtcPeerConnection.signalingState}");
      return;
    }
    RTCSessionDescriptionInit init =
        RTCSessionDescriptionInit(type: proto.sdpType, sdp: proto.sdp);
    rtcPeerConnection.setRemoteDescription(init).toDart.then((_) {
      for (String candidate in proto.candidates) {
        _addIceCandidateReceived(connection, candidate);
      }
    }).catchError((Object e) {
      log.warning("Failed to apply remote answer: $e");
    });
  }

  Future<String> getStats(dynamic connection) {
    return (connection as RTCPeerConnection).getStats().toDart
        .then((stats) => getRtcConnectionStats(stats));
  }

  _listenForAndSendIceCandidatesToPeer(
      RTCPeerConnection connection, Negotiator negotiator) {
    connection.onicecandidate = (RTCPeerConnectionIceEvent e) {
      if (e.candidate == null) {
        negotiator.onIceCandidate(null);
      } else {
        negotiator.onIceCandidate(e.candidate!.candidate);
        // In the event last candidate signaling isn't supported.
        new Timer(new Duration(milliseconds: 1500), () {negotiator.onIceCandidate(null);});
      }
    }.toJS;
  }

  _addIceCandidateReceived(
      dynamic connection, String iceCandidate) {
    RTCPeerConnection rtcPeerConnection = connection as RTCPeerConnection;
    RTCIceCandidateInit init = new RTCIceCandidateInit(candidate:iceCandidate, sdpMLineIndex:0);
    rtcPeerConnection.addIceCandidate(init);
  }
}

