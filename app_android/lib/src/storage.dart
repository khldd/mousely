import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

import 'package:shared_preferences/shared_preferences.dart';

import 'gestures/gesture_engine.dart';

/// A PC this phone has paired with.
///
/// Its credentials are split on purpose: the [fingerprint] (public, and the
/// thing that decides which machine the phone will talk to) lives in ordinary
/// preferences, while the bearer token lives in [SecretStore], backed by the
/// Android Keystore.
class SavedHost {
  const SavedHost({
    required this.hostId,
    required this.hostName,
    required this.fingerprint,
    required this.addresses,
    required this.port,
  });

  final String hostId;
  final String hostName;

  /// SHA-256 of the PC's certificate, learned while pairing. The phone talks
  /// to no other certificate under this host's name.
  final String fingerprint;

  /// Where the PC has been reached, most recent first. Tried in order before
  /// discovery has had a chance to find it again.
  final List<String> addresses;
  final int port;

  String get lastAddress => addresses.isEmpty ? '' : addresses.first;

  /// Moves [address] to the front, keeping a short history.
  SavedHost withAddress(String address) => SavedHost(
        hostId: hostId,
        hostName: hostName,
        fingerprint: fingerprint,
        addresses: [
          address,
          ...addresses.where((a) => a != address),
        ].take(4).toList(),
        port: port,
      );

  SavedHost withName(String name) => SavedHost(
        hostId: hostId,
        hostName: name,
        fingerprint: fingerprint,
        addresses: addresses,
        port: port,
      );

  Map<String, dynamic> toJson() => {
        'hostId': hostId,
        'hostName': hostName,
        'fp': fingerprint,
        'addresses': addresses,
        'port': port,
      };

  static SavedHost? tryParse(Map<String, dynamic> j) {
    final id = j['hostId'];
    final fp = j['fp'];
    // Hosts saved before certificate pinning have no fingerprint and so no
    // way to be told apart from an impostor; they have to pair again.
    if (id is! String || fp is! String || fp.length != 64) return null;
    final addresses = j['addresses'];
    return SavedHost(
      hostId: id,
      hostName: j['hostName'] as String? ?? 'PC',
      fingerprint: fp,
      addresses: addresses is List
          ? [
              for (final a in addresses)
                if (a is String) a,
            ]
          : const [],
      port: (j['port'] as num?)?.toInt() ?? proto.defaultControlPort,
    );
  }
}

/// How quickly a touch must lift to count as a tap.
enum TapSpeed {
  quick('Quick', Duration(milliseconds: 160)),
  normal('Normal', Duration(milliseconds: 200)),
  relaxed('Relaxed', Duration(milliseconds: 280));

  const TapSpeed(this.label, this.timeout);
  final String label;
  final Duration timeout;
}

/// App-side preferences: how the trackpad feels and behaves.
///
/// The phone owns all of these, including the ones the PC applies (the
/// acceleration curve, scroll speed and direction), so tuning happens in one
/// place and follows the phone to any PC.
class AppSettings {
  AppSettings({
    this.haptics = true,
    this.keepScreenOn = true,
    this.autoKeyboard = true,
    this.pointerStyle = 'dot',
    this.pointerSize = 0.5,
    this.pointerSpeed = 1.0,
    this.acceleration = 0.35,
    this.scrollSpeed = 1.0,
    this.naturalScrolling = true,
    this.momentum = true,
    this.tapToClick = true,
    this.tapSpeed = TapSpeed.normal,
    this.longPressDrag = true,
    this.dragLock = false,
    this.threeFingerDrag = false,
    this.palmRejection = PalmRejection.normal,
    this.threeHorizontal = HorizontalSwipe.appSwitcher,
    this.threeUp = proto.GestureAction.taskView,
    this.threeDown = proto.GestureAction.showDesktop,
    this.fourHorizontal = HorizontalSwipe.desktops,
    this.fourUp = proto.GestureAction.taskView,
    this.fourDown = proto.GestureAction.showDesktop,
    this.fourTap = proto.GestureAction.notifications,
    this.edgeSwipe = false,
    this.guideSeen = false,
  });

  bool haptics;
  bool keepScreenOn;

  /// Raise the keyboard automatically when a click lands in a text field.
  bool autoKeyboard;

  String pointerStyle;
  double pointerSize;

  // Feel.
  double pointerSpeed;
  double acceleration;
  double scrollSpeed;
  bool naturalScrolling;
  bool momentum;

  // Gestures.
  bool tapToClick;
  TapSpeed tapSpeed;
  bool longPressDrag;
  bool dragLock;
  bool threeFingerDrag;
  PalmRejection palmRejection;
  HorizontalSwipe threeHorizontal;
  proto.GestureAction? threeUp;
  proto.GestureAction? threeDown;
  HorizontalSwipe fourHorizontal;
  proto.GestureAction? fourUp;
  proto.GestureAction? fourDown;
  proto.GestureAction? fourTap;
  bool edgeSwipe;

  /// The gesture guide has been shown once.
  bool guideSeen;

  /// Copies the gesture settings onto [config].
  void applyTo(GestureConfig config) => config
    ..tapToClick = tapToClick
    ..tapTimeout = tapSpeed.timeout
    ..longPressDrag = longPressDrag
    ..dragLock = dragLock
    ..threeFingerDrag = threeFingerDrag
    ..pointerSpeed = pointerSpeed
    ..momentum = momentum
    ..palmRejection = palmRejection
    ..threeHorizontal = threeHorizontal
    ..threeUp = threeUp
    ..threeDown = threeDown
    ..fourHorizontal = fourHorizontal
    ..fourUp = fourUp
    ..fourDown = fourDown
    ..fourTap = fourTap
    ..edgeSwipe = edgeSwipe;

  /// What the PC needs to know to make the pointer feel right.
  proto.FeelSettings get feel => proto.FeelSettings(
        acceleration: acceleration,
        scrollSpeed: scrollSpeed,
        naturalScrolling: naturalScrolling,
      );

  Map<String, dynamic> toJson() => {
        'v': 2,
        'haptics': haptics,
        'keepScreenOn': keepScreenOn,
        'autoKeyboard': autoKeyboard,
        'pointerStyle': pointerStyle,
        'pointerSize': pointerSize,
        'pointerSpeed': pointerSpeed,
        'acceleration': acceleration,
        'scrollSpeed': scrollSpeed,
        'naturalScrolling': naturalScrolling,
        'momentum': momentum,
        'tapToClick': tapToClick,
        'tapSpeed': tapSpeed.name,
        'longPressDrag': longPressDrag,
        'dragLock': dragLock,
        'threeFingerDrag': threeFingerDrag,
        'palmRejection': palmRejection.name,
        'threeHorizontal': threeHorizontal.name,
        'threeUp': threeUp?.wire,
        'threeDown': threeDown?.wire,
        'fourHorizontal': fourHorizontal.name,
        'fourUp': fourUp?.wire,
        'fourDown': fourDown?.wire,
        'fourTap': fourTap?.wire,
        'edgeSwipe': edgeSwipe,
        'guideSeen': guideSeen,
      };

  static T _enum<T extends Enum>(List<T> values, Object? name, T fallback) =>
      values.where((v) => v.name == name).firstOrNull ?? fallback;

  /// A saved action, `null` for "nothing", or [fallback] when never set.
  static proto.GestureAction? _action(
    Map<String, dynamic> j,
    String key,
    proto.GestureAction? fallback,
  ) {
    if (!j.containsKey(key)) return fallback;
    final wire = j[key];
    if (wire is! String) return null;
    return proto.GestureAction.values.where((a) => a.wire == wire).firstOrNull;
  }

  static AppSettings fromJson(Map<String, dynamic> j) {
    final defaults = AppSettings();
    return AppSettings(
      haptics: j['haptics'] as bool? ?? true,
      keepScreenOn: j['keepScreenOn'] as bool? ?? true,
      autoKeyboard: j['autoKeyboard'] as bool? ?? true,
      pointerStyle: j['pointerStyle'] as String? ?? 'dot',
      pointerSize: (j['pointerSize'] as num?)?.toDouble() ?? 0.5,
      // Version 1 called this trackpadSensitivity.
      pointerSpeed: ((j['pointerSpeed'] ?? j['trackpadSensitivity']) as num?)
              ?.toDouble() ??
          1.0,
      acceleration: (j['acceleration'] as num?)?.toDouble() ?? 0.35,
      scrollSpeed: (j['scrollSpeed'] as num?)?.toDouble() ?? 1.0,
      naturalScrolling: j['naturalScrolling'] as bool? ?? true,
      momentum: j['momentum'] as bool? ?? true,
      tapToClick: j['tapToClick'] as bool? ?? true,
      tapSpeed: _enum(TapSpeed.values, j['tapSpeed'], TapSpeed.normal),
      longPressDrag: j['longPressDrag'] as bool? ?? true,
      dragLock: j['dragLock'] as bool? ?? false,
      threeFingerDrag: j['threeFingerDrag'] as bool? ?? false,
      palmRejection:
          _enum(PalmRejection.values, j['palmRejection'], PalmRejection.normal),
      threeHorizontal: _enum(HorizontalSwipe.values, j['threeHorizontal'],
          HorizontalSwipe.appSwitcher),
      threeUp: _action(j, 'threeUp', defaults.threeUp),
      threeDown: _action(j, 'threeDown', defaults.threeDown),
      fourHorizontal: _enum(HorizontalSwipe.values, j['fourHorizontal'],
          HorizontalSwipe.desktops),
      fourUp: _action(j, 'fourUp', defaults.fourUp),
      fourDown: _action(j, 'fourDown', defaults.fourDown),
      fourTap: _action(j, 'fourTap', defaults.fourTap),
      edgeSwipe: j['edgeSwipe'] as bool? ?? false,
      guideSeen: j['guideSeen'] as bool? ?? false,
    );
  }
}

/// Where bearer tokens are kept.
abstract class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Tokens encrypted under a key held by the Android Keystore.
class KeystoreSecretStore implements SecretStore {
  const KeystoreSecretStore();

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(),
  );

  @override
  Future<String?> read(String key) async {
    try {
      return await _storage.read(key: key);
    } on Object {
      return null;
    }
  }

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) async {
    try {
      await _storage.delete(key: key);
    } on Object {
      // Nothing to delete.
    }
  }
}

/// Keeps secrets in memory. Used by tests.
class MemorySecretStore implements SecretStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

/// Persists paired hosts, their tokens and settings between launches.
class Storage {
  Storage._(this._prefs, this._secrets, this._hosts, this._tokens,
      this.settings, this.deviceId);

  final SharedPreferences _prefs;
  final SecretStore _secrets;
  final Map<String, SavedHost> _hosts;
  final Map<String, String> _tokens;
  AppSettings settings;

  /// This install's id, sent when pairing so the PC replaces rather than
  /// duplicates this phone if it pairs again. Not a secret.
  final String deviceId;

  static const _hostsKey = 'mousely.hosts.v2';
  static const _legacyHostsKey = 'mousely.hosts';
  static const _settingsKey = 'mousely.settings';
  static const _lastHostKey = 'mousely.lastHost';
  static const _deviceIdKey = 'mousely.deviceId';

  static String _tokenKey(String hostId) => 'token.$hostId';

  static Future<Storage> load({SecretStore? secrets}) async {
    final prefs = await SharedPreferences.getInstance();
    final secretStore = secrets ?? const KeystoreSecretStore();

    // Version 1 kept tokens in plain preferences. They are worthless now —
    // those PCs never proved who they were — so they are wiped, not migrated.
    if (prefs.containsKey(_legacyHostsKey)) {
      await prefs.remove(_legacyHostsKey);
      await prefs.remove(_lastHostKey);
    }

    final hosts = <String, SavedHost>{};
    final tokens = <String, String>{};
    for (final raw in prefs.getStringList(_hostsKey) ?? const <String>[]) {
      try {
        final host = SavedHost.tryParse(jsonDecode(raw) as Map<String, dynamic>);
        if (host == null) continue;
        final token = await secretStore.read(_tokenKey(host.hostId));
        // A host whose token is gone (app data partially cleared) cannot
        // connect anyway; drop it so it shows up as "pair" again.
        if (token == null || token.isEmpty) continue;
        hosts[host.hostId] = host;
        tokens[host.hostId] = token;
      } on Object {
        // Skip an entry we can no longer read rather than losing them all.
      }
    }

    var settings = AppSettings();
    final rawSettings = prefs.getString(_settingsKey);
    if (rawSettings != null) {
      try {
        settings = AppSettings.fromJson(
          jsonDecode(rawSettings) as Map<String, dynamic>,
        );
      } on Object {
        settings = AppSettings();
      }
    }

    var deviceId = prefs.getString(_deviceIdKey);
    if (deviceId == null || deviceId.length < 8) {
      final random = Random.secure();
      deviceId = base64Url
          .encode(List<int>.generate(16, (_) => random.nextInt(256)))
          .replaceAll('=', '');
      await prefs.setString(_deviceIdKey, deviceId);
    }

    return Storage._(prefs, secretStore, hosts, tokens, settings, deviceId);
  }

  List<SavedHost> get hosts => _hosts.values.toList();

  SavedHost? hostById(String id) => _hosts[id];

  String? tokenFor(String hostId) => _tokens[hostId];

  /// The host to try first on launch, so a returning user lands straight on the
  /// trackpad instead of a device picker.
  SavedHost? get lastHost {
    final id = _prefs.getString(_lastHostKey);
    return id == null ? null : _hosts[id];
  }

  /// Saves [host] and, when given, the token for its next connection. The
  /// token is written first: losing the host entry costs a re-pair, but a
  /// host entry pointing at a stale token would be refused.
  Future<void> saveHost(
    SavedHost host, {
    String? token,
    bool markLast = true,
  }) async {
    if (token != null) {
      await _secrets.write(_tokenKey(host.hostId), token);
      _tokens[host.hostId] = token;
    }
    _hosts[host.hostId] = host;
    await _writeHosts();
    if (markLast) await _prefs.setString(_lastHostKey, host.hostId);
  }

  Future<void> forgetHost(String hostId) async {
    _hosts.remove(hostId);
    _tokens.remove(hostId);
    await _secrets.delete(_tokenKey(hostId));
    await _writeHosts();
    if (_prefs.getString(_lastHostKey) == hostId) {
      await _prefs.remove(_lastHostKey);
    }
  }

  Future<void> _writeHosts() => _prefs.setStringList(
        _hostsKey,
        [for (final h in _hosts.values) jsonEncode(h.toJson())],
      );

  Future<void> saveSettings() =>
      _prefs.setString(_settingsKey, jsonEncode(settings.toJson()));
}
