library test_peer;

import 'dart:convert';

import 'package:dart2d/net/state_updates.pb.dart';
import 'package:injectable/injectable.dart';

import 'test_connection.dart';
import 'package:dart2d/worlds/worlds.dart';
import 'package:dart2d/net/net.dart';
import 'test_env.dart';
import 'dart:async';
import 'package:dart2d/bindings/annotations.dart';
import 'test_injector.dart';

String serverChannelPeerId = "";
// Existing world peers.
Map<String, TestServerChannel> testPeers = {};

@Injectable(as: ServerChannel)
class TestServerChannel extends ServerChannel {
  late String id;
  List<TestConnection> connections = [];
  bool connectedToServer = false;
  Completer<List<String>> _existingPeers = Completer();
  bool listeningForNewPeers = false;
  final Map<String, PeerGameInfo> peerGameInfoMap = {};
  PeerGameInfo? lastPublishedGameInfo;
  int gameInfoUpdateCount = 0;

  late StreamController<Map<String, String>> _streamController;
  final StreamController<String> _peerAddedController = StreamController();

  TestServerChannel() : this.withExplicitId(serverChannelPeerId);

  TestServerChannel.withExplicitId(this.id) {
    if (testPeers.containsKey(this.id)) {
      throw "TestPeer $this.id already exists!";
    }
    if (testPeers.containsKey(id)) {
      throw "A TestPeer with id $id already exists in ${testPeers.keys}";
    }
    testPeers[id] = this;
    _streamController = new StreamController(sync: true);
  }

  sendData(String dst, String type, String payload) {
    if (!connectedToServer) {
      throw "Trying to send data on $id which is not connected";
    }
    TestServerChannel otherChannel = testPeers[dst]!;
    if (!otherChannel.connectedToServer) {
      throw "Trying to send data to $dst which is not connected";
    }
    Map<String, String> data = {
      "src": id,
      "dst": dst,
      "type": type,
      "payload": payload,
    };
    otherChannel._streamController.add(data);
  }

  Future<List<String>> openAndReadExistingPeers() {
    connectedToServer = true;
    return _existingPeers.future;
  }

  Stream<Map<String, String>> dataStream() {
    return _streamController.stream;
  }

  @override
  Stream<String> peerAddedStream() => _peerAddedController.stream;

  @override
  void setListenForNewPeers(bool enabled) {
    listeningForNewPeers = enabled;
  }

  @override
  Map<String, PeerGameInfo> get peerGameInfo => peerGameInfoMap;

  @override
  void updateGameInfo(PeerGameInfo? info) {
    lastPublishedGameInfo = info;
    gameInfoUpdateCount++;
  }

  void simulatePeerAdded(String peerId) {
    if (listeningForNewPeers) {
      _peerAddedController.add(peerId);
    }
  }

  bool isConnected() {
    return connectedToServer;
  }

  void disconnect() {
    this.connectedToServer = false;
  }

  Stream<dynamic> reconnect(String id) {
    assert(this.id == id);
    this.connectedToServer = true;
    return _streamController.stream;
  }

  Future sendOpenMessage([List<String> otherIds = const []]) async {
    Completer<void> done = Completer();
    List<String> ids = [id];
    ids.addAll(otherIds);
    _existingPeers.complete(ids);
    _existingPeers.future.then((_){
      done.complete(null);
    });
    done.future;
  }

  String toString() => "TestServerChannel(${id}) ${connections}";
}
