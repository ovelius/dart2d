# dart2d TODO & Audit Report

Severity levels:
- **Critical**: Can cause connection drops, deadlocks, memory leaks, or severe multiplayer desync.
- **High**: Clear functional bugs, crashes, or major performance issues.
- **Medium**: Real edge-case bugs, subtle gameplay/flow flaws, or avoidable waste.
- **Low**: Minor cleanup, dead code, or small inefficiencies.

---

## Remaining Original TODOs
- [Low] Powersave detect? (Safari/macOS Low Power Mode rAF cap is handled in `lib/util/performance_governor.dart:44`, but no explicit Battery/powersave API detection.)
- [Low] #17: Extend invite URL sharing (in-game Add players modal already shares `?game=<uuid>`) — add lobby button, `&peer=<id>`, and clear `#!` hash on match end.
- [Medium] #21: Dynamic WebAudio pan/volume updates for moving looping sprites (e.g. Snake cloud) instead of freezing `gain`/`panner` at sound start (`lib/res/sounds.dart:244-251`).
- [Low] #28: Adjust mystery powerup probability of "Pencil twist" (currently shares `WeaponState.SHARK_MYSTERY_WEIGHT = 0.35` with Shark in `lib/weapons/weapon_registry.dart:155-175`).
- Enable Identity Platform: https://console.cloud.google.com/marketplace/details/google-cloud-platform/customer-identity?project=dart2d-73e64

---

## Networking, Game Flows & Scalability

### High
- **Inverted `LeakyBucket` bandwidth limiter (and 1000x rate error)** (`lib/net/helpers.dart:355-370`, `lib/net/connection.dart:403,766`): `removeTokens(tokens)` returns `true` when tokens *were* available and removed, yet both ingress and egress checks drop packets when `removeTokens(...) == true`. Also `_fillRatePerMillis` is actually bytes/s (`connection.dart:187`), so multiplying by `durationMillis` and capping at `_fillRatePerMillis * 1000` inflates rate/buffer by 1000x.
- **`fullFramesOverNetwork` decremented per recipient on broadcast** (`lib/net/network.dart:1409-1411`, `lib/net/state_updates.dart:57-64`): `stateBundle` calls `toSpriteUpdate(sprite, keyFrame)` once per recipient with default `consumeFullFrame: true`. With N peers it decrements N times per tick, starving later peers of full-frame spawn data until the next keyframe.
- **Conflicting tie-breaker polarity between map selection and commander election** (`lib/worlds/lobby_navigator.dart:587,604,2189,2196,2206,2211` vs `lib/net/helpers.dart:13-14`, `lib/net/game_state_update_handler.dart:190,261`): `LobbyNavigator` picks the **highest** lexicographical peer ID, while `commanderIdOutranks` picks the **lowest**. Simultaneous map selections that spill past the 1s window or involve a 3rd peer can converge to opposite winners.

### Medium
- **O(S*N^2) forwarding & per-sprite packetization in `parseBundle`** (`lib/net/network.dart:1362-1380`): Calls `safeActiveConnections()` inside the per-sprite loop and wraps each single sprite in its own `GameStateUpdates` envelope + `writeToBuffer()` per recipient instead of batching.
- **#30: O(S*N) per-tick sprite serialization in `stateBundle`** (`lib/net/network.dart:1406-1459`): Re-serializes every `LOCAL` sprite and `gameStateProto` separately per recipient each tick (~8.4% CPU in `trace7`). Cache and serialize the shared base once per `(tickConnections pass, keyFrame)`.
- **`_sendNegotiatorPayload` ignores its `proto` parameter on signaling-server path** (`lib/net/peer.dart:125,190-193`): Calls `negotiator.buildProto()` instead of serializing the passed `proto`, risking stale SDP/candidates or unset-SDP errors during ICE restarts.
- **`ChunkHelper` retry storm at 0ms RTT** (`lib/net/chunk_helper.dart:465-468`): `min(IMAGE_RETRY_DURATION_MILLIS, connectionLatency.inMilliseconds * 2)` sets `_retryTimer[index] = 0.0` at 0ms RTT (localhost / early sample), retrying every single frame.
- **`ChunkHelper` O(L^2) string concatenation & leaked byteworld cache** (`lib/net/chunk_helper.dart:210-211,55,79-82,156`): Uses `_imageBuffer[index]! + data` instead of `StringBuffer`/`BytesBuilder`, and `_byteWorldDataUrlCache` is only evicted on `clientEnter` (leaks for peers disconnecting before entering).
- **`LobbyNavigator` leaks `window` `popstate` listener & assumes non-null `playerName`** (`lib/worlds/lobby_navigator.dart:254-255,1168`): `addEventListener('popstate', ...)` has no removal, and `_localStorage['playerName']` (nullable) is assigned to non-nullable protobuf `String name`.
- **`PeerWrapper.sendDataWithKeyFramesToAll` assertion/null-deref on missing `onlySendTo`** (`lib/net/peer.dart:493-496`): `assert(connection != null)` crashes if `onlySendTo` disconnects between lookup and send.
- **Unclosed `RTCPeerConnection` leak on partial-join commander loss** (`lib/net/network.dart:1622-1629`): `handleCommanderLostWhileJoining` removes unopened entries from `peer.connections` without closing `rtcConnection`.
- **Glare tie-break skips `closed = true`** (`lib/net/peer.dart:695-696`): On simultaneous offer collision, the polite peer removes `connections[src]` and closes `RTCPeerConnection` without marking `connection.closed = true`.
- **`leaveEndedMatch` drops bridge-reachable players & skips `convertToCommander`** (`lib/net/network.dart:119-135`): Removes players not in direct `remaining` when the commander leaves, and calls `setAsActingCommander()` instead of `convertToCommander(...)`.
- **`WorldListener` skips protocol version check & winner check on reconnect** (`lib/worlds/world_listener.dart:100-103,117,156-190`): `_handleServerReply` applies `reply.gameState` without checking `hasGameState()` or `protocolVersion`; `_handleClientConnect` overwrites `existingInfo.name` and replies without checking `_gameState.hasWinner()`.
- **Unbounded `DeathClipTransferManager` buffer allocation & cache** (`lib/net/death_clip_transfer.dart:228-232,259`): Allocates `Uint8List(resp.totalSize)` with no upper bound on peer-claimed `totalSize`, and `_remoteCache` keeps all remote MP4s until `reset()`.
- **`sendGoodbye` may announce a dead successor** (`lib/net/network.dart:1151-1161`): Overwrites `actingCommanderId = _pendingCommandTransfer!` without checking if `_pendingCommandTransfer` is still connected/active.

### Low
- **`LobbyNavigator` 1500ms selection prune can trigger premature majority** (`lib/worlds/lobby_navigator.dart:761-766,955-970`): Lagging/throttled peers get pruned from `_otherLobbySelections`, shrinking `total`.
- **`_reconcileLobbyState()` runs every frame** (`lib/worlds/lobby_navigator.dart:1190-1204`) and `PlayerUiAction` broadcasts every 0.3s to *all* active connections instead of only lobby peers.
- **Malformed signaling messages crash handlers** (`lib/net/peer.dart:662,673,787-790`): `int.parse`, `base64Decode`, `fromBuffer`, and `addIceCandidate` are unguarded; `sdpMLineIndex: 0` is hardcoded in `peer.dart:788` and `connection.dart:582,637`.
- **`ConnectionWrapper.sendData` continues after closing** (`lib/net/connection.dart:749-764`): Calls `checkIfShouldClose(data.keyFrame)` without returning if it closed the connection.
- **Unbounded caches/maps**: `NetworkFpsGovernor._remotePeerGovernors` (`lib/net/network_fps_governor.dart:21-22,102`) never evicts disconnected peers; `WorldListener.bufferedByteWorldOps` (`lib/worlds/world_listener.dart:39-41,49-50`) has no cap.
- **Unused import warning**: `lib/net/game_discovery.dart:4` imports unused `package:dart2d/net/peer.dart` (only `dart analyze lib web` issue).
- **Minor cleanup/consistency**: Force-unwraps in `network.dart:698,1408` and `peer.dart:241-244`; `ChunkHelper.replyWithImageData` throws on stale `startByte >= end` and recurses on unbounded `request.multiply` (`chunk_helper.dart:100-122`); `utf8.decode` per chunk (`chunk_helper.dart:196`); `DateTime.now()` instead of injected `Clock` in `game_discovery.dart:330` and `helpers.dart:352,356`; deep-copying full `GameStateProto` on every incoming `gameState` during load (`game_discovery.dart:40-46`).

---

## Gameplay, Rendering, Weapons, Audio & Death Clips

### High
- **Unmatched `_canvas.restore()` every frame** (`lib/worlds/worm_world.dart:1176`): Previous `save`/`restore` pairs are already balanced, so `:1176` pops an extra canvas state frame every tick.
- **Active sprite sound ID mismatch on removal** (`lib/worlds/worm_world.dart:2177` vs `:1731`): `removeSprite` calls `_sounds.stopPlayId(networkId.toString())`, while `playSoundAtSprite` uses `'sprite:${sprite.networkId}'`. Looping sprite sounds are never stopped on sprite removal.
- **`Mod` dropped from network explosions** (`lib/worlds/worm_world.dart:1870-1874,2093-2112,1941`): `ByteWorldDestruction` omits `mod`, so `clearFromNetworkUpdate` always uses `Mod.UNKNOWN` (losing `Mod.BANANA` audio and `Mod.HYPER` `fullExplosion`). `explosionAtSprite` also omits `mod: mod` when calling `_spawnExplosionVisuals`.
- **`bedrockStep()` forces per-column GPU->CPU `getImageData` flushes & duplicate RGB check** (`lib/worlds/byteworld.dart:195-206,223-275`): Legacy non-procedural maps read back and put back one column at a time even though `_terrainRgba` was already read in `setWorldImage`.
- **Mojibake string in SUPERBINGO callout** (`lib/sprites/worm_player.dart:913`): `"âš¡ SUPERBINGO! âš¡"` instead of `"⚡ SUPERBINGO! ⚡"`.
- **Fragile, partially unguarded positional `ExtraSpriteData` layout** (`lib/sprites/worm_player.dart:261-364,1680-1797`): `commanderToOwnerData` and `parseExtraNetworkData` index `extraInt[0..1]` / `extraFloat[0..1]` without length checks, and slot offsets shift conditionally on `weaponState != null`.
- **Unbounded remote `selectedWeaponIndex` indexing** (`lib/weapons/weapon_state.dart:96,155,757,787,1168-1169`, `lib/weapons/weapon_hud.dart:73,192`): Assigned directly from network `data.extraInt[0]` (`worm_player.dart:1753`) with no bounds check against `weapons.length`.
- **No error handling on `onCanPlay.first` in `Sounds`** (`lib/res/sounds.dart:385-389,408-410,462-468,498-503`): If an audio load/decode fails, `onCanPlay.first` never resolves, leaving `_loadingSounds[sound.url]` stuck forever and blocking `finishedLoadingSounds()`.
- **`_playWebAudioBuffer` calls `unlockAudio()` on every play** (`lib/res/sounds.dart:229,164-174`): While `AudioContext` is suspended, every sound calls `ctx.resume()` and allocates/starts a silent 1-sample `AudioBuffer` + `AudioBufferSourceNode`.

### Medium
- **Asymmetric left vs right acceleration in `_applyVel`** (`lib/sprites/worm_player.dart:1363-1388`): Left checks `velocity.x > -walkAccel` (100.0) instead of `-maxWalk * left` (150.0), capping left acceleration at 100 while right accelerates to 150.
- **Top out-of-bounds check off by a full sprite height** (`lib/worlds/worm_world.dart:450`): Uses `sprite.position.y - sprite.size.y < 0` instead of `sprite.position.y < 0`.
- **Death camera zoom-in hardcoded to 4.95s vs 6.0s respawn** (`lib/worlds/worm_world.dart:1547-1574`): `LocalPlayerSprite.RESPAWN_TIME` is `6.0` (`worm_player.dart:38`), so the camera finishes zooming in ~1.05s early.
- **`checkSpriteCollisions` continues after `sprite.remove = true`** (`lib/worlds/worm_world.dart:403-457`): Removed sprites still collide with remaining grid neighbors and run terrain/bounds checks.
- **Full game loop keeps running behind the win screen** (`lib/worlds/worm_world.dart:1002-1145`): Physics, collisions, spatial grid rebuilds, powerup manager, and full world drawing execute every frame even when `_winScreenActive` is true.
- **Dead `WormWorld.soundEnabled` field** (`lib/worlds/worm_world.dart:70`): Never checked by `playSound*` (only `Sounds.soundEnabled` is used).
- **Scorched pixels desync `_terrainRgba`** (`lib/worlds/byteworld.dart:697-727`): `clearAt` paints soot/scorch via `source-atop` without updating `_terrainRgba`.
- **`clearAtRect` skips `_recordModification`** (`lib/worlds/byteworld.dart:365-379`): Can desync procedural seed-log replay.
- **`_pruneSmallIslands` issues per-pixel `clearRect(px, py, 1, 1)` calls** (`lib/worlds/byteworld.dart:851,877,925-933`).
- **Per-explosion list allocations** (`lib/worlds/byteworld.dart:684,781-782`): Allocates fresh `craterRadii`, `vx`, `vy` lists on every jagged crater blast.
- **Unchecked `inflictor.networkId!` and `playerInfoBySpriteId`** (`lib/sprites/worm_player.dart:1556-1559`) and **`_gunAngleTouchLock!`** (`worm_player.dart:1406,1414`).
- **Per-player linear sprite scans every frame** (`lib/sprites/worm_player.dart:450-478`): `isImmobilizedByShark()` and `_isImmobilizedByPencilYeti()` iterate all sprites each frame.
- **Leaked `mobileControls.listenForTouch` listener** (`lib/weapons/weapon_state.dart:132-152`): Registered anonymously in constructor and never removed on reset.
- **`ballisticsForWeapon` missing 4 weapons** (`lib/weapons/weapon_state.dart:1016-1053`): `Mod.BLUEBOTTLE`, `Mod.PENCIL_YETI`, `Mod.ANVIL_PORTAL`, and `Mod.FROG_LASH` fall through to the generic `(350.0, 0.5)` default.
- **Magic string comparison for Brick builder** (`lib/weapons/weapon_hud.dart:856`): Checks `getSelectedWeapon().name == "Brick builder"` instead of `mod == Mod.BRICK`.
- **`reloadPercent()` divides without guarding `reloadTime <= 0`** (`lib/weapons/abstractweapon.dart:73-75`).
- **Low quality tier stalls pending death-clip snapshot** (`lib/util/death_clip_recorder.dart:424-437`): Early return skips `_pendingSnapshotDelayRemaining` countdown.
- **`_bestCapturedScore` updated before snapshot succeeds** (`lib/util/death_clip_recorder.dart:442-468,400`): `hasLocalClip` returns `true` while pending, causing `worm_world.dart:544-563` to advertise `DEATH_CLIP_READY` prematurely.
- **Reused death-clip loading overlay ignores updated `label` and `onClose`** (`lib/util/death_clip_recorder.dart:177-183`).
- **Share fallback may download a revoked blob URL** (`lib/util/death_clip_recorder.dart:309-319`): Closing the overlay while `navigator.share(...)` awaits revokes `_activeObjectUrl` before `_triggerDownload`.
- **`Sounds.stopPlayId` early-returns when `!soundEnabled`** (`lib/res/sounds.dart:288`): Toggling sound off prevents stopping active looping sources and leaks entries in `_uniqueBufferSources` / `_uniquePlays`.
- **Unbounded `HTMLAudioElement` clone pool** (`lib/res/sounds.dart:365-367`): Multi-play bursts in fallback mode grow `_loadedSounds[url]` without a cap.
- **Unchecked `int.parse(millis)` on `localStorage` cache** (`lib/res/sounds.dart:552`): Corrupted timestamp throws `FormatException` and aborts loading remaining cached sounds.

### Low
- **`addVelocityFromExplosion` ignores non-player targets and self-blames players when `damageDoer == null`** (`lib/worlds/worm_world.dart:2124-2136`).
- **`replaySeedLogOps` uses unchecked casts** (`lib/worlds/byteworld.dart:60-78`).
- **`parseScoreFromBanner` recompiles `RegExp` on every call** (`lib/util/death_clip_recorder.dart:405`).
- **`_playElement` does not clamp `volume` to `[0.0, 1.0]`** (`lib/res/sounds.dart:313`).
- **Dead/unused code & stray semicolons**: `extraSendFlags()` (`worm_player.dart:1354`), stray semicolons (`worm_player.dart:1376,1393,1396`), `weaponStateSelector`/`_effectiveWheelRadius` (`weapon_state.dart:813-847`), `_longestWeaponName` (`weapon_state.dart:80,127-131`).
- **Per-frame Canvas2D gradient/path allocations** in `weapon_icons.dart` (556 lines) and `weapon_hud.dart` (1,175 lines).

---

## Code Structure & Maintainability (Biggest Files)
- **[High] #24: Split monolithic files by domain/feature:**
  - `lib/worlds/world_generator.dart` — **15,725 lines**
  - `lib/worlds/worm_world.dart` — **2,308 lines** (mixes loop, camera, networking, DOM modals, win/rematch flow, and 7 copy-pasted guardian blocks)
  - `lib/worlds/lobby_navigator.dart` — **2,223 lines**
  - `lib/sprites/worm_player.dart` — **2,089 lines**
  - `lib/worlds/loader_animation.dart` — **2,031 lines**
  - `lib/sprites/mummy_sprite.dart` — **1,922 lines**
  - `lib/net/network.dart` — **1,650 lines**
  - `lib/worlds/world_util.dart` — **1,520 lines**
- **[Medium] #25:** Untangle circular dependencies between `WormWorld`, `Network`, and `LobbyNavigator` and separate rendering from simulation/networking.
- **[Low] #27:** Separate Canvas2D rendering code from sprite physics/state classes (`mummy_sprite`, `pencil_yeti`, `pigeon_strike`, `death_effect`, `loader_animation`) for cleaner testing and LOD scaling.
