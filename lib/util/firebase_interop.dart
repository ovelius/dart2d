import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:logging/logging.dart' show Logger;

@JS('JSON.parse')
external JSAny? _jsonParse(JSString text);

@JS('JSON.stringify')
external JSString? _jsonStringify(JSAny? value);

/// Lightweight Dart wrapper over the globally loaded Firebase v11 compat JS
/// SDK (`window.firebase`), avoiding extra inline JS helper functions in
/// `web/index.html`.
class FirebaseInterop {
  static final Logger _log = Logger('FirebaseInterop');

  static JSObject? _firebaseObject() {
    final JSAny? fb = globalContext.getProperty('firebase'.toJS);
    if (fb == null || fb.isUndefinedOrNull) {
      return null;
    }
    return fb as JSObject;
  }

  static bool _hasInitializedApp(JSObject fb) {
    final JSAny? apps = fb.getProperty('apps'.toJS);
    if (apps == null || apps.isUndefinedOrNull) {
      return false;
    }
    final JSAny? length = (apps as JSObject).getProperty('length'.toJS);
    return length != null &&
        !length.isUndefinedOrNull &&
        (length as JSNumber).toDartInt > 0;
  }

  /// Awaits the global `ensureFirebaseAuth()` promise defined in `index.html`,
  /// if present.
  static Future<void> ensureAuth() async {
    final JSAny? fn = globalContext.getProperty('ensureFirebaseAuth'.toJS);
    if (fn == null || fn.isUndefinedOrNull) {
      return;
    }
    final JSPromise<JSAny?> promise =
        (fn as JSFunction).callAsFunction() as JSPromise<JSAny?>;
    await promise.toDart.catchError((Object err) {
      _log.warning('Failed to ensure Firebase auth: $err');
      return null;
    });
  }

  /// Writes a WebRTC signaling message to `/messages/<dst>/<src>`.
  static Future<void> sendSignalingMessage(
      String src, String dst, String type, String payload) async {
    await ensureAuth();
    final JSObject? fb = _firebaseObject();
    if (fb == null) {
      return;
    }
    final JSObject db = fb.callMethod('database'.toJS) as JSObject;
    final JSObject dstRef =
        db.callMethod('ref'.toJS, '/messages/$dst'.toJS) as JSObject;
    final JSObject srcRef =
        dstRef.callMethod('child'.toJS, src.toJS) as JSObject;
    final JSObject body = JSObject()
      ..setProperty('src'.toJS, src.toJS)
      ..setProperty('dst'.toJS, dst.toJS)
      ..setProperty('type'.toJS, type.toJS)
      ..setProperty('payload'.toJS, payload.toJS);
    final JSPromise<JSAny?> promise =
        srcRef.callMethod('set'.toJS, body) as JSPromise<JSAny?>;
    await promise.toDart.catchError((Object err) {
      _log.warning('Failed to send signaling message: $err');
      return null;
    });
  }

  /// Toggles Firebase Realtime Database online/offline state.
  static Future<void> setConnectionOnline(bool online) async {
    await ensureAuth();
    final JSObject? fb = _firebaseObject();
    if (fb == null) {
      return;
    }
    final JSObject db = fb.callMethod('database'.toJS) as JSObject;
    db.callMethod((online ? 'goOnline' : 'goOffline').toJS);
  }

  /// Publishes or clears game discovery metadata at `/status/<selfId>/game`.
  static Future<void> setGameMetadata(String selfId, String? gameJson) async {
    await ensureAuth();
    final JSObject? fb = _firebaseObject();
    if (fb == null) {
      return;
    }
    final JSObject db = fb.callMethod('database'.toJS) as JSObject;
    final JSObject gameRef =
        db.callMethod('ref'.toJS, '/status/$selfId/game'.toJS) as JSObject;
    final JSPromise<JSAny?> promise = gameJson == null || gameJson.isEmpty
        ? gameRef.callMethod('remove'.toJS) as JSPromise<JSAny?>
        : gameRef.callMethod('set'.toJS, _jsonParse(gameJson.toJS))
            as JSPromise<JSAny?>;
    await promise.toDart.catchError((Object err) {
      _log.warning('Failed to update Firebase game metadata: $err');
      return null;
    });
  }

  /// Returns the signed-in Firebase Auth UID, or `null` if Firebase is not
  /// loaded/initialized or the user is not yet signed in.
  static String? currentUid() {
    final JSObject? fb = _firebaseObject();
    if (fb == null || !_hasInitializedApp(fb)) {
      return null;
    }
    final JSObject auth =
        (fb.callMethod('auth'.toJS) as JSObject);
    final JSAny? user = auth.getProperty('currentUser'.toJS);
    if (user == null || user.isUndefinedOrNull) {
      return null;
    }
    final JSAny? uid = (user as JSObject).getProperty('uid'.toJS);
    if (uid == null || uid.isUndefinedOrNull) {
      return null;
    }
    return (uid as JSString).toDart;
  }

  /// Writes [jsonString] to `/users/<uid>/stats` in Firebase Realtime Database.
  /// Returns `true` if a write was dispatched.
  static Future<bool> saveUserStats(String jsonString) async {
    final JSObject? fb = _firebaseObject();
    final String? uid = currentUid();
    if (fb == null || uid == null) {
      return false;
    }
    final JSObject db = fb.callMethod('database'.toJS) as JSObject;
    final JSObject ref = db.callMethod('ref'.toJS, '/users/$uid/stats'.toJS) as JSObject;
    final JSAny? parsed = _jsonParse(jsonString.toJS);
    final JSPromise<JSAny?> promise =
        ref.callMethod('set'.toJS, parsed) as JSPromise<JSAny?>;
    await promise.toDart.catchError((Object err) {
      _log.warning('Failed to save user stats: $err');
      return null;
    });
    return true;
  }

  /// Reads `/users/<uid>/stats` from Firebase Realtime Database as a JSON
  /// string, or returns `null` if unavailable, signed out, or empty.
  static Future<String?> loadUserStats() async {
    final JSObject? fb = _firebaseObject();
    final String? uid = currentUid();
    if (fb == null || uid == null) {
      return null;
    }
    final JSObject db = fb.callMethod('database'.toJS) as JSObject;
    final JSObject ref = db.callMethod('ref'.toJS, '/users/$uid/stats'.toJS) as JSObject;
    final JSPromise<JSAny?> promise =
        ref.callMethod('once'.toJS, 'value'.toJS) as JSPromise<JSAny?>;
    final JSAny? snapshot = await promise.toDart.catchError((Object err) {
      _log.warning('Failed to load user stats: $err');
      return null;
    });
    if (snapshot == null || snapshot.isUndefinedOrNull) {
      return null;
    }
    final JSAny? val = (snapshot as JSObject).callMethod('val'.toJS);
    if (val == null || val.isUndefinedOrNull) {
      return null;
    }
    final JSString? json = _jsonStringify(val);
    return json?.toDart;
  }
}
