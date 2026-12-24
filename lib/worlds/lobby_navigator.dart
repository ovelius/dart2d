import 'dart:js_interop';
import 'dart:math';
import 'package:clock/clock.dart';
import 'package:dart2d/net/net.dart';
import 'package:dart2d/util/player_stats_store.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart' show Logger;
import 'package:uuid/uuid.dart';
import 'package:web/web.dart';

import 'world_generator.dart';
import 'world_themes.dart';
import 'package:dart2d/util/util.dart';
import 'package:dart2d/bindings/annotations.dart';
import 'package:dart2d/res/imageindex.dart';
import 'package:dart2d/sprites/sprites.dart';

@Singleton(scope: 'world')
class LobbyNavigator {
  static final Logger _log = Logger('LobbyNavigator');
  static const double MAP_TIE_BREAK_WINDOW_SECONDS = 1.0;
  static const double _TIE_BREAK_IN_FLIGHT_GRACE_SECONDS = 2.5;
  static final double UPDATE_SELECTION_TO_NETWORK_TIME = 0.3;
  static final List<String> PLAYER_SPRITES = [
    "sheep98.png",
    "ele96.png",
    "donkey98.png",
    "goat93.png",
    "cock77.png",
    "lion88.png",
    "dra98.png",
    "turtle96.png",
    "pig98.png",
    "gorilla98.png",
    "wolf98.png",
    "raccoon98.png",
  ];
  static final List<int> PLAYER_SPRITE_SIZES = [
    120,
    120,
    120,
    116,
    100,
    116,
    120,
    120,
    120,
    120,
    120,
    120,
  ];

  static final List<String> AVAILABLE_MAPS =
      WORLD_THEMES.map((t) => t.key).toList();

  /// 4x3 grid positions (col, row) for all 12 world themes:
  ///   [0: Villa ] [1: Spooky ] [2: Volcano] [3: Glacier]
  ///   [4: Candy ] [5: Lunar  ] [6: ToyLand] [7: Jungle ]
  ///   [8: Ocean ] [9: Desert ] [10: Farm  ] [11: City  ]
  static const int _GRID_COLS = 4;
  static const int _GRID_ROWS = 3;
  static const List<Point<int>> _GRID_COORDS = [
    Point(0, 0),
    Point(1, 0),
    Point(2, 0),
    Point(3, 0),
    Point(0, 1),
    Point(1, 1),
    Point(2, 1),
    Point(3, 1),
    Point(0, 2),
    Point(1, 2),
    Point(2, 2),
    Point(3, 2),
  ];

  static int playerSpriteWidth(String name) {
    for (int i = 0; i < PLAYER_SPRITES.length; i++) {
      if (name == PLAYER_SPRITES[i]) {
        return PLAYER_SPRITE_SIZES[i];
      }
    }
    throw "No player sprite named $name";
  }

  late CanvasRenderingContext2D _context;
  late LocalStorage _localStorage;
  late KeyState _keyState;
  late MobileControls _mobileControls;
  late ImageIndex _imageIndex;
  late Network _network;
  late GaReporter _gaReporter;
  late String _botName;
  late final bool _isAutobot;
  late PacketListenerBindings _packetListenerBindings;
  late int _width;
  late int _height;

  int _selectedPlayerSprite = new Random().nextInt(PLAYER_SPRITES.length);
  int _animateX = 0;
  double _frameTime = 0.00;
  double _animTime = 0.0;

  int _selectedMap = new Random().nextInt(WORLD_THEMES.length);
  int get selectedMapIndex => _selectedMap;

  String? _selectedWorldName = null;
  String? get selectedWorldName => _selectedWorldName;

  /// Clears a remotely chosen map when the commander who selected it rejects
  /// us (e.g. `REJECT_FULL`) or drops before we finish joining, so we return
  /// to `WORLD_SELECT` instead of bouncing back into `WORLD_LOADING`.
  void clearRemoteSelectedWorldIfOwnedBy(String ownerId) {
    if (_selectedWorldName != null &&
        _selectedWorldOwnerId == ownerId &&
        ownerId != _network.peer.getId()) {
      _selectedWorldName = null;
      _selectedWorldOwnerId = null;
    }
  }

  String? _selectedWorldOwnerId = null;
  bool _selectedLocally = false;
  DateTime? _localSelectionWallTime = null;
  double _localSelectionTickSeconds = 0.0;
  DateTime? _remoteSelectionWallTime = null;
  double _remoteSelectionTickSeconds = 0.0;
  void Function(String winnerId, String winnerMapName)?
      _onRollbackMapSelection = null;

  String? _customMessage = null;

  double _nextSendToNetwork = 0.0;
  bool clearBackground = true;
  double _fadeInProgress = 0.0;
  bool _lastFrameWasPlayerSelect = false;
  bool _hasRenderedOnce = false;

  List<Rectangle<double>>? _mapTileRects = null;
  List<Rectangle<double>>? _playerCardRects = null;
  Rectangle<double>? _confirmButtonRect = null;
  Rectangle<double>? _createNewGameButtonRect = null;
  Rectangle<double>? _activeGamesButtonRect = null;
  Rectangle<double>? _backButtonRect = null;
  List<Rectangle<double>>? _activeGameCardRects = null;
  List<String> _activeGameCommanderIds = <String>[];
  bool _forceCreateNewGame = false;
  bool _browsingActiveGames = false;
  bool _pushedWorldSelectHistory = false;
  bool get forceCreateNewGame => _forceCreateNewGame;
  bool get browsingActiveGames => _browsingActiveGames;

  /// True while [Loader] is still probing signaling/peers for an active match
  /// after images finish loading, hiding the "CREATE NEW GAME" button until
  /// we know whether a joinable game exists.
  bool stillFindingGame = false;
  HTMLDivElement? _nameOverlay = null;
  HTMLInputElement? _nameInput = null;
  HTMLButtonElement? _randomNameButton = null;
  HTMLButtonElement? _statsChip = null;
  late final PlayerStatsStore _playerStatsStore =
      PlayerStatsStore(_localStorage);
  bool _statsRemoteRequested = false;
  final Map<
      String,
      ({String name, int worldIndex, int spriteIndex, DateTime lastSeen})>
      _otherLobbySelections = <String,
          ({String name, int worldIndex, int spriteIndex, DateTime lastSeen})>{};
  final Map<
      String,
      ({
        String commanderId,
        String lobbyUuid,
        List<String> memberIds,
        DateTime lastSeen,
      })> _otherLobbyMeta = <String,
      ({
        String commanderId,
        String lobbyUuid,
        List<String> memberIds,
        DateTime lastSeen,
      })>{};
  String _lobbyUuid = "";
  String _lobbyCommanderId = "";
  final Set<String> _lobbyMemberIds = <String>{};
  final Set<String> _departedLobbyCommanders = <String>{};
  Set<String> _lastBroadcastConnIds = <String>{};

  String get lobbyCommanderId => _lobbyCommanderId;
  String get lobbyUuid => _lobbyUuid;
  Set<String> get lobbyMemberIds => Set<String>.unmodifiable(_lobbyMemberIds);
  bool get isLobbyCommander {
    final String? selfId = _network.peer.getId();
    return playerSelected() &&
        !_browsingActiveGames &&
        _selectedWorldName == null &&
        selfId != null &&
        selfId.isNotEmpty &&
        _lobbyCommanderId == selfId;
  }

  int get lobbyPlayerCount =>
      _lobbyMemberIds.isNotEmpty ? _lobbyMemberIds.length : 1;

  bool isLobbyRelayAvailable(String commanderConnectionId, String targetPeerId) {
    return playerSelected() &&
        !_browsingActiveGames &&
        _selectedWorldName == null &&
        _lobbyCommanderId.isNotEmpty &&
        _lobbyCommanderId == commanderConnectionId &&
        _lobbyMemberIds.contains(targetPeerId);
  }

  LobbyNavigator(
      this._packetListenerBindings,
      this._network,
      this._mobileControls,
      this._imageIndex,
      this._gaReporter,
      ConfigParams _configParams,
      LocalStorage storage,
      KeyState localKeyState,
      WorldCanvas canvasElement) {
    _context = canvasElement.context2D;
    _width = canvasElement.width;
    _height = canvasElement.height;
    _localStorage = storage;
    _keyState = localKeyState;
    _keyState.registerListener(KeyCodeDart.LEFT, () {
      _animateX = 0;
      if (!playerSelected()) {
        _selectedPlayerSprite =
            (_selectedPlayerSprite - 1 + PLAYER_SPRITES.length) %
                PLAYER_SPRITES.length;
      } else {
        _moveGridSelection(-1, 0);
      }
    });
    _keyState.registerListener(KeyCodeDart.RIGHT, () {
      _animateX = 0;
      if (!playerSelected()) {
        _selectedPlayerSprite =
            (_selectedPlayerSprite + 1) % PLAYER_SPRITES.length;
      } else {
        _moveGridSelection(1, 0);
      }
    });
    _keyState.registerListener(KeyCodeDart.UP, () {
      _animateX = 0;
      if (!playerSelected()) {
        _selectedPlayerSprite =
            (_selectedPlayerSprite - 4 + PLAYER_SPRITES.length) %
                PLAYER_SPRITES.length;
      } else {
        _moveGridSelection(0, -1);
      }
    });
    _keyState.registerListener(KeyCodeDart.DOWN, () {
      _animateX = 0;
      if (!playerSelected()) {
        _selectedPlayerSprite =
            (_selectedPlayerSprite + 4) % PLAYER_SPRITES.length;
      } else {
        _moveGridSelection(0, 1);
      }
    });
    _keyState.registerListener(KeyCodeDart.SPACE, maybeSelectPlayerOrMap);
    _keyState.registerListener(KeyCodeDart.ENTER, maybeSelectPlayerOrMap);
    _keyState.registerListener(KeyCodeDart.CTRL, maybeSelectPlayerOrMap);
    window.addEventListener(
        'popstate', ((Event _) => _handleBrowserPopState()).toJS);
    _mobileControls.listenForTouch((int x, int y) {
      // Ignore lobby selector touches once loading has completed or we are in-game!
      if (_network.safeLoaderCompleted()) {
        return;
      }
      final String? selfId = _network.getPeer().getId();
      if (selfId != null && _network.gameState.isInGame(selfId)) {
        return;
      }

      if (!playerSelected()) {
        // Ensure card layout exists even if a touch arrives on the very first frame.
        if (_playerCardRects == null) {
          _partitionSprites();
        }
        if (_confirmButtonRect != null &&
            _rectContains(_confirmButtonRect!, x, y)) {
          maybeSelectPlayerOrMap();
          return;
        }
        if (_createNewGameButtonRect != null &&
            _rectContains(_createNewGameButtonRect!, x, y)) {
          createNewGameFromPlayerSelect();
          return;
        }
        if (_activeGamesButtonRect != null &&
            _rectContains(_activeGamesButtonRect!, x, y)) {
          openActiveGamesFromPlayerSelect();
          return;
        }
        if (_playerCardRects != null) {
          for (int i = 0; i < _playerCardRects!.length; i++) {
            if (_rectContains(_playerCardRects![i], x, y)) {
              if (_selectedPlayerSprite == i) {
                maybeSelectPlayerOrMap();
              } else {
                _selectedPlayerSprite = i;
                _animateX = 0;
                _customMessage = _canJoinGameFromPlayerSelect()
                    ? "Tap again or press PLAY!"
                    : "Tap CREATE NEW GAME or wait for a game!";
              }
              return;
            }
          }
        }
      } else if (_selectedWorldName == null) {
        if (_backButtonRect != null &&
            _rectContains(_backButtonRect!, x, y)) {
          goBackToPlayerSelect();
          return;
        }
        if (_browsingActiveGames) {
          if (_activeGameCardRects != null) {
            for (int i = 0; i < _activeGameCardRects!.length; i++) {
              if (_rectContains(_activeGameCardRects![i], x, y)) {
                selectActiveGameByIndex(i);
                return;
              }
            }
          }
          return;
        }
        if (_forceCreateNewGame ||
            (_network.getServerConnection() == null &&
                !_network.gameState.hasCommander())) {
          if (_confirmButtonRect != null &&
              _rectContains(_confirmButtonRect!, x, y)) {
            maybeSelectPlayerOrMap();
            return;
          }
          if (_mapTileRects != null) {
            for (int i = 0; i < _mapTileRects!.length; i++) {
              if (_rectContains(_mapTileRects![i], x, y)) {
                if (_selectedMap == i) {
                  maybeSelectPlayerOrMap();
                } else {
                  _selectedMap = i;
                  _customMessage = "Tap again or press DROP IN!";
                }
                return;
              }
            }
          }
        }
      }
    });
    _packetListenerBindings.bindHandler(StateUpdate_Update.playerUiAction,
        (ConnectionWrapper connection, StateUpdate update) {
      if (update.playerUiAction.action !=
          PlayerUiAction_UiAction.WORLD_SELECT) {
        return;
      }
      final String peerId = update.playerUiAction.connectionId.isNotEmpty
          ? update.playerUiAction.connectionId
          : connection.id;
      final String playerName = update.playerUiAction.name;
      final int selectedIndex = update.playerUiAction.worldSelectedIndex;
      final int spriteIndex = update.playerUiAction.hasPlayerSpriteIndex() &&
              update.playerUiAction.playerSpriteIndex >= 0 &&
              update.playerUiAction.playerSpriteIndex < PLAYER_SPRITES.length
          ? update.playerUiAction.playerSpriteIndex
          : -1;
      if (selectedIndex >= 0 && selectedIndex < WORLD_THEMES.length) {
        _departedLobbyCommanders.remove(peerId);
        _otherLobbySelections[peerId] = (
          name: playerName,
          worldIndex: selectedIndex,
          spriteIndex: spriteIndex,
          lastSeen: clock.now(),
        );
        _otherLobbyMeta[peerId] = (
          commanderId: update.playerUiAction.lobbyCommanderId,
          lobbyUuid: update.playerUiAction.lobbyUuid,
          memberIds: List<String>.from(update.playerUiAction.lobbyMemberIds),
          lastSeen: clock.now(),
        );
        _reconcileLobbyState();
      } else {
        _otherLobbySelections.remove(peerId);
        _otherLobbyMeta.remove(peerId);
        _lobbyMemberIds.remove(peerId);
        if (_lobbyCommanderId == peerId) {
          _departedLobbyCommanders.add(peerId);
          _lobbyCommanderId = "";
        }
        _reconcileLobbyState();
      }
    });
    _packetListenerBindings.bindHandler(StateUpdate_Update.commanderMapSelected,
        (ConnectionWrapper connection, StateUpdate update) {
      _handleRemoteCommanderMapSelected(connection, update.commanderMapSelected);
    });
    // Always allow to reselect the player image again.
    _localStorage.remove('playerSprite');

    // Bot enabled, let's set things up right away.
    _botName = _configParams.getString(ConfigParam.BOT_ENABLED);
    _isAutobot = _botName.isNotEmpty && _configParams.getBool(ConfigParam.AUTOBOT);
    if (_botName.isNotEmpty) {
      _localStorage['playerName'] = _botName;
      _localStorage['playerSprite'] = PLAYER_SPRITES[_selectedPlayerSprite];
    } else if (!_localStorage.containsKey('playerName') ||
        (_localStorage['playerName'] ?? '').trim().isEmpty) {
      _localStorage['playerName'] = generateRandomPlayerName();
    }
    _initNameBoxOverlay();
  }

  void _initNameBoxOverlay() {
    try {
      final Element? overlay = document.querySelector('#player-name-overlay');
      final Element? input = document.querySelector('#player-name-input');
      final Element? randomBtn = document.querySelector('#player-name-random');
      if (overlay is! HTMLDivElement || input is! HTMLInputElement) {
        return;
      }
      _nameOverlay = overlay;
      _nameInput = input;
      if (randomBtn is HTMLButtonElement) {
        _randomNameButton = randomBtn;
      }
      _nameInput!.value = _localStorage['playerName'] ?? '';
      _nameInput!.onInput.listen((Event _) {
        final String trimmed = _nameInput!.value.trim();
        if (trimmed.isNotEmpty) {
          _localStorage['playerName'] = trimmed;
        }
      });
      _nameInput!.onBlur.listen((Event _) {
        if (_nameInput!.value.trim().isEmpty) {
          final String fallback = generateRandomPlayerName();
          _nameInput!.value = fallback;
          _localStorage['playerName'] = fallback;
        }
      });
      _nameInput!.onKeyDown.listen((KeyboardEvent e) {
        if (e.key == 'Enter') {
          _nameInput!.blur();
        }
      });
      _randomNameButton?.onClick.listen((MouseEvent _) {
        final String randomName = generateRandomPlayerName();
        _nameInput!.value = randomName;
        _localStorage['playerName'] = randomName;
      });
      final Element? statsChip = document.querySelector('#player-stats-chip');
      if (statsChip is HTMLButtonElement) {
        _statsChip = statsChip;
        statsChip.onClick.listen((MouseEvent _) {
          _playerStatsStore.showModal();
        });
      }
    } catch (_) {
      // Headless / test environments may not define the HTML overlay elements.
    }
  }

  void _syncNameBoxOverlay(bool visible) {
    if (_nameOverlay == null) {
      return;
    }
    if (!visible) {
      _nameOverlay!.style.display = 'none';
      _statsChip?.style.display = 'none';
      _nameInput?.blur();
      return;
    }
    try {
      final DOMRect rect = _context.canvas.getBoundingClientRect();
      if (rect.width > 0 && rect.height > 0) {
        final double centerX = rect.left + rect.width * 0.5;
        final double topY = rect.top + max(50.0, rect.height * 0.135);
        _nameOverlay!.style.left = '${centerX.toStringAsFixed(1)}px';
        _nameOverlay!.style.top = '${topY.toStringAsFixed(1)}px';
        final HTMLButtonElement? chip = _statsChip;
        if (chip != null) {
          chip.style.left = '${centerX.toStringAsFixed(1)}px';
          chip.style.top = '${(topY + 42.0).toStringAsFixed(1)}px';
        }
      }
    } catch (_) {
      // FakeCanvas in unit tests does not implement DOMRect positioning.
    }
    _nameOverlay!.style.display = 'flex';
    final HTMLButtonElement? chip = _statsChip;
    if (chip != null) {
      chip.textContent = _playerStatsStore.stats.summaryBadgeText;
      chip.style.display = 'flex';
      if (!_statsRemoteRequested) {
        _statsRemoteRequested = true;
        _playerStatsStore.refreshFromRemote(onUpdated: (LifetimePlayerStats s) {
          _statsChip?.textContent = s.summaryBadgeText;
        });
      }
    }
    if (_nameInput != null && document.activeElement != _nameInput) {
      final String stored = _localStorage['playerName'] ?? '';
      if (_nameInput!.value != stored) {
        _nameInput!.value = stored;
      }
    }
  }

  /// Moves the 4x3 world selection cursor by (dx, dy), wrapping cleanly.
  void _moveGridSelection(int dx, int dy) {
    final Point<int> cur = _GRID_COORDS[_selectedMap % _GRID_COORDS.length];
    final int col = (cur.x + dx + _GRID_COLS) % _GRID_COLS;
    final int row = (cur.y + dy + _GRID_ROWS) % _GRID_ROWS;
    for (int i = 0; i < _GRID_COORDS.length; i++) {
      if (_GRID_COORDS[i].x == col && _GRID_COORDS[i].y == row) {
        _selectedMap = i;
        return;
      }
    }
  }

  bool _rectContains(Rectangle<double> r, int x, int y) {
    return x >= r.left && x <= r.right && y >= r.top && y <= r.bottom;
  }

  double _effectiveLocalSelectionElapsedSeconds() {
    if (_localSelectionWallTime == null) {
      return double.infinity;
    }
    final double wallSeconds =
        clock.now().difference(_localSelectionWallTime!).inMicroseconds / 1e6;
    return max(_localSelectionTickSeconds, wallSeconds);
  }

  double _effectiveRemoteSelectionElapsedSeconds() {
    if (_remoteSelectionWallTime == null) {
      return double.infinity;
    }
    final double wallSeconds =
        clock.now().difference(_remoteSelectionWallTime!).inMicroseconds / 1e6;
    return max(_remoteSelectionTickSeconds, wallSeconds);
  }

  bool _isWithinLocalTieBreakWindow() =>
      _selectedLocally &&
      _effectiveLocalSelectionElapsedSeconds() <= MAP_TIE_BREAK_WINDOW_SECONDS;

  bool _isWithinLocalInFlightGrace() =>
      _selectedLocally &&
      _effectiveLocalSelectionElapsedSeconds() <=
          _TIE_BREAK_IN_FLIGHT_GRACE_SECONDS;

  bool _isWithinRemoteTieBreakWindow() =>
      !_selectedLocally &&
      _selectedWorldOwnerId != null &&
      _effectiveRemoteSelectionElapsedSeconds() <= MAP_TIE_BREAK_WINDOW_SECONDS;

  bool _isWithinRemoteInFlightGrace() =>
      !_selectedLocally &&
      _selectedWorldOwnerId != null &&
      _effectiveRemoteSelectionElapsedSeconds() <=
          _TIE_BREAK_IN_FLIGHT_GRACE_SECONDS;

  void _resendLocalWinningMapTo(ConnectionWrapper connection) {
    final String? mapName = _selectedWorldName;
    if (mapName == null || mapName.isEmpty) {
      return;
    }
    _network.gameState.gameStateProto.mapName = mapName;
    connection.sendSingleUpdate(StateUpdate()
      ..attachSingleTonUniqueDataReceipt()
      ..commanderMapSelected = mapName);
    connection.sendSingleUpdate(StateUpdate()
      ..gameState = _network.gameState.gameStateProto);
  }

  void _applyRemoteWinningSelection(String winnerId, String winnerMapName) {
    _selectedLocally = false;
    _selectedWorldOwnerId = winnerId;
    _localSelectionWallTime = null;
    _localSelectionTickSeconds = 0.0;
    _remoteSelectionWallTime = clock.now();
    _remoteSelectionTickSeconds = 0.0;
    _onRollbackMapSelection?.call(winnerId, winnerMapName);
    if (winnerMapName.isNotEmpty) {
      _loadSelectedWorldMap(winnerMapName);
    }
  }

  void _handleRemoteCommanderMapSelected(
      ConnectionWrapper connection, String remoteMap) {
    if (remoteMap.isEmpty) {
      return;
    }
    final String remoteId = connection.id;
    final String localId = _network.getPeer().getId() ?? '';

    if (_selectedWorldName == null) {
      _selectedLocally = false;
      _selectedWorldOwnerId = remoteId;
      _remoteSelectionWallTime = clock.now();
      _remoteSelectionTickSeconds = 0.0;
      if (_network.gameState.gameStateProto.actingCommanderId.isEmpty) {
        _network.gameState.gameStateProto.actingCommanderId = remoteId;
      }
      _loadSelectedWorldMap(remoteMap);
      return;
    }

    if (_selectedWorldName == remoteMap && _selectedWorldOwnerId == remoteId) {
      return;
    }

    if (_selectedLocally) {
      if (!_isWithinLocalTieBreakWindow()) {
        _log.info(
            "Ignoring remote map '$remoteMap' from '$remoteId' (> ${MAP_TIE_BREAK_WINDOW_SECONDS}s after local map selection '$_selectedWorldName').");
        return;
      }
      if (commanderIdOutranks(remoteId, localId)) {
        _log.info(
            "Map tie-break won by lower natural ID '$remoteId' over '$localId'; rolling back '$_selectedWorldName' -> '$remoteMap'.");
        _applyRemoteWinningSelection(remoteId, remoteMap);
      } else {
        _log.info(
            "Map tie-break won by local higher natural ID '$localId' over '$remoteId'; keeping '$_selectedWorldName'.");
        _resendLocalWinningMapTo(connection);
      }
      return;
    }

    // Bystander peer: if two other peers selected maps within 1s, converge on
    // the higher natural ID peer's map.
    final String? currentOwner = _selectedWorldOwnerId;
    if (_isWithinRemoteTieBreakWindow() &&
        currentOwner != null &&
        commanderIdOutranks(remoteId, currentOwner)) {
      _log.info(
          "Bystander switching simultaneous map selection from '$currentOwner' to lower ID '$remoteId' ('$remoteMap').");
      _applyRemoteWinningSelection(remoteId, remoteMap);
    } else if (_selectedWorldName != remoteMap && currentOwner == remoteId) {
      _loadSelectedWorldMap(remoteMap);
    }
  }

  void _loadSelectedWorldMap(String mapName) {
    _selectedWorldName = mapName;
    if (mapName.isNotEmpty) {
      _network.gameState.gameStateProto.mapName = mapName;
    }
    final GeneratedWorldResult? generated =
        WorldGenerator.generateFromMapKey(mapName);
    if (generated != null) {
      _imageIndex.addGeneratedImage(mapName, generated.toDataUrl());
    } else {
      _imageIndex.addSingleImage(mapName);
    }
  }

  bool _canJoinGameFromPlayerSelect() {
    if (!_imageIndex.finishedLoadingImages()) {
      return false;
    }
    return _network.hasJoinableGame();
  }

  String _playWithPlayersLabel() {
    return "PLAY NOW!";
  }

  String? _playWithPlayersSubtitle() {
    if (!_network.hasJoinableGame()) {
      return null;
    }
    final GameState gs = _network.getGameState();
    final List<String> names = gs
        .playerInfoList()
        .map((PlayerInfoProto p) => p.name.trim())
        .where((String n) => n.isNotEmpty)
        .toList();
    if (names.isEmpty) {
      return null;
    }
    final String commanderId = gs.gameStateProto.actingCommanderId;
    final String? commanderName = commanderId.isNotEmpty
        ? gs.playerInfoByConnectionId(commanderId)?.name.trim()
        : null;
    final String hostName =
        (commanderName != null && commanderName.isNotEmpty)
            ? commanderName
            : names.first;
    final int othersCount = names.length - 1;
    if (othersCount > 0) {
      return "with $hostName + $othersCount";
    }
    return "with $hostName";
  }

  String get playerConfirmLabelForTest => _playWithPlayersLabel();
  String? get playerConfirmSubtitleForTest => _playWithPlayersSubtitle();
  String? get createNewGameSubtitleForTest =>
      _canJoinGameFromPlayerSelect() ? "Coward!" : null;

  bool get isPlayerConfirmEnabledForTest => _canJoinGameFromPlayerSelect();

  Rectangle<double>? get playButtonRectForTest => _confirmButtonRect;
  Rectangle<double>? get createNewGameButtonRectForTest =>
      _createNewGameButtonRect;
  Rectangle<double>? get activeGamesButtonRectForTest => _activeGamesButtonRect;
  List<Rectangle<double>>? get activeGameCardRectsForTest =>
      _activeGameCardRects;
  Rectangle<double>? get backButtonRectForTest => _backButtonRect;

  void _handleBrowserPopState() {
    _pushedWorldSelectHistory = false;
    if (playerSelected() &&
        _selectedWorldName == null &&
        !_network.safeLoaderCompleted() &&
        _botName.isEmpty) {
      goBackToPlayerSelect(fromPopState: true);
    }
  }

  void handleBrowserBackForTest() => _handleBrowserPopState();

  void goBackToPlayerSelect({bool fromPopState = false}) {
    if (!playerSelected() || _selectedWorldName != null) {
      return;
    }
    _sendWorldSelectUiAction(-1);
    final bool hadHistoryEntry = _pushedWorldSelectHistory;
    _pushedWorldSelectHistory = false;
    reset();
    _network.syncLobbyCommanderMetadata();
    if (!fromPopState && hadHistoryEntry) {
      window.history.back();
    }
  }

  void _commitPlayerSelection() {
    final String typedName = _nameInput?.value.trim() ?? '';
    if (typedName.isNotEmpty) {
      _localStorage['playerName'] = typedName;
    } else if (!_localStorage.containsKey('playerName') ||
        (_localStorage['playerName'] ?? '').trim().isEmpty) {
      _localStorage['playerName'] = generateRandomPlayerName();
    }
    _syncNameBoxOverlay(false);
    String spriteName = PLAYER_SPRITES[_selectedPlayerSprite];
    _localStorage['playerSprite'] = spriteName;
    _gaReporter.reportEvent("player_select", "Lobby", 1, spriteName);
    if (!_pushedWorldSelectHistory && _botName.isEmpty) {
      window.history.pushState({'view': 'world_select'}.jsify(), '');
      _pushedWorldSelectHistory = true;
    }
  }

  void createNewGameFromPlayerSelect() {
    if (playerSelected()) {
      return;
    }
    _network.clearTargetGameFilter();
    final bool bypassingExistingGame = _network.hasJoinableGame();
    _commitPlayerSelection();
    _browsingActiveGames = false;
    _forceCreateNewGame = bypassingExistingGame;
  }

  void openActiveGamesFromPlayerSelect() {
    if (playerSelected()) {
      return;
    }
    _commitPlayerSelection();
    _forceCreateNewGame = false;
    _browsingActiveGames = true;
    startFadeIn();
  }

  void selectActiveGameByIndex(int index) {
    if (index < 0 || index >= _activeGameCommanderIds.length) {
      return;
    }
    final String commanderId = _activeGameCommanderIds[index];
    if (_network.selectJoinableGame(commanderId)) {
      _browsingActiveGames = false;
      _forceCreateNewGame = false;
    }
  }

  void _pruneLobbySelections() {
    final Set<String> activeConnIds =
        _network.safeActiveConnections().keys.toSet();
    final DateTime now = clock.now();
    _otherLobbySelections.removeWhere((id, entry) =>
        !activeConnIds.contains(id) ||
        now.difference(entry.lastSeen).inMilliseconds > 1500);
    _otherLobbyMeta.removeWhere((id, entry) =>
        !activeConnIds.contains(id) ||
        now.difference(entry.lastSeen).inMilliseconds > 1500);
  }

  void _ensureLobbyInitialized() {
    final String? selfId = _network.peer.getId();
    if (selfId == null ||
        selfId.isEmpty ||
        !playerSelected() ||
        _browsingActiveGames ||
        _selectedWorldName != null) {
      return;
    }
    if (_lobbyCommanderId.isEmpty) {
      if (!_forceCreateNewGame) {
        final String targetUuid = _network.targetGameUuid;
        for (final entry in _otherLobbyMeta.entries) {
          final meta = entry.value;
          if (meta.commanderId.isEmpty ||
              meta.lobbyUuid.isEmpty ||
              _departedLobbyCommanders.contains(meta.commanderId)) {
            continue;
          }
          if (targetUuid.isNotEmpty && meta.lobbyUuid != targetUuid) {
            continue;
          }
          if (meta.memberIds.length < GameState.maxPlayers ||
              meta.memberIds.contains(selfId)) {
            _lobbyCommanderId = meta.commanderId;
            _lobbyUuid = meta.lobbyUuid;
            _lobbyMemberIds
              ..clear()
              ..addAll(meta.memberIds)
              ..add(selfId);
            break;
          }
        }
      }
      if (_lobbyCommanderId.isEmpty) {
        _lobbyCommanderId = selfId;
        if (_lobbyUuid.isEmpty) {
          _lobbyUuid = !_forceCreateNewGame &&
                  _network.targetGameUuid.isNotEmpty
              ? _network.targetGameUuid
              : Uuid().v4();
        }
      }
    }
    _lobbyMemberIds.add(selfId);
  }

  void _reconcileLobbyState() {
    if (!playerSelected() || _browsingActiveGames || _selectedWorldName != null) {
      return;
    }
    final String? selfId = _network.peer.getId();
    if (selfId == null || selfId.isEmpty) {
      return;
    }
    _pruneLobbySelections();
    _ensureLobbyInitialized();

    final Set<String> activeConnIds =
        _network.safeActiveConnections().keys.toSet();

    // Failover if the current Lobby Commander left or disconnected.
    if (_lobbyCommanderId.isNotEmpty &&
        _lobbyCommanderId != selfId &&
        !activeConnIds.contains(_lobbyCommanderId) &&
        !_otherLobbySelections.containsKey(_lobbyCommanderId) &&
        (_network.peer.hasHadConnectionTo(_lobbyCommanderId) ||
            _lobbyMemberIds.contains(_lobbyCommanderId))) {
      final String dropped = _lobbyCommanderId;
      _departedLobbyCommanders.add(dropped);
      _lobbyMemberIds.remove(dropped);
      String nextCommander = selfId;
      for (final String candidate in _lobbyMemberIds) {
        if (commanderIdOutranks(candidate, nextCommander)) {
          nextCommander = candidate;
        }
      }
      _lobbyCommanderId = nextCommander;
    }

    // Resolve simultaneous Lobby Commanders unless user explicitly isolated via CREATE GAME.
    if (!_forceCreateNewGame) {
      final String targetUuid = _network.targetGameUuid;
      for (final entry in _otherLobbyMeta.entries) {
        final String peerId = entry.key;
        final meta = entry.value;
        if (meta.commanderId.isEmpty ||
            meta.commanderId == _lobbyCommanderId ||
            _departedLobbyCommanders.contains(meta.commanderId)) {
          continue;
        }
        if (targetUuid.isNotEmpty &&
            meta.lobbyUuid.isNotEmpty &&
            meta.lobbyUuid != targetUuid) {
          continue;
        }
        final Set<String> combined = <String>{
          ..._lobbyMemberIds,
          ...meta.memberIds,
          peerId,
          meta.commanderId,
        };
        if (combined.length > GameState.maxPlayers) {
          continue;
        }
        if (commanderIdOutranks(meta.commanderId, _lobbyCommanderId)) {
          _lobbyCommanderId = meta.commanderId;
          if (meta.lobbyUuid.isNotEmpty) {
            _lobbyUuid = meta.lobbyUuid;
          }
        }
      }
    }

    if (_lobbyCommanderId == selfId) {
      _lobbyMemberIds.removeWhere((String id) =>
          id != selfId && !_otherLobbySelections.containsKey(id));
      _lobbyMemberIds.add(selfId);
      for (final String peerId in _otherLobbySelections.keys) {
        if (_lobbyMemberIds.length >= GameState.maxPlayers) {
          break;
        }
        final meta = _otherLobbyMeta[peerId];
        if (_forceCreateNewGame &&
            meta != null &&
            meta.lobbyUuid.isNotEmpty &&
            meta.lobbyUuid != _lobbyUuid) {
          continue;
        }
        if (meta == null ||
            meta.commanderId.isEmpty ||
            meta.commanderId == selfId ||
            commanderIdOutranks(selfId, meta.commanderId)) {
          _lobbyMemberIds.add(peerId);
        }
      }
    } else {
      final commanderMeta = _otherLobbyMeta[_lobbyCommanderId];
      if (commanderMeta != null) {
        _lobbyMemberIds
          ..clear()
          ..addAll(commanderMeta.memberIds.take(GameState.maxPlayers))
          ..add(selfId)
          ..add(_lobbyCommanderId);
        if (commanderMeta.lobbyUuid.isNotEmpty) {
          _lobbyUuid = commanderMeta.lobbyUuid;
        }
      } else {
        _lobbyMemberIds
          ..removeWhere((String id) =>
              id != selfId &&
              id != _lobbyCommanderId &&
              !_otherLobbySelections.containsKey(id))
          ..add(selfId);
      }
    }

    _completeLobbyMesh(selfId);
    _network.syncLobbyCommanderMetadata();
  }

  void _completeLobbyMesh(String selfId) {
    if (_lobbyMemberIds.length <= 1) {
      return;
    }
    for (final String memberId in _lobbyMemberIds) {
      if (memberId == selfId || memberId.isEmpty) {
        continue;
      }
      if (_network.peer.hasConnectionTo(memberId) ||
          _network.peer.hasHadConnectionTo(memberId)) {
        continue;
      }
      if (selfId.compareTo(memberId) < 0) {
        _network.peer.connectTo(memberId);
      }
    }
  }

  /// True when [peerId] has an active (non-stale) WORLD_SELECT vote.
  bool hasActiveWorldSelectPeer(String peerId) {
    _pruneLobbySelections();
    return _otherLobbySelections.containsKey(peerId);
  }

  /// Computes current lobby vote counts and strict majority status for [_selectedMap].
  ({int votes, int needed, int total, bool hasMajority})
      selectedWorldVoteStatus() {
    _pruneLobbySelections();
    final int total = 1 + _otherLobbySelections.length;
    final int votes = 1 +
        _otherLobbySelections.values
            .where((p) => p.worldIndex == _selectedMap)
            .length;
    final int needed = (total ~/ 2) + 1;
    return (
      votes: votes,
      needed: needed,
      total: total,
      hasMajority: votes >= needed,
    );
  }

  void maybeSelectPlayerOrMap() {
    if (!playerSelected()) {
      if (_canJoinGameFromPlayerSelect()) {
        _commitPlayerSelection();
        _forceCreateNewGame = false;
        _network.world.connectToAllPeersInGameState();
      } else if (_imageIndex.finishedLoadingImages() && !stillFindingGame) {
        createNewGameFromPlayerSelect();
      }
    } else if (_selectedWorldName == null) {
      if (!_isAutobot &&
          _botName.isEmpty &&
          !selectedWorldVoteStatus().hasMajority) {
        return;
      }
      if (_forceCreateNewGame) {
        final ConnectionWrapper? existingServer = _network.getServerConnection();
        if (existingServer != null) {
          existingServer.close("Creating new game");
        }
        _network.gameState.reset();
        _network.targetGameUuid = "";
        _forceCreateNewGame = false;
      }
      final WorldThemeSpec theme =
          WORLD_THEMES[_selectedMap % WORLD_THEMES.length];
      final int seed = Random().nextInt(0x7FFFFFFF);
      final String mapFullName = encodeGeneratedMapName(theme.id, seed);
      _selectedLocally = true;
      _selectedWorldOwnerId = _network.getPeer().getId();
      _localSelectionWallTime = clock.now();
      _localSelectionTickSeconds = 0.0;
      _remoteSelectionWallTime = null;
      _remoteSelectionTickSeconds = 0.0;
      _loadSelectedWorldMap(mapFullName);
      _gaReporter.reportEvent("world_select", "Lobby", 1, theme.key);
      _mapTileRects = null;

      StateUpdate mapSelected = StateUpdate()
        ..attachSingleTonUniqueDataReceipt()
        ..commanderMapSelected = mapFullName;

      _network.setAsActingCommander();
      // Preserve the compact one-time vector skybox/map descriptor (`gen:<theme>:<seed>`)
      // inside GameStateProto so all lobby peers and late-joining clients render the
      // exact same deterministic skybox and physics without transferring skybox pixels.
      _network.gameState.gameStateProto.mapName = mapFullName;

      _network.getPeer().sendSingleStateUpdate(mapSelected);
      _network.getPeer().sendSingleStateUpdate(StateUpdate()
        ..gameState = _network.gameState.gameStateProto);
    }
  }

  bool worldSelectedAndLoaded() {
    return _selectedWorldName != null &&
        _imageIndex.imageNameIsLoaded(_selectedWorldName!);
  }

  void clearSelectedWorldForRejection() {
    _selectedWorldName = null;
    _selectedWorldOwnerId = null;
    _selectedLocally = false;
    _localSelectionWallTime = null;
    _localSelectionTickSeconds = 0.0;
    _remoteSelectionWallTime = null;
    _remoteSelectionTickSeconds = 0.0;
    _mapTileRects = null;
    startFadeIn();
  }

  void reset() {
    if (_botName.isEmpty) {
      _localStorage.remove("playerSprite");
    }
    _selectedWorldName = null;
    _mapTileRects = null;
    _playerCardRects = null;
    _confirmButtonRect = null;
    _createNewGameButtonRect = null;
    _activeGamesButtonRect = null;
    _activeGameCardRects = null;
    _activeGameCommanderIds = <String>[];
    _backButtonRect = null;
    _forceCreateNewGame = false;
    _browsingActiveGames = false;
    _selectedWorldOwnerId = null;
    _selectedLocally = false;
    _localSelectionWallTime = null;
    _localSelectionTickSeconds = 0.0;
    _remoteSelectionWallTime = null;
    _remoteSelectionTickSeconds = 0.0;
    _otherLobbySelections.clear();
    _otherLobbyMeta.clear();
    _lobbyMemberIds.clear();
    _departedLobbyCommanders.clear();
    _lastBroadcastConnIds.clear();
    _lobbyCommanderId = "";
    _lobbyUuid = "";
    startFadeIn();
  }

  void startFadeIn() {
    _fadeInProgress = 0.0;
    _hasRenderedOnce = false;
  }

  bool playerSelected() {
    if (_botName.isNotEmpty) {
      return true;
    }
    return _localStorage.containsKey('playerSprite');
  }

  void frame(double duration) {
    final HTMLCanvasElement c = _context.canvas;
    if (c.width > 0 &&
        c.height > 0 &&
        (c.width != _width || c.height != _height)) {
      _width = c.width;
      _height = c.height;
      _spritePositions = null;
      _playerCardRects = null;
    }
    _animTime += duration.clamp(0.0, 0.1);
    final bool isPlayerSelect = !playerSelected();
    _syncNameBoxOverlay(
        isPlayerSelect && _botName.isEmpty && !_network.safeLoaderCompleted());
    if (!_hasRenderedOnce || _lastFrameWasPlayerSelect != isPlayerSelect) {
      _fadeInProgress = 0.0;
      _hasRenderedOnce = true;
      _lastFrameWasPlayerSelect = isPlayerSelect;
    }
    _fadeInProgress =
        min(1.0, _fadeInProgress + duration.clamp(0.0, 0.1) * 1.65);

    if (isPlayerSelect) {
      _drawPlayerSprites(duration);
    } else if (_browsingActiveGames) {
      _drawActiveGamesBrowser(duration);
    } else {
      _syncBotVoteToMajorityWorld();
      _drawMegaManWorldSelector(duration);
      if (_isAutobot &&
          _selectedWorldName == null &&
          _imageIndex.finishedLoadingImages() &&
          !_network.hasJoinableGame()) {
        if (_otherLobbySelections.isEmpty) {
          _selectedMap = Random().nextInt(WORLD_THEMES.length);
        }
        maybeSelectPlayerOrMap();
      }
    }
    _tickSendSelectionToNetwork(duration);
  }

  /// Moves a bot player's vote to the world with the most votes among other
  /// active peers in WORLD_SELECT so the bot never blocks human majority.
  void _syncBotVoteToMajorityWorld() {
    if (_botName.isEmpty || _selectedWorldName != null) {
      return;
    }
    _pruneLobbySelections();
    if (_otherLobbySelections.isEmpty) {
      return;
    }
    final Map<int, int> counts = <int, int>{};
    for (final entry in _otherLobbySelections.values) {
      final int idx = entry.worldIndex;
      if (idx >= 0 && idx < WORLD_THEMES.length) {
        counts[idx] = (counts[idx] ?? 0) + 1;
      }
    }
    if (counts.isEmpty) {
      return;
    }
    int bestWorld = _selectedMap;
    int bestCount = counts[_selectedMap] ?? 0;
    counts.forEach((int worldIdx, int count) {
      if (count > bestCount || (count == bestCount && worldIdx < bestWorld)) {
        bestCount = count;
        bestWorld = worldIdx;
      }
    });
    if (_selectedMap != bestWorld) {
      _selectedMap = bestWorld;
      _sendWorldSelectUiAction(_selectedMap);
      _nextSendToNetwork = UPDATE_SELECTION_TO_NETWORK_TIME;
    }
  }

  void _sendWorldSelectUiAction(int worldIndex) {
    if (worldIndex >= 0) {
      _ensureLobbyInitialized();
    }
    final PlayerUiAction selected = PlayerUiAction()
      ..name = _localStorage['playerName']
      ..worldSelectedIndex = worldIndex
      ..playerSpriteIndex = _selectedPlayerSprite;
    if (_lobbyCommanderId.isNotEmpty) {
      selected.lobbyCommanderId = _lobbyCommanderId;
    }
    if (_lobbyUuid.isNotEmpty) {
      selected.lobbyUuid = _lobbyUuid;
    }
    if (_lobbyMemberIds.isNotEmpty) {
      selected.lobbyMemberIds.addAll(_lobbyMemberIds);
    }
    final String? peerId = _network.peer.getId();
    if (peerId != null && peerId.isNotEmpty) {
      selected.connectionId = peerId;
    }
    _network.peer.sendDataWithKeyFramesToAll(
      GameStateUpdates()
        ..stateUpdate.add(StateUpdate()..playerUiAction = selected),
    );
  }

  void _tickSendSelectionToNetwork(double duration) {
    _reconcileLobbyState();
    _nextSendToNetwork -= duration;
    if (playerSelected() && !_browsingActiveGames) {
      final Set<String> activeIds =
          _network.safeActiveConnections().keys.toSet();
      final bool hasNewConnection =
          activeIds.any((String id) => !_lastBroadcastConnIds.contains(id));
      if (_nextSendToNetwork < 0 || hasNewConnection) {
        _nextSendToNetwork = UPDATE_SELECTION_TO_NETWORK_TIME;
        _lastBroadcastConnIds = activeIds;
        _sendWorldSelectUiAction(_selectedMap);
      }
    }
  }

  double _easedFadeAlpha() {
    final double u = 1.0 - _fadeInProgress.clamp(0.0, 1.0);
    return 1.0 - u * u * u;
  }

  void _drawPlayerSprites(double duration) {
    _backButtonRect = null;
    if (_spritePositions == null || _playerCardRects == null) {
      _customMessage = null;
      _partitionSprites();
    }
    if (clearBackground) {
      _context.clearRect(0, 0, _width, _height);
    }
    final double fade = _easedFadeAlpha();
    final double slideY = (1.0 - fade) * 20.0;

    _context.save();
    _context.globalAlpha = fade;
    _context.translate(0, slideY);

    final int titleSize = (min(_width, _height) * 0.052).round().clamp(18, 38);
    final int headerY = max(22, (_height * 0.062).round());
    final String defaultHeader = _nameOverlay != null
        ? "SELECT YOUR FIGHTER!"
        : "${_localStorage['playerName']} select your player!";
    drawCenteredText(
        _customMessage ?? defaultHeader,
        headerY,
        titleSize);

    for (int i = 0; i < PLAYER_SPRITES.length; i++) {
      final Rectangle<double> card = _playerCardRects![i];
      final bool selected = _selectedPlayerSprite == i;
      final HTMLImageElement img = _imageIndex.getImageByName(PLAYER_SPRITES[i]);
      final int imgWidth = PLAYER_SPRITE_SIZES[i];
      final int imgHeight = max(1, img.height);
      final double maxSpriteW = card.width * 0.74;
      final double maxSpriteH = card.height * 0.74;
      final double sScale = min(maxSpriteW / imgWidth, maxSpriteH / imgHeight);
      final double drawW = imgWidth * sScale;
      final double drawH = imgHeight * sScale;
      final double cx = card.left + card.width * 0.5;
      final double cy = card.top + card.height * 0.52;

      _context.save();
      // Cartoon fighter card background + crisp border so touch hitboxes are unmistakable!
      _context.fillStyle = "rgba(8, 22, 46, 0.36)".toJS;
      _context.beginPath();
      _context.roundRect(card.left + 3, card.top + 4, card.width, card.height, 14.0.toJS);
      _context.fill();

      _context.fillStyle = (selected
              ? "rgba(28, 72, 138, 0.86)"
              : "rgba(14, 34, 68, 0.62)")
          .toJS;
      _context.beginPath();
      _context.roundRect(card.left, card.top, card.width, card.height, 14.0.toJS);
      _context.fill();

      _context.strokeStyle =
          (selected ? "#ffe44d" : "rgba(255, 255, 255, 0.42)").toJS;
      _context.lineWidth = selected ? 3.5 : 1.8;
      _context.stroke();

      if (!selected) {
        _context.globalAlpha = fade * 0.72;
        _context.drawImage(img, 0, 0, imgWidth, imgHeight, cx - drawW * 0.5,
            cy - drawH * 0.5, drawW, drawH);
      } else {
        _context.globalAlpha = fade;
        final double haloR = max(drawW, drawH) * 0.68;
        final CanvasGradient halo =
            _context.createRadialGradient(cx, cy, 4, cx, cy, haloR);
        halo.addColorStop(0.0, "rgba(255, 246, 150, 0.72)");
        halo.addColorStop(0.6, "rgba(255, 255, 255, 0.24)");
        halo.addColorStop(1.0, "rgba(255, 255, 255, 0.0)");
        _context.fillStyle = halo;
        _context.beginPath();
        _context.arc(cx, cy, haloR, 0, 2 * pi);
        _context.fill();

        final int frameCount = imgWidth > 0 ? max(1, img.width ~/ imgWidth) : 4;
        if (frameCount >= 4) {
          _frameTime = LocalPlayerSprite.advanceWalkAnimTime(
            _frameTime,
            duration,
            frameCount: frameCount,
          );
          final int previewFrame = LocalPlayerSprite.walkFrameIndexForTime(
            _frameTime,
            frameCount: frameCount,
          );
          _animateX = previewFrame * imgWidth;
          _context.drawImage(img, _animateX, 0, imgWidth, imgHeight,
              cx - drawW * 0.5, cy - drawH * 0.5, drawW, drawH);
        } else {
          _frameTime += duration;
          _context.drawImage(img, _animateX, 0, imgWidth, imgHeight,
              cx - drawW * 0.5, cy - drawH * 0.5, drawW, drawH);
          if (_frameTime > 0.25) {
            _frameTime = 0.0;
            _animateX = _animateX + imgWidth;
            if (_animateX + 5 >= img.width) {
              _animateX = 0;
            }
          }
        }
      }
      _context.restore();
    }

    _drawPlayerSelectButtons(fade);
    _context.restore();
  }

  void _drawPlayerSelectButtons(double fade) {
    if (!_imageIndex.finishedLoadingImages() || stillFindingGame) {
      _confirmButtonRect = null;
      _createNewGameButtonRect = null;
      _activeGamesButtonRect = null;
      return;
    }
    final bool canJoin = _canJoinGameFromPlayerSelect();
    const String createLabel = "CREATE NEW GAME";
    final double bottomPad = max(10.0, _height * 0.03);

    if (!canJoin) {
      _confirmButtonRect = null;
      _activeGamesButtonRect = null;
      final double btnH = (_height * 0.115).clamp(44.0, 56.0);
      final int fontPx = (btnH * 0.40).round().clamp(14, 20);
      _context.save();
      _context.font = '900 ${fontPx}px "Trebuchet MS", Arial, sans-serif';
      final double btnW = min(
          _width - 24.0,
          max((_width * 0.34).clamp(180.0, 260.0),
              _context.measureText(createLabel).width + 44.0));
      _context.restore();

      final double btnX = (_width - btnW) * 0.5;
      final double btnY = _height - btnH - bottomPad;
      final Rectangle<double> createRect =
          Rectangle<double>(btnX, btnY, btnW, btnH);
      _createNewGameButtonRect = createRect;

      _drawActionPillInRect(createLabel, createRect, fade,
          enabled: true,
          fontPx: fontPx,
          topColor: "#5be870",
          bottomColor: "#24a844",
          strokeColor: "#0e2216");
      return;
    }

    final String playLabel = _playWithPlayersLabel();
    final String? rawSubtitle = _playWithPlayersSubtitle();
    final int activeGameCount = _network.joinableGames().length;
    const String gamesLabel = "ACTIVE GAMES";
    final String gamesSubtitle =
        activeGameCount == 1 ? "1 game" : "$activeGameCount games";

    final double playH = (_height * 0.135).clamp(52.0, 66.0);
    final int playFontPx = (playH * 0.36).round().clamp(15, 22);
    final int playSubFontPx = (playH * 0.24).round().clamp(11, 14);

    final double sideH = (playH * 0.78).clamp(38.0, 50.0);
    final int sideFontPx = (sideH * 0.28).round().clamp(10, 13);
    final int sideSubFontPx = (sideH * 0.24).round().clamp(9, 12);
    const double gap = 10.0;
    const double sideMargin = 10.0;

    _context.save();
    _context.font = '900 ${sideFontPx}px "Trebuchet MS", Arial, sans-serif';
    final double createW = min(
        max(112.0, _width * 0.22),
        max(118.0, _context.measureText(createLabel).width + 24.0));
    final double gamesW = min(
        max(106.0, _width * 0.20),
        max(110.0, _context.measureText(gamesLabel).width + 24.0));

    _context.font = '900 ${playFontPx}px "Trebuchet MS", Arial, sans-serif';
    final double maxCenteredPlayW =
        max(140.0, _width - 2 * (sideMargin + gap + max(createW, gamesW)));
    final double playW = min(
        max(168.0, _width * 0.34),
        max(168.0, _context.measureText(playLabel).width + 48.0))
        .clamp(140.0, max(168.0, maxCenteredPlayW));

    String? subtitle;
    if (rawSubtitle != null) {
      _context.font = '700 ${playSubFontPx}px "Trebuchet MS", Arial, sans-serif';
      subtitle = _truncateLabelToWidth(rawSubtitle, playW - 24.0);
    }
    _context.restore();

    // Keep PLAY NOW! centered on screen; place ACTIVE GAMES to its left and
    // CREATE NEW GAME to its right.
    final double playX = (_width - playW) * 0.5;
    final double playY = _height - playH - bottomPad;
    final double sideY = playY + (playH - sideH) * 0.5;
    final double leftX = max(sideMargin, playX - gap - gamesW);
    final double rightX = min(_width - createW - sideMargin, playX + playW + gap);

    final Rectangle<double> playRect =
        Rectangle<double>(playX, playY, playW, playH);
    final Rectangle<double> gamesRect =
        Rectangle<double>(leftX, sideY, gamesW, sideH);
    final Rectangle<double> createRect =
        Rectangle<double>(rightX, sideY, createW, sideH);
    _confirmButtonRect = playRect;
    _createNewGameButtonRect = createRect;
    _activeGamesButtonRect = gamesRect;

    _drawActionPillInRect(playLabel, playRect, fade,
        enabled: true,
        fontPx: playFontPx,
        subtitle: subtitle,
        subtitleFontPx: playSubFontPx);
    _drawActionPillInRect(createLabel, createRect, fade,
        enabled: true,
        fontPx: sideFontPx,
        subtitle: "Coward!",
        subtitleFontPx: sideSubFontPx,
        topColor: "#46b8ff",
        bottomColor: "#1574d4",
        strokeColor: "#0d2440");
    _drawActionPillInRect(gamesLabel, gamesRect, fade,
        enabled: true,
        fontPx: sideFontPx,
        subtitle: gamesSubtitle,
        subtitleFontPx: sideSubFontPx,
        topColor: "#9c6bff",
        bottomColor: "#5a2dd6",
        strokeColor: "#1d0f4a");
  }

  String _truncateLabelToWidth(String text, double maxTextWidth) {
    if (_context.measureText(text).width <= maxTextWidth) {
      return text;
    }
    const String ellipsis = "...";
    String trimmed = text;
    while (trimmed.length > 4 &&
        _context.measureText("$trimmed$ellipsis").width > maxTextWidth) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return "$trimmed$ellipsis";
  }

  void _drawConfirmActionPill(String label, double fade, {bool enabled = true}) {
    final double btnH = (_height * 0.105).clamp(38.0, 52.0);
    final int fontPx = (btnH * 0.44).round().clamp(15, 22);
    _context.save();
    _context.font = '900 ${fontPx}px "Trebuchet MS", Arial, sans-serif';
    final double minTextW = _context.measureText(label).width + 44.0;
    final double btnW = max((_width * 0.28).clamp(156.0, 236.0), minTextW);
    final double btnX = (_width - btnW) * 0.5;
    final double btnY = (_height - btnH - max(10.0, _height * 0.03));
    _context.restore();

    final Rectangle<double> rect = Rectangle<double>(btnX, btnY, btnW, btnH);
    _confirmButtonRect = rect;
    _drawActionPillInRect(label, rect, fade, enabled: enabled, fontPx: fontPx);
  }

  void _drawActionPillInRect(
    String label,
    Rectangle<double> rect,
    double fade, {
    bool enabled = true,
    required int fontPx,
    String? subtitle,
    int subtitleFontPx = 10,
    String topColor = "#5be870",
    String bottomColor = "#24a844",
    String strokeColor = "#0e2216",
  }) {
    final double btnX = rect.left;
    final double btnY = rect.top;
    final double btnW = rect.width;
    final double btnH = rect.height;

    _context.save();
    _context.font = '900 ${fontPx}px "Trebuchet MS", Arial, sans-serif';
    _context.globalAlpha = enabled ? fade : fade * 0.65;
    _context.fillStyle = "rgba(8, 20, 38, 0.45)".toJS;
    _context.beginPath();
    _context.roundRect(btnX + 2, btnY + 3, btnW, btnH, (btnH * 0.5).toJS);
    _context.fill();

    final CanvasGradient grad =
        _context.createLinearGradient(0, btnY, 0, btnY + btnH);
    if (enabled) {
      grad.addColorStop(0.0, topColor);
      grad.addColorStop(1.0, bottomColor);
    } else {
      grad.addColorStop(0.0, "#6b7a8f");
      grad.addColorStop(1.0, "#424d5c");
    }
    _context.fillStyle = grad;
    _context.beginPath();
    _context.roundRect(btnX, btnY, btnW, btnH, (btnH * 0.5).toJS);
    _context.fill();

    _context.strokeStyle = (enabled ? strokeColor : "#1c2430").toJS;
    _context.lineWidth = 3.2;
    _context.stroke();

    _context.strokeStyle =
        (enabled ? "#ffe97a" : "rgba(190, 205, 225, 0.45)").toJS;
    _context.lineWidth = 1.8;
    _context.beginPath();
    _context.roundRect(
        btnX + 2, btnY + 2, btnW - 4, btnH - 4, ((btnH - 4) * 0.5).toJS);
    _context.stroke();

    _context.textAlign = "center";
    _context.textBaseline = "middle";
    _context.lineJoin = "round";
    _context.strokeStyle = (enabled ? "#0d2214" : "#18202a").toJS;
    _context.lineWidth = 3.6;
    final double titleY =
        subtitle != null ? btnY + btnH * 0.36 : btnY + btnH * 0.52;
    _context.strokeText(label, btnX + btnW * 0.5, titleY);
    _context.fillStyle =
        (enabled ? "#ffffff" : "rgba(255, 255, 255, 0.6)").toJS;
    _context.fillText(label, btnX + btnW * 0.5, titleY);

    if (subtitle != null) {
      _context.font = '700 ${subtitleFontPx}px "Trebuchet MS", Arial, sans-serif';
      _context.lineWidth = 1.4;
      final double subY = btnY + btnH * 0.72;
      _context.strokeText(subtitle, btnX + btnW * 0.5, subY);
      _context.fillStyle = "#ffe97a".toJS;
      _context.fillText(subtitle, btnX + btnW * 0.5, subY);
    }
    _context.restore();
  }

  List<Point<int>>? _spritePositions = null;
  int _maxWidth = -1;

  void _partitionSprites() {
    _spritePositions = [];
    _playerCardRects = [];
    for (int i = 0; i < PLAYER_SPRITES.length; i++) {
      int imgWidth = PLAYER_SPRITE_SIZES[i];
      if (_maxWidth < imgWidth) {
        _maxWidth = imgWidth;
      }
    }
    const int cols = 4;
    final int rows = (PLAYER_SPRITES.length + cols - 1) ~/ cols;
    final double topMargin = max(76.0, _height * 0.20);
    final double bottomReserve = max(58.0, _height * 0.165);
    final double availH = max(140.0, _height - topMargin - bottomReserve);
    final double availW = max(240.0, _width * 0.86);
    final double gapX = min(18.0, availW * 0.028);
    final double gapY = min(14.0, availH * 0.045);
    final double cardW =
        ((availW - gapX * (cols - 1)) / cols).clamp(56.0, 175.0);
    final double cardH =
        ((availH - gapY * (rows - 1)) / rows).clamp(40.0, 138.0);
    final double gridW = cardW * cols + gapX * (cols - 1);
    final double gridH = cardH * rows + gapY * (rows - 1);
    final double startX = (_width - gridW) * 0.5;
    final double startY = topMargin + (availH - gridH) * 0.5;

    for (int i = 0; i < PLAYER_SPRITES.length; i++) {
      final int col = i % cols;
      final int row = i ~/ cols;
      final double left = startX + col * (cardW + gapX);
      final double top = startY + row * (cardH + gapY);
      _playerCardRects!.add(Rectangle<double>(left, top, cardW, cardH));
      _spritePositions!.add(Point<int>(left.round(), top.round()));
    }
  }

  /// Draws the Mega Man-style 3x3 World Boss Selector with the 8 procedural
  /// world themes ringing the chosen player sprite in the center cell!
  void _drawActiveGamesBrowser(double duration) {
    if (clearBackground) {
      _context.clearRect(0, 0, _width, _height);
    }
    final double fade = _easedFadeAlpha();
    final double slideY = (1.0 - fade) * 22.0;

    final double headerH = max(62.0, _height * 0.115);
    final List<DiscoveredGame> games = _network.joinableGames();

    _context.save();
    _context.globalAlpha = fade;
    _context.translate(0, slideY);

    final int titleSize = (min(_width, _height) * 0.052).round().clamp(24, 42);
    drawCenteredText(
      games.isEmpty ? "NO ACTIVE GAMES" : "ACTIVE GAMES (${games.length})",
      (headerH * 0.58).round(),
      titleSize,
    );

    if (games.isEmpty) {
      _activeGameCardRects = null;
      _activeGameCommanderIds = <String>[];
      _context.fillStyle = "rgba(215, 232, 255, 0.82)".toJS;
      _context.font = '700 18px "Trebuchet MS", Arial, sans-serif';
      _context.textAlign = "center";
      _context.textBaseline = "middle";
      _context.fillText(
        "All commander connections closed or full.",
        _width * 0.5,
        _height * 0.46,
      );
      _context.font = '600 14px "Trebuchet MS", Arial, sans-serif';
      _context.fillStyle = "rgba(180, 205, 240, 0.72)".toJS;
      _context.fillText(
        "Use the back arrow to return and create a new game.",
        _width * 0.5,
        _height * 0.54,
      );
    } else {
      final double cardW = min(560.0, _width * 0.84);
      final double cardH = min(78.0, max(58.0, (_height - headerH - 60.0) / max(3, games.length) - 12.0));
      const double cardGap = 12.0;
      final double totalH = games.length * cardH + (games.length - 1) * cardGap;
      final double startX = (_width - cardW) * 0.5;
      final double startY = max(headerH + 12.0, (_height - totalH) * 0.48);

      final List<Rectangle<double>> rects = <Rectangle<double>>[];
      final List<String> ids = <String>[];

      for (int i = 0; i < games.length; i++) {
        final DiscoveredGame game = games[i];
        final double y = startY + i * (cardH + cardGap);
        if (y + cardH > _height - 12.0) {
          break;
        }
        final Rectangle<double> rect = Rectangle<double>(startX, y, cardW, cardH);
        rects.add(rect);
        ids.add(game.commanderId);

        final String mapRaw = game.gameState.mapName;
        String worldLabel = "Unknown World";
        if (mapRaw.isNotEmpty) {
          final ParsedGeneratedMap? parsed = parseGeneratedMapName(mapRaw);
          if (parsed != null) {
            worldLabel = parsed.theme.name;
          } else {
            worldLabel = mapRaw;
          }
        }
        final PlayerInfoProto? host = game.gameState.playerInfo
            .cast<PlayerInfoProto?>()
            .firstWhere((p) => p!.connectionId == game.commanderId,
                orElse: () => game.gameState.playerInfo.isNotEmpty
                    ? game.gameState.playerInfo.first
                    : null);
        final String hostName =
            (host != null && host.name.trim().isNotEmpty)
                ? host.name.trim()
                : game.commanderId;
        final int playerCount = game.gameState.playerInfo.length;
        final String pingText = game.connection.hasLatencySample
            ? "${game.connection.expectedLatency().inMilliseconds}ms"
            : "--ms";

        _context.fillStyle = "rgba(14, 28, 54, 0.84)".toJS;
        _context.beginPath();
        _context.roundRect(rect.left, rect.top, rect.width, rect.height, 14.0.toJS);
        _context.fill();

        _context.strokeStyle = "rgba(130, 185, 255, 0.55)".toJS;
        _context.lineWidth = 1.8;
        _context.stroke();

        _context.textAlign = "left";
        _context.textBaseline = "middle";
        _context.fillStyle = "#ffffff".toJS;
        _context.font = '900 18px "Trebuchet MS", Arial, sans-serif';
        _context.fillText(
          _truncateLabelToWidth(worldLabel, cardW - 140.0),
          rect.left + 16.0,
          rect.top + cardH * 0.34,
        );

        _context.fillStyle = "#b8d6ff".toJS;
        _context.font = '700 13px "Trebuchet MS", Arial, sans-serif';
        _context.fillText(
          _truncateLabelToWidth(
              "Host: $hostName · $playerCount/${GameState.maxPlayers} players · $pingText",
              cardW - 140.0),
          rect.left + 16.0,
          rect.top + cardH * 0.70,
        );

        final Rectangle<double> joinBadge = Rectangle<double>(
            rect.right - 106.0, rect.top + (cardH - 34.0) * 0.5, 90.0, 34.0);
        _drawActionPillInRect(
          "JOIN ▶",
          joinBadge,
          fade,
          enabled: true,
          fontPx: 12,
          topColor: "#46b8ff",
          bottomColor: "#1574d4",
          strokeColor: "#0d2440",
        );
      }
      _activeGameCardRects = rects;
      _activeGameCommanderIds = ids;
    }

    if (_selectedWorldName == null && _botName.isEmpty) {
      _drawBackArrowButton(fade);
    } else {
      _backButtonRect = null;
    }

    _context.restore();
  }

  void _drawMegaManWorldSelector(double duration) {
    if (clearBackground) {
      _context.clearRect(0, 0, _width, _height);
    }
    final double fade = _easedFadeAlpha();
    final double slideY = (1.0 - fade) * 22.0;

    // Responsive 4x3 grid layout centered neatly above the ready-players strip and bottom button.
    final double headerH = max(58.0, _height * 0.11);
    final double bottomMargin = max(86.0, _height * 0.155);
    final double availH = max(210.0, _height - headerH - bottomMargin);
    final double availW = max(320.0, _width * 0.88);
    final double gap = min(16.0, min(availW, availH) * 0.032);
    final double cellSize =
        min((availH - gap * 2) / 3.0, (availW - gap * 3) / 4.0 * 0.86)
            .clamp(68.0, 162.0);
    final double tileW = cellSize * 1.18;
    final double tileH = cellSize * 0.94;
    final double gridW = tileW * 4 + gap * 3;
    final double gridH = tileH * 3 + gap * 2;
    final double originX = (_width - gridW) * 0.5;
    final double originY = headerH + (availH - gridH) * 0.5;

    _mapTileRects = List.generate(WORLD_THEMES.length, (i) {
      final Point<int> g = _GRID_COORDS[i];
      return Rectangle<double>(
        originX + g.x * (tileW + gap),
        originY + g.y * (tileH + gap),
        tileW,
        tileH,
      );
    });

    _context.save();
    _context.globalAlpha = fade;
    _context.translate(0, slideY);

    // Title banner.
    final String message = _customMessage ??
        (_network.hasOpenConnection()
            ? "HURRY! SELECT WORLD!"
            : "SELECT YOUR WORLD!");
    final int titleSize = (min(_width, _height) * 0.052).round().clamp(24, 44);
    drawCenteredText(message, (headerH * 0.58).round(), titleSize);

    // Prune disconnected or stale lobby peers before drawing tiles.
    _pruneLobbySelections();

    // Draw all 12 world theme tiles in the 4x3 grid.
    for (int i = 0; i < WORLD_THEMES.length; i++) {
      final WorldThemeSpec theme = WORLD_THEMES[i];
      final Rectangle<double> rect = _mapTileRects![i];
      final bool selected = i == _selectedMap;
      final List<({String name, int spriteIndex})> tilePeers =
          _otherLobbySelections.values
              .where((p) => p.worldIndex == i)
              .map((p) => (name: p.name, spriteIndex: p.spriteIndex))
              .toList();
      _drawWorldThemeTile(theme, rect, selected, tilePeers, fade);
    }

    final voteStatus = selectedWorldVoteStatus();
    _drawVoteStatusStrip(originY + gridH, fade, voteStatus);
    _drawConfirmActionPill(
      "DROP IN ▶",
      fade,
      enabled: voteStatus.hasMajority,
    );
    if (_selectedWorldName == null && _botName.isEmpty) {
      _drawBackArrowButton(fade);
    } else {
      _backButtonRect = null;
    }

    _context.restore();
  }

  void _drawVoteStatusStrip(
    double gridBottomY,
    double fade,
    ({int votes, int needed, int total, bool hasMajority}) voteStatus,
  ) {
    if (voteStatus.hasMajority) {
      return;
    }

    final double stripTop = gridBottomY + 6.0;
    final double pillAreaTop =
        (_height - (_height * 0.105).clamp(38.0, 52.0) - max(10.0, _height * 0.03));
    final double availH = pillAreaTop - stripTop - 4.0;
    if (availH < 20.0) {
      return;
    }

    const double chipH = 24.0;
    final double y = stripTop + (availH - chipH) * 0.5;
    final String worldName = WORLD_THEMES[_selectedMap].name;
    final String text =
        "Not enough votes for $worldName (${voteStatus.votes}/${voteStatus.needed})";

    _context.save();
    _context.globalAlpha = fade;
    _context.font = 'bold 12px "Trebuchet MS", Arial, sans-serif';
    final double chipW =
        min(_width - 24.0, _context.measureText(text).width + 26.0);
    final double chipX = (_width - chipW) * 0.5;

    _context.fillStyle = "rgba(15, 23, 42, 0.82)".toJS;
    _context.strokeStyle = "rgba(251, 191, 36, 0.85)".toJS;
    _context.lineWidth = 1.6;
    _context.beginPath();
    _context.roundRect(chipX, y, chipW, chipH, 12.0.toJS);
    _context.fill();
    _context.stroke();

    _context.fillStyle = "#fde68a".toJS;
    _context.textAlign = "center";
    _context.textBaseline = "middle";
    _context.fillText(
      _truncateLabelToWidth(text, chipW - 16.0),
      _width * 0.5,
      y + chipH * 0.5 + 0.5,
    );
    _context.restore();
  }

  void _drawBackArrowButton(double fade) {
    final double size = (_height * 0.082).clamp(32.0, 44.0);
    const double x = 12.0;
    const double y = 10.0;
    _backButtonRect = Rectangle<double>(x, y, size, size);

    final double cx = x + size * 0.5;
    final double cy = y + size * 0.5;
    final double r = size * 0.5;

    _context.save();
    _context.globalAlpha = fade;
    _context.fillStyle = "rgba(12, 24, 46, 0.85)".toJS;
    _context.beginPath();
    _context.arc(cx, cy, r, 0, pi * 2.0);
    _context.fill();

    _context.strokeStyle = "rgba(255, 233, 122, 0.85)".toJS;
    _context.lineWidth = 2.0;
    _context.stroke();

    // Left-pointing arrow chevron + stem.
    final double aw = size * 0.24;
    final double ah = size * 0.22;
    _context.strokeStyle = "#ffffff".toJS;
    _context.lineWidth = 2.8;
    _context.lineCap = "round";
    _context.lineJoin = "round";
    _context.beginPath();
    _context.moveTo(cx + aw, cy);
    _context.lineTo(cx - aw, cy);
    _context.moveTo(cx - aw + ah * 0.85, cy - ah);
    _context.lineTo(cx - aw, cy);
    _context.lineTo(cx - aw + ah * 0.85, cy + ah);
    _context.stroke();
    _context.restore();
  }

  void _drawWorldThemeTile(
    WorldThemeSpec theme,
    Rectangle<double> rect,
    bool selected,
    List<({String name, int spriteIndex})> otherPlayers,
    double fade,
  ) {
    final double pulse = sin(_animTime * 7.5) * 0.5 + 0.5;
    final double pop = selected ? (1.035 + pulse * 0.025) : 1.0;
    final double cx = rect.left + rect.width * 0.5;
    final double cy = rect.top + rect.height * 0.5;
    final double w = rect.width;
    final double h = rect.height;
    final double r = 12.0;

    _context.save();
    _context.translate(cx, cy);
    _context.scale(pop, pop);
    _context.translate(-w * 0.5, -h * 0.5);
    _context.globalAlpha = selected ? fade : fade * 0.88;

    // Cartoon drop shadow.
    _context.fillStyle = "rgba(8, 24, 52, 0.45)".toJS;
    _context.beginPath();
    _context.roundRect(4, 5, w, h, r.toJS);
    _context.fill();

    // Clipped theme mini-diorama preview artwork!
    _context.save();
    _context.beginPath();
    _context.roundRect(0, 0, w, h, r.toJS);
    _context.clip();

    final HTMLCanvasElement preview = WorldGenerator.getThemePreview(theme);
    _context.drawImage(preview, 0, 0, w, h);

    // Slight dim on unselected tiles so the active Mega Man pick jumps right out.
    if (!selected) {
      _context.fillStyle = "rgba(8, 22, 46, 0.24)".toJS;
      _context.fillRect(0, 0, w, h);
    }

    // Bottom Mega Man nameplate bar inside the frame.
    final double barH = max(22.0, h * 0.24);
    _context.fillStyle = (selected
            ? "rgba(14, 34, 68, 0.92)"
            : "rgba(12, 26, 52, 0.82)")
        .toJS;
    _context.fillRect(0, h - barH, w, barH);

    // Accent stripe along top of nameplate.
    _context.fillStyle = theme.accentColor.toJS;
    _context.fillRect(0, h - barH, w, 2.6);

    // Bold cartoon world name.
    final double nameSize = (barH * 0.58).clamp(11.0, 17.0);
    _context.font =
        "900 ${nameSize.round()}px 'Comic Sans MS', 'Trebuchet MS', Arial, sans-serif";
    _context.textAlign = "center";
    _context.textBaseline = "middle";
    _context.lineJoin = "round";
    _context.lineWidth = 3.0;
    _context.strokeStyle = "#081426".toJS;
    _context.strokeText(theme.name, w * 0.5, h - barH * 0.46);
    _context.fillStyle = (selected ? "#ffe85c" : "#ffffff").toJS;
    _context.fillText(theme.name, w * 0.5, h - barH * 0.46);

    // Special "LOW G" badge on Lunar tile!
    if (theme.badgeText.isNotEmpty) {
      final double bw = 46.0;
      final double bh = 17.0;
      final double bx = w - bw - 6.0;
      final double by = 6.0;
      _context.fillStyle = "#ffe047".toJS;
      _context.strokeStyle = "#162038".toJS;
      _context.lineWidth = 2.0;
      _context.beginPath();
      _context.roundRect(bx, by, bw, bh, 8.0.toJS);
      _context.fill();
      _context.stroke();
      _context.font = "900 10px 'Trebuchet MS', Arial, sans-serif";
      _context.fillStyle = "#141d30".toJS;
      _context.fillText(theme.badgeText, bx + bw * 0.5, by + bh * 0.54);
    }
    _context.restore();

    // Bold Mega Man comic outer border.
    _context.strokeStyle = "#0b1a30".toJS;
    _context.lineWidth = selected ? 5.0 : 3.5;
    _context.beginPath();
    _context.roundRect(0, 0, w, h, r.toJS);
    _context.stroke();

    _context.strokeStyle =
        (selected ? "#ffe44d" : "rgba(255, 255, 255, 0.55)").toJS;
    _context.lineWidth = selected ? 2.8 : 1.5;
    _context.beginPath();
    _context.roundRect(1.5, 1.5, w - 3, h - 3, (r - 1.5).toJS);
    _context.stroke();

    // Animated pulsing Mega Man corner target brackets on the selected tile!
    if (selected) {
      final double off = 4.0 + pulse * 3.5;
      final double leg = 14.0;
      _context.strokeStyle = "#fff275".toJS;
      _context.lineWidth = 3.6;
      _context.lineCap = "round";
      // Top-left
      _context.beginPath();
      _context.moveTo(-off, -off + leg);
      _context.lineTo(-off, -off);
      _context.lineTo(-off + leg, -off);
      // Top-right
      _context.moveTo(w + off - leg, -off);
      _context.lineTo(w + off, -off);
      _context.lineTo(w + off, -off + leg);
      // Bottom-left
      _context.moveTo(-off, h + off - leg);
      _context.lineTo(-off, h + off);
      _context.lineTo(-off + leg, h + off);
      // Bottom-right
      _context.moveTo(w + off - leg, h + off);
      _context.lineTo(w + off, h + off);
      _context.lineTo(w + off, h + off - leg);
      _context.stroke();
    }

    // Draw avatars on top of the world tile for the local player and any peers
    // currently selecting this world.
    final List<({String name, int spriteIdx, bool isLocal})> tilePlayers = [];
    if (selected) {
      final String localName =
          (_localStorage['playerName'] ?? 'Player').trim().isEmpty
              ? 'Player'
              : _localStorage['playerName']!.trim();
      tilePlayers.add((
        name: localName,
        spriteIdx: _selectedPlayerSprite,
        isLocal: true,
      ));
    }
    for (final peer in otherPlayers) {
      tilePlayers.add((
        name: peer.name,
        spriteIdx: peer.spriteIndex,
        isLocal: false,
      ));
    }

    if (tilePlayers.isNotEmpty) {
      final double avatarSize = (min(w, h) * 0.34).clamp(26.0, 42.0);
      final double gap = 6.0;
      final double totalAvW = tilePlayers.length * avatarSize +
          (tilePlayers.length - 1) * gap;
      double ax = w * 0.5 - totalAvW * 0.5;
      final double ay = h - max(22.0, h * 0.24) - avatarSize - 4.0;
      final int animFrame =
          LocalPlayerSprite.walkFrameIndexForTime(_animTime, frameCount: 8);

      for (final p in tilePlayers) {
        final double acx = ax + avatarSize * 0.5;
        final double acy = ay + avatarSize * 0.5;
        // Glowing circular backdrop behind the character avatar on the tile.
        _context.fillStyle = (p.isLocal
                ? "rgba(16, 185, 129, 0.85)"
                : "rgba(18, 36, 68, 0.88)")
            .toJS;
        _context.strokeStyle = (p.isLocal ? "#ffe44d" : "#5ce6ff").toJS;
        _context.lineWidth = p.isLocal ? 2.4 : 1.8;
        _context.beginPath();
        _context.arc(acx, acy, avatarSize * 0.54, 0, pi * 2.0);
        _context.fill();
        _context.stroke();

        if (p.spriteIdx >= 0 && p.spriteIdx < PLAYER_SPRITES.length) {
          final HTMLImageElement? spriteImg =
              _imageIndex.getImageByName(PLAYER_SPRITES[p.spriteIdx]);
          if (spriteImg != null && spriteImg.width > 0) {
            final int frame = p.isLocal ? animFrame : 0;
            final double frameW = spriteImg.width / 8.0;
            _context.drawImage(
              spriteImg,
              frame * frameW,
              0,
              frameW,
              spriteImg.height,
              ax + 2.0,
              ay + 2.0,
              avatarSize - 4.0,
              avatarSize - 4.0,
            );
          }
        } else {
          _context.font = "900 12px 'Trebuchet MS', Arial, sans-serif";
          _context.textAlign = "center";
          _context.textBaseline = "middle";
          _context.fillStyle = "#ffffff".toJS;
          final String initial =
              p.name.isNotEmpty ? p.name[0].toUpperCase() : "?";
          _context.fillText(initial, acx, acy + 1.0);
        }

        // Compact name tag above the avatar.
        if (!p.isLocal) {
          _context.font = "800 10px 'Trebuchet MS', Arial, sans-serif";
          _context.textAlign = "center";
          _context.textBaseline = "middle";
          final String shortName = _truncateLabelToWidth(p.name, 64.0);
          final double tw =
              _context.measureText(shortName).width.toDouble() + 10.0;
          final double py = ay - 10.0;
          _context.fillStyle = "rgba(18, 36, 68, 0.90)".toJS;
          _context.strokeStyle = "#5ce6ff".toJS;
          _context.lineWidth = 1.4;
          _context.beginPath();
          _context.roundRect(acx - tw * 0.5, py - 7, tw, 14, 6.0.toJS);
          _context.fill();
          _context.stroke();
          _context.fillStyle = "#ffffff".toJS;
          _context.fillText(shortName, acx, py);
        }

        ax += avatarSize + gap;
      }
    }

    _context.restore();
  }

  void drawCenteredText(String text, [int y = 0, int size = 20]) {
    _context.save();
    if (clearBackground) {
      _context.clearRect(0, 0, _width, _height);
    }
    _context.font =
        "800 ${size}px 'Comic Sans MS', 'Trebuchet MS', Arial, sans-serif";
    _context.textAlign = "center";
    _context.textBaseline = "middle";
    _context.lineJoin = "round";
    _context.fillStyle = "rgba(8, 36, 72, 0.35)".toJS;
    _context.fillText(text, _width / 2 + 3, y + 4);
    _context.lineWidth = max(4.0, size * 0.14);
    _context.strokeStyle = "#0b2442".toJS;
    _context.strokeText(text, _width / 2, y);
    _context.fillStyle = "#ffffff".toJS;
    _context.fillText(text, _width / 2, y);
    _context.restore();
  }

  void setMapForTest(String name) {
    _selectedWorldName = name;
    _selectedWorldOwnerId = null;
    _selectedLocally = false;
    _localSelectionWallTime = null;
    _localSelectionTickSeconds = 0.0;
    _remoteSelectionWallTime = null;
    _remoteSelectionTickSeconds = 0.0;
  }

  void registerRollbackHandler(
      void Function(String winnerId, String winnerMapName) handler) {
    _onRollbackMapSelection = handler;
  }

  void tickTieBreakTimer(double duration) {
    if (duration <= 0.0) {
      return;
    }
    if (_localSelectionWallTime != null) {
      _localSelectionTickSeconds += duration;
    }
    if (_remoteSelectionWallTime != null) {
      _remoteSelectionTickSeconds += duration;
    }
  }

  String? get selectedWorldOwnerId => _selectedWorldOwnerId;

  List<Rectangle<double>>? get playerCardRectsForTest => _playerCardRects;

  int get selectedPlayerSpriteIndexForTest => _selectedPlayerSprite;

  void setSelectedMapIndexForTest(int index) {
    _selectedMap = index % LobbyNavigator.AVAILABLE_MAPS.length;
  }

  CommanderTieBreakOutcome resolveIncomingCommanderGameState(
      ConnectionWrapper connection, GameStateProto newGameState) {
    if (newGameState.actingCommanderId != connection.id ||
        newGameState.winnerPlayerId.isNotEmpty) {
      return CommanderTieBreakOutcome.none;
    }
    final String remoteId = connection.id;
    final String localId = _network.getPeer().getId() ?? '';

    if (_selectedLocally) {
      if (_isWithinLocalTieBreakWindow() &&
          commanderIdOutranks(remoteId, localId)) {
        LobbyNavigator._log.info(
            "GameState tie-break won by lower natural ID '$remoteId' over '$localId'; rolling back local selection.");
        _applyRemoteWinningSelection(remoteId, newGameState.mapName);
        return CommanderTieBreakOutcome.remoteWinsRollbackToRemote;
      }
      if (_isWithinLocalInFlightGrace() &&
          commanderIdOutranks(localId, remoteId)) {
        _resendLocalWinningMapTo(connection);
        return CommanderTieBreakOutcome.localWinsIgnoreRemote;
      }
      return CommanderTieBreakOutcome.none;
    }

    if (_selectedWorldName != null && _selectedWorldOwnerId != null) {
      final String currentOwner = _selectedWorldOwnerId!;
      if (_isWithinRemoteTieBreakWindow() &&
          commanderIdOutranks(remoteId, currentOwner)) {
        _applyRemoteWinningSelection(remoteId, newGameState.mapName);
        return CommanderTieBreakOutcome.remoteWinsRollbackToRemote;
      }
      if (_isWithinRemoteInFlightGrace() &&
          commanderIdOutranks(currentOwner, remoteId)) {
        return CommanderTieBreakOutcome.localWinsIgnoreRemote;
      }
    }
    return CommanderTieBreakOutcome.none;
  }
}

enum CommanderTieBreakOutcome {
  none,
  localWinsIgnoreRemote,
  remoteWinsRollbackToRemote,
}
