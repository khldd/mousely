import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// A phone that has completed pairing and may reconnect without a PIN.
class PairedDevice {
  PairedDevice({
    required this.id,
    required this.name,
    required this.platform,
    required this.tokenHash,
    required this.pairedAt,
    this.lastSeen,
  });

  final String id;
  final String name;
  final String platform;

  /// SHA-256 of the bearer token. The token itself is only ever held by the
  /// phone, so a copy of this file does not let anyone drive the PC.
  final String tokenHash;

  final DateTime pairedAt;
  DateTime? lastSeen;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'platform': platform,
        'tokenHash': tokenHash,
        'pairedAt': pairedAt.toIso8601String(),
        if (lastSeen != null) 'lastSeen': lastSeen!.toIso8601String(),
      };

  static PairedDevice fromJson(Map<String, dynamic> j) => PairedDevice(
        id: j['id'] as String,
        name: j['name'] as String? ?? 'Phone',
        platform: j['platform'] as String? ?? 'unknown',
        tokenHash: j['tokenHash'] as String,
        pairedAt: DateTime.tryParse(j['pairedAt'] as String? ?? '') ??
            DateTime.now(),
        lastSeen: DateTime.tryParse(j['lastSeen'] as String? ?? ''),
      );
}

/// Host-side settings the user can tune, persisted alongside paired devices.
class HostSettings {
  HostSettings({
    this.sensitivity = 1.7,
    this.acceleration = 0.35,
    this.scrollSpeed = 1.0,
    this.naturalScrolling = true,
    this.port = 47655,
    this.startMinimised = false,
  });

  double sensitivity;
  double acceleration;
  double scrollSpeed;
  bool naturalScrolling;
  int port;
  bool startMinimised;

  Map<String, dynamic> toJson() => {
        'sensitivity': sensitivity,
        'acceleration': acceleration,
        'scrollSpeed': scrollSpeed,
        'naturalScrolling': naturalScrolling,
        'port': port,
        'startMinimised': startMinimised,
      };

  static HostSettings fromJson(Map<String, dynamic> j) => HostSettings(
        sensitivity: (j['sensitivity'] as num?)?.toDouble() ?? 1.7,
        acceleration: (j['acceleration'] as num?)?.toDouble() ?? 0.35,
        scrollSpeed: (j['scrollSpeed'] as num?)?.toDouble() ?? 1.0,
        naturalScrolling: j['naturalScrolling'] as bool? ?? true,
        port: (j['port'] as num?)?.toInt() ?? 47655,
        startMinimised: j['startMinimised'] as bool? ?? false,
      );
}

/// Persists the host's identity, its paired phones and its settings.
class PairingStore {
  PairingStore._(this._file, this.hostId, this._devices, this.settings);

  final File _file;

  /// Stable identity for this installation, so a phone recognises the same PC
  /// even after its IP address changes.
  final String hostId;

  final List<PairedDevice> _devices;
  HostSettings settings;

  List<PairedDevice> get devices => List.unmodifiable(_devices);

  static final _random = Random.secure();

  /// Loads from the per-user application data directory.
  ///
  /// Resolved from the environment rather than through `path_provider`, which
  /// is a plugin — and any plugin would make the whole host require Developer
  /// Mode to build.
  static Future<PairingStore> load() {
    final appData = Platform.environment['APPDATA'] ??
        Platform.environment['USERPROFILE'] ??
        Directory.current.path;
    final separator = Platform.pathSeparator;
    return loadFrom(File('$appData${separator}Mousely${separator}host.json'));
  }

  /// Loads from an explicit path. Used by tests, which cannot reach the
  /// platform channel that resolves the application support directory.
  static Future<PairingStore> loadFrom(File file) async {
    if (await file.exists()) {
      try {
        final json = jsonDecode(await file.readAsString());
        if (json is Map<String, dynamic>) {
          return PairingStore._(
            file,
            json['hostId'] as String? ?? _newId(),
            [
              for (final d in (json['devices'] as List? ?? []))
                if (d is Map<String, dynamic>) PairedDevice.fromJson(d),
            ],
            HostSettings.fromJson(
              (json['settings'] as Map<String, dynamic>?) ?? const {},
            ),
          );
        }
      } on Object {
        // A corrupt store should cost the user their pairings, not the ability
        // to start the app. Fall through and begin fresh.
      }
    }

    final store = PairingStore._(file, _newId(), [], HostSettings());
    await store.save();
    return store;
  }

  Future<void> save() async {
    await _file.parent.create(recursive: true);
    await _file.writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'hostId': hostId,
        'devices': [for (final d in _devices) d.toJson()],
        'settings': settings.toJson(),
      }),
    );
  }

  /// Issues a fresh token for [name], replacing any previous pairing for the
  /// same device id. Returns the raw token, which is sent to the phone once and
  /// never stored here in the clear.
  Future<String> pairDevice({
    required String id,
    required String name,
    required String platform,
  }) async {
    final token = _newToken();
    _devices.removeWhere((d) => d.id == id);
    _devices.add(PairedDevice(
      id: id,
      name: name,
      platform: platform,
      tokenHash: hashToken(token),
      pairedAt: DateTime.now(),
      lastSeen: DateTime.now(),
    ));
    await save();
    return token;
  }

  /// Returns the device a token belongs to, or null if it is not recognised.
  PairedDevice? deviceForToken(String token) {
    final hash = hashToken(token);
    for (final device in _devices) {
      if (_constantTimeEquals(device.tokenHash, hash)) return device;
    }
    return null;
  }

  Future<void> forget(String deviceId) async {
    _devices.removeWhere((d) => d.id == deviceId);
    await save();
  }

  Future<void> forgetAll() async {
    _devices.clear();
    await save();
  }

  Future<void> touch(PairedDevice device) async {
    device.lastSeen = DateTime.now();
    await save();
  }

  static String hashToken(String token) =>
      sha256.convert(utf8.encode(token)).toString();

  static String _newToken() {
    final bytes = List<int>.generate(32, (_) => _random.nextInt(256));
    return base64Url.encode(bytes);
  }

  static String _newId() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    return base64Url.encode(bytes);
  }

  /// Compares digests without short-circuiting on the first differing byte.
  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}
