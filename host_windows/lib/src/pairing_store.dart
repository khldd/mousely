import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

/// What a paired phone is allowed to do. Everything is on by default; the
/// host UI can switch groups off per phone.
enum Permission {
  /// Cursor movement, buttons, scrolling and gestures.
  pointer('pointer', 'Pointer'),

  /// Typing text and pressing keys.
  keyboard('keyboard', 'Keyboard'),

  /// Slides, the on-screen pointer and media keys.
  presentation('presentation', 'Presenting'),

  /// Volume and do-not-disturb.
  system('system', 'Volume & quiet mode');

  const Permission(this.wire, this.label);
  final String wire;
  final String label;
}

/// A phone that has completed pairing and may reconnect without pairing again.
class PairedDevice {
  PairedDevice({
    required this.id,
    required this.name,
    required this.platform,
    required this.tokenHash,
    required this.pairedAt,
    this.previousTokenHash,
    this.lastSeen,
    this.lastAddress,
    Set<Permission>? permissions,
  }) : permissions = permissions ?? Permission.values.toSet();

  /// The phone's own stable id, so pairing it again replaces this record.
  final String id;
  String name;
  String platform;

  /// SHA-256 of the bearer token. The token itself is only ever held by the
  /// phone, so a copy of this file does not let anyone drive the PC.
  String tokenHash;

  /// The token issued before [tokenHash]. Kept valid until the phone proves it
  /// received the newer one, so a reply lost to bad Wi-Fi cannot lock it out.
  String? previousTokenHash;

  final DateTime pairedAt;
  DateTime? lastSeen;
  String? lastAddress;

  final Set<Permission> permissions;

  bool allows(Permission permission) => permissions.contains(permission);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'platform': platform,
        'tokenHash': tokenHash,
        if (previousTokenHash != null) 'previousTokenHash': previousTokenHash,
        'pairedAt': pairedAt.toIso8601String(),
        if (lastSeen != null) 'lastSeen': lastSeen!.toIso8601String(),
        if (lastAddress != null) 'lastAddress': lastAddress,
        'permissions': [for (final p in permissions) p.wire],
      };

  static PairedDevice fromJson(Map<String, dynamic> j) {
    final raw = j['permissions'];
    return PairedDevice(
      id: j['id'] as String,
      name: j['name'] as String? ?? 'Phone',
      platform: j['platform'] as String? ?? 'unknown',
      tokenHash: j['tokenHash'] as String,
      previousTokenHash: j['previousTokenHash'] as String?,
      pairedAt:
          DateTime.tryParse(j['pairedAt'] as String? ?? '') ?? DateTime.now(),
      lastSeen: DateTime.tryParse(j['lastSeen'] as String? ?? ''),
      lastAddress: j['lastAddress'] as String?,
      permissions: raw is List
          ? {
              for (final p in Permission.values)
                if (raw.contains(p.wire)) p,
            }
          : null,
    );
  }
}

/// Host-side settings the user can tune, persisted alongside paired devices.
class HostSettings {
  HostSettings({
    this.sensitivity = 1.7,
    this.acceleration = 0.35,
    this.scrollSpeed = 1.0,
    this.naturalScrolling = true,
    this.port = proto.defaultControlPort,
    this.startMinimised = false,
    this.paused = false,
    this.maxControllers = 1,
    this.expireAfterDays = 90,
    List<String>? enabledAdapters,
    List<String>? disabledAdapters,
    List<String>? trustedPublicNetworks,
  })  : enabledAdapters = enabledAdapters ?? [],
        disabledAdapters = disabledAdapters ?? [],
        trustedPublicNetworks = trustedPublicNetworks ?? [];

  double sensitivity;
  double acceleration;
  double scrollSpeed;
  bool naturalScrolling;
  int port;
  bool startMinimised;

  /// The master switch: while paused nothing listens and nothing is announced.
  bool paused;

  /// How many phones may be in control at once.
  int maxControllers;

  /// A phone that has not connected for this long must pair again.
  int expireAfterDays;

  /// Adapters the user switched on that would otherwise be skipped (virtual
  /// or VPN adapters), by name.
  final List<String> enabledAdapters;

  /// Adapters the user switched off, by name.
  final List<String> disabledAdapters;

  /// Networks Windows calls "Public" that the user chose to allow anyway.
  final List<String> trustedPublicNetworks;

  Map<String, dynamic> toJson() => {
        'sensitivity': sensitivity,
        'acceleration': acceleration,
        'scrollSpeed': scrollSpeed,
        'naturalScrolling': naturalScrolling,
        'port': port,
        'startMinimised': startMinimised,
        'paused': paused,
        'maxControllers': maxControllers,
        'expireAfterDays': expireAfterDays,
        'enabledAdapters': enabledAdapters,
        'disabledAdapters': disabledAdapters,
        'trustedPublicNetworks': trustedPublicNetworks,
      };

  static List<String> _strings(Object? raw) => raw is List
      ? [
          for (final e in raw)
            if (e is String) e,
        ]
      : [];

  static HostSettings fromJson(Map<String, dynamic> j) => HostSettings(
        sensitivity: (j['sensitivity'] as num?)?.toDouble() ?? 1.7,
        acceleration: (j['acceleration'] as num?)?.toDouble() ?? 0.35,
        scrollSpeed: (j['scrollSpeed'] as num?)?.toDouble() ?? 1.0,
        naturalScrolling: j['naturalScrolling'] as bool? ?? true,
        port: (j['port'] as num?)?.toInt() ?? proto.defaultControlPort,
        startMinimised: j['startMinimised'] as bool? ?? false,
        paused: j['paused'] as bool? ?? false,
        maxControllers:
            ((j['maxControllers'] as num?)?.toInt() ?? 1).clamp(1, 4),
        expireAfterDays:
            ((j['expireAfterDays'] as num?)?.toInt() ?? 90).clamp(1, 3650),
        enabledAdapters: _strings(j['enabledAdapters']),
        disabledAdapters: _strings(j['disabledAdapters']),
        trustedPublicNetworks: _strings(j['trustedPublicNetworks']),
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

  static const _format = 2;

  /// The folder this store lives in; the TLS identity and log sit beside it.
  Directory get directory => _file.parent;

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
              // Pairings made before certificate pinning existed are dropped:
              // those phones never learned which host to trust.
              if (json['format'] == _format)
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

  Future<void> _pendingSave = Future.value();

  /// Writes are queued behind one another and go through a temporary file, so
  /// two overlapping saves or a crash mid-write cannot leave a torn store.
  Future<void> save() {
    final next = _pendingSave.then((_) => _write());
    _pendingSave = next.catchError((Object _) {});
    return next;
  }

  Future<void> _write() async {
    await _file.parent.create(recursive: true);
    final temp = File('${_file.path}.tmp');
    await temp.writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'format': _format,
        'hostId': hostId,
        'devices': [for (final d in _devices) d.toJson()],
        'settings': settings.toJson(),
      }),
      flush: true,
    );
    await temp.rename(_file.path);
  }

  /// Pairs a phone, replacing any earlier pairing of the same phone. Returns
  /// the raw token, which is sent to the phone once and never stored here in
  /// the clear.
  Future<String> pairDevice({
    required String id,
    required String name,
    required String platform,
    String? address,
  }) async {
    final token = _newToken();
    final existing = _devices.where((d) => d.id == id).firstOrNull;
    _devices.removeWhere((d) => d.id == id);
    _devices.add(PairedDevice(
      id: id,
      name: name,
      platform: platform,
      tokenHash: hashToken(token),
      pairedAt: DateTime.now(),
      lastSeen: DateTime.now(),
      lastAddress: address,
      // Re-pairing should not quietly hand back permissions that were removed.
      permissions: existing?.permissions,
    ));
    await save();
    return token;
  }

  /// Returns the device a token belongs to, or null if it is not recognised
  /// or the pairing has lapsed from disuse.
  PairedDevice? deviceForToken(String token) {
    if (token.isEmpty || token.length > 128) return null;
    final hash = hashToken(token);
    PairedDevice? match;
    // No early exit: every record is compared so timing does not reveal which
    // one, if any, matched.
    for (final device in _devices) {
      final current = proto.constantTimeEquals(device.tokenHash, hash);
      final previous = device.previousTokenHash != null &&
          proto.constantTimeEquals(device.previousTokenHash!, hash);
      if (current || previous) match = device;
    }
    if (match == null || isExpired(match)) return null;
    return match;
  }

  bool isExpired(PairedDevice device) {
    final last = device.lastSeen ?? device.pairedAt;
    return DateTime.now().difference(last).inDays >= settings.expireAfterDays;
  }

  /// Issues the token for this phone's next connection.
  ///
  /// [presented] is what the phone just used. It stays valid as the fallback
  /// until the phone comes back with the new token, which proves it arrived.
  Future<String> rotateToken(
    PairedDevice device, {
    required String presented,
    String? address,
  }) async {
    final token = _newToken();
    device
      ..previousTokenHash = hashToken(presented)
      ..tokenHash = hashToken(token)
      ..lastSeen = DateTime.now()
      ..lastAddress = address ?? device.lastAddress;
    await save();
    return token;
  }

  Future<void> setPermission(
    PairedDevice device,
    Permission permission, {
    required bool allowed,
  }) async {
    allowed
        ? device.permissions.add(permission)
        : device.permissions.remove(permission);
    await save();
  }

  Future<void> forget(String deviceId) async {
    _devices.removeWhere((d) => d.id == deviceId);
    await save();
  }

  Future<void> forgetAll() async {
    _devices.clear();
    await save();
  }

  /// Drops pairings that have lapsed, so the list shows what can still connect.
  Future<void> pruneExpired() async {
    final before = _devices.length;
    _devices.removeWhere(isExpired);
    if (_devices.length != before) await save();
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
}
