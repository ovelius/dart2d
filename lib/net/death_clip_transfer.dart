import 'dart:math';
import 'dart:typed_data';

import 'package:dart2d/net/net.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/util/death_clip_recorder.dart';
import 'package:dart2d/util/mp4_muxer.dart';

class _CachedRemoteClip {
  final Uint8List mp4Bytes;
  final int score;
  final String label;

  _CachedRemoteClip(this.mp4Bytes, this.score, this.label);
}

/// Handles chunked P2P / commander-relayed MP4 death clip transfers so any
/// player can watch another player's best death replay from the win table.
class DeathClipTransferManager {
  static const int CHUNK_SIZE = 16384;
  static const double CHUNK_RETRY_SECONDS = 1.5;
  static const int MAX_RETRIES = 4;

  final Network _network;
  final DeathClipRecorder _recorder;
  final Map<String, _CachedRemoteClip> _remoteCache =
      <String, _CachedRemoteClip>{};

  String? _activeTargetId;
  String _activeTitle = '';
  Uint8List? _incomingBuffer;
  int _receivedBytes = 0;
  int _totalSize = 0;
  int _incomingScore = 0;
  String _incomingLabel = '';
  int _retries = 0;
  double _retryTimer = 0.0;

  DeathClipTransferManager(
    this._network,
    this._recorder,
    PacketListenerBindings bindings,
  ) {
    bindings.bindHandler(StateUpdate_Update.deathClipRequest,
        (ConnectionWrapper conn, StateUpdate update) {
      _handleRequest(conn, update.deathClipRequest);
    });
    bindings.bindHandler(StateUpdate_Update.deathClipResponse,
        (ConnectionWrapper conn, StateUpdate update) {
      _handleResponse(conn, update.deathClipResponse);
    });
  }

  bool get hasActiveTransfer => _activeTargetId != null;

  void reset() {
    cancelActiveRequest();
    _remoteCache.clear();
  }

  void cancelActiveRequest() {
    _activeTargetId = null;
    _activeTitle = '';
    _incomingBuffer = null;
    _receivedBytes = 0;
    _totalSize = 0;
    _incomingScore = 0;
    _incomingLabel = '';
    _retries = 0;
    _retryTimer = 0.0;
  }

  void requestClipForPlayer(String targetPlayerId, String playerName) {
    final String myId = _network.peer.id ?? '';
    if (targetPlayerId == myId) {
      cancelActiveRequest();
      _recorder.showLocalReplay();
      return;
    }

    final _CachedRemoteClip? cached = _remoteCache[targetPlayerId];
    if (cached != null) {
      cancelActiveRequest();
      _recorder.showRemoteReplay(cached.mp4Bytes, cached.score, cached.label);
      return;
    }

    _activeTargetId = targetPlayerId;
    _activeTitle = '$playerName — Death Replay';
    _incomingBuffer = null;
    _receivedBytes = 0;
    _totalSize = 0;
    _incomingScore = 0;
    _incomingLabel = '';
    _retries = 0;
    _retryTimer = CHUNK_RETRY_SECONDS;

    _recorder.showRemoteLoading(
      _activeTitle,
      0,
      0,
      statusText: 'Requesting replay from $playerName...',
      onClose: cancelActiveRequest,
    );
    _sendChunkRequest(0, CHUNK_SIZE);
  }

  void tick(double duration) {
    if (_activeTargetId == null || duration <= 0.0) {
      return;
    }
    _retryTimer -= duration;
    if (_retryTimer > 0.0) {
      return;
    }
    if (_retries >= MAX_RETRIES) {
      final String title = _activeTitle;
      cancelActiveRequest();
      _recorder.showRemoteLoading(
        title,
        0,
        0,
        statusText: 'Replay transfer timed out.',
      );
      return;
    }
    _retries++;
    _retryTimer = CHUNK_RETRY_SECONDS;
    final int end = _totalSize > 0
        ? min(_receivedBytes + CHUNK_SIZE, _totalSize)
        : _receivedBytes + CHUNK_SIZE;
    _sendChunkRequest(_receivedBytes, end);
  }

  ConnectionWrapper? _connectionToward(String peerId) {
    final Map<String, ConnectionWrapper> conns = _network.safeActiveConnections();
    final ConnectionWrapper? direct = conns[peerId];
    if (direct != null && direct.isValidGameConnection()) {
      return direct;
    }
    final ConnectionWrapper? commander = _network.getServerConnection();
    if (commander != null && commander.isValidGameConnection()) {
      return commander;
    }
    return null;
  }

  void _sendChunkRequest(int startByte, int endByte) {
    final String? targetId = _activeTargetId;
    final String myId = _network.peer.id ?? '';
    if (targetId == null || myId.isEmpty) {
      return;
    }
    final ConnectionWrapper? conn = _connectionToward(targetId);
    if (conn == null) {
      return;
    }
    conn.sendSingleUpdate(
      StateUpdate()
        ..deathClipRequest = (DeathClipRequest()
          ..targetPlayerId = targetId
          ..requesterId = myId
          ..startByte = startByte
          ..endByte = endByte),
    );
  }

  void _handleRequest(ConnectionWrapper fromConn, DeathClipRequest req) {
    final String myId = _network.peer.id ?? '';
    if (req.targetPlayerId == myId) {
      final Uint8List? mp4 = _recorder.getLocalBestClipMp4();
      final BestDeathClip? clip = _recorder.buffer.bestClip;
      if (mp4 == null || clip == null || mp4.isEmpty) {
        return;
      }
      final int start = max(0, req.startByte);
      if (start >= mp4.length) {
        return;
      }
      final int requestedEnd =
          req.hasEndByte() ? req.endByte : (start + CHUNK_SIZE);
      final int end = min(mp4.length, min(requestedEnd, start + CHUNK_SIZE));
      if (end <= start) {
        return;
      }
      fromConn.sendSingleUpdate(
        StateUpdate()
          ..deathClipResponse = (DeathClipResponse()
            ..ownerId = myId
            ..requesterId = req.requesterId
            ..startByte = start
            ..data = mp4.sublist(start, end)
            ..totalSize = mp4.length
            ..score = clip.score
            ..label = clip.label),
      );
      return;
    }

    // Commander relays requests between peers that lack a direct P2P link.
    if (_network.isCommander()) {
      final ConnectionWrapper? targetConn =
          _network.safeActiveConnections()[req.targetPlayerId];
      if (targetConn != null && targetConn.isValidGameConnection()) {
        targetConn.sendSingleUpdate(StateUpdate()..deathClipRequest = req);
      }
    }
  }

  void _handleResponse(ConnectionWrapper fromConn, DeathClipResponse resp) {
    final String myId = _network.peer.id ?? '';
    if (resp.requesterId != myId) {
      if (_network.isCommander()) {
        final ConnectionWrapper? requesterConn =
            _network.safeActiveConnections()[resp.requesterId];
        if (requesterConn != null && requesterConn.isValidGameConnection()) {
          requesterConn
              .sendSingleUpdate(StateUpdate()..deathClipResponse = resp);
        }
      }
      return;
    }

    if (_activeTargetId != resp.ownerId || resp.totalSize <= 0) {
      return;
    }

    if (_incomingBuffer == null || _totalSize != resp.totalSize) {
      _totalSize = resp.totalSize;
      _incomingBuffer = Uint8List(_totalSize);
      _receivedBytes = 0;
    }
    if (resp.score > 0) {
      _incomingScore = resp.score;
    }
    if (resp.label.isNotEmpty) {
      _incomingLabel = resp.label;
    }

    if (resp.startByte != _receivedBytes) {
      // Ignore out-of-order/duplicate chunk; retry timer or in-flight request handles it.
      return;
    }

    final int chunkLen = resp.data.length;
    if (_receivedBytes + chunkLen > _totalSize) {
      return;
    }
    _incomingBuffer!.setRange(_receivedBytes, _receivedBytes + chunkLen, resp.data);
    _receivedBytes += chunkLen;
    _retries = 0;
    _retryTimer = CHUNK_RETRY_SECONDS;

    if (_receivedBytes >= _totalSize) {
      final Uint8List completed = _incomingBuffer!;
      final int score = _incomingScore;
      final String label =
          _incomingLabel.isNotEmpty ? _incomingLabel : _activeTitle;
      _remoteCache[resp.ownerId] = _CachedRemoteClip(completed, score, label);
      cancelActiveRequest();
      _recorder.showRemoteReplay(completed, score, label);
      return;
    }

    _recorder.showRemoteLoading(
      _activeTitle,
      _receivedBytes,
      _totalSize,
      onClose: cancelActiveRequest,
    );
    _sendChunkRequest(
      _receivedBytes,
      min(_receivedBytes + CHUNK_SIZE, _totalSize),
    );
  }
}
