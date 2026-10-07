import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// A host this phone has paired with before.
class SavedHost {
  const SavedHost({
    required this.hostId,
    required this.hostName,
    required this.token,
    required this.lastAddress,
    required this.port,
  });

  final String hostId;
  final String hostName;

  /// The bearer token issued at pairing. Presenting it skips the PIN.
  final String token;

  /// Where the host was last reached, used to reconnect before discovery has
  /// had a chance to find it again.
  final String lastAddress;
  final int port;

  SavedHost copyWith({String? hostName, String? lastAddress, int? port}) =>
      SavedHost(
        hostId: hostId,
        hostName: hostName ?? this.hostName,
        token: token,
        lastAddress: lastAddress ?? this.lastAddress,
        port: port ?? this.port,
      );

  Map<String, dynamic> toJson() => {
        'hostId': hostId,
        'hostName': hostName,
        'token': token,
        'lastAddress': lastAddress,
        'port': port,
      };

  static SavedHost fromJson(Map<String, dynamic> j) => SavedHost(
        hostId: j['hostId'] as String,
        hostName: j['hostName'] as String? ?? 'PC',
        token: j['token'] as String,
        lastAddress: j['lastAddress'] as String? ?? '',
        port: (j['port'] as num?)?.toInt() ?? 47655,
      );
}

/// App-side preferences that shape how the trackpad feels.
class AppSettings {
  AppSettings({
    this.haptics = true,
    this.keepScreenOn = true,
    this.trackpadSensitivity = 1.0,
    this.invertScroll = false,
    this.tapToClick = true,
    this.autoKeyboard = true,
    this.pointerStyle = 'dot',
    this.pointerSize = 0.5,
  });

  bool haptics;
  bool keepScreenOn;
  double trackpadSensitivity;
  bool invertScroll;
  bool tapToClick;

  /// Raise the keyboard automatically when a click lands in a text field.
  bool autoKeyboard;

  String pointerStyle;
  double pointerSize;

  Map<String, dynamic> toJson() => {
        'haptics': haptics,
        'keepScreenOn': keepScreenOn,
        'trackpadSensitivity': trackpadSensitivity,
        'invertScroll': invertScroll,
        'tapToClick': tapToClick,
        'autoKeyboard': autoKeyboard,
        'pointerStyle': pointerStyle,
        'pointerSize': pointerSize,
      };

  static AppSettings fromJson(Map<String, dynamic> j) => AppSettings(
        haptics: j['haptics'] as bool? ?? true,
        keepScreenOn: j['keepScreenOn'] as bool? ?? true,
        trackpadSensitivity:
            (j['trackpadSensitivity'] as num?)?.toDouble() ?? 1.0,
        invertScroll: j['invertScroll'] as bool? ?? false,
        tapToClick: j['tapToClick'] as bool? ?? true,
        autoKeyboard: j['autoKeyboard'] as bool? ?? true,
        pointerStyle: j['pointerStyle'] as String? ?? 'dot',
        pointerSize: (j['pointerSize'] as num?)?.toDouble() ?? 0.5,
      );
}

/// Persists paired hosts and settings between launches.
class Storage {
  Storage._(this._prefs, this._hosts, this.settings);

  final SharedPreferences _prefs;
  final Map<String, SavedHost> _hosts;
  AppSettings settings;

  static const _hostsKey = 'mousely.hosts';
  static const _settingsKey = 'mousely.settings';
  static const _lastHostKey = 'mousely.lastHost';

  static Future<Storage> load() async {
    final prefs = await SharedPreferences.getInstance();

    final hosts = <String, SavedHost>{};
    for (final raw in prefs.getStringList(_hostsKey) ?? const <String>[]) {
      try {
        final host = SavedHost.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
        hosts[host.hostId] = host;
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

    return Storage._(prefs, hosts, settings);
  }

  List<SavedHost> get hosts => _hosts.values.toList();

  SavedHost? hostById(String id) => _hosts[id];

  /// The host to try first on launch, so a returning user lands straight on the
  /// trackpad instead of a device picker.
  SavedHost? get lastHost {
    final id = _prefs.getString(_lastHostKey);
    return id == null ? null : _hosts[id];
  }

  Future<void> saveHost(SavedHost host, {bool markLast = true}) async {
    _hosts[host.hostId] = host;
    await _prefs.setStringList(
      _hostsKey,
      [for (final h in _hosts.values) jsonEncode(h.toJson())],
    );
    if (markLast) await _prefs.setString(_lastHostKey, host.hostId);
  }

  Future<void> forgetHost(String hostId) async {
    _hosts.remove(hostId);
    await _prefs.setStringList(
      _hostsKey,
      [for (final h in _hosts.values) jsonEncode(h.toJson())],
    );
    if (_prefs.getString(_lastHostKey) == hostId) {
      await _prefs.remove(_lastHostKey);
    }
  }

  Future<void> saveSettings() =>
      _prefs.setString(_settingsKey, jsonEncode(settings.toJson()));
}
