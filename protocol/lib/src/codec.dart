import 'dart:convert';

import 'enums.dart';
import 'messages.dart';

/// Encodes and decodes frames on the WebSocket control channel.
///
/// Frames are JSON text. At 120 Hz a [MouseMove] is roughly 30 bytes, so the
/// readability of JSON costs us very little on a LAN and makes the protocol
/// trivial to inspect with any WebSocket tool while debugging.
abstract final class Codec {
  static String encodeClient(ClientMessage m) => jsonEncode(m.toJson());

  static String encodeHost(HostMessage m) => jsonEncode(m.toJson());

  /// Parses a frame sent by the phone. Throws [ProtocolError] on anything
  /// malformed so the host can close that connection deliberately.
  static ClientMessage decodeClient(String raw) =>
      ClientMessage.fromJson(_asMap(raw));

  /// Parses a frame sent by the PC.
  static HostMessage decodeHost(String raw) => HostMessage.fromJson(_asMap(raw));

  static Map<String, dynamic> _asMap(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException catch (e) {
      throw ProtocolError('frame is not valid JSON: ${e.message}');
    }
    if (decoded is! Map<String, dynamic>) {
      throw ProtocolError('frame must be a JSON object, got ${decoded.runtimeType}');
    }
    return decoded;
  }
}
