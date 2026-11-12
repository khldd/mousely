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
      _guard(() => ClientMessage.fromJson(_asMap(raw)));

  /// Parses a frame sent by the PC.
  static HostMessage decodeHost(String raw) =>
      _guard(() => HostMessage.fromJson(_asMap(raw)));

  /// Frames longer than this are refused before they are parsed. The largest
  /// legitimate frame is a block of typed text, far below this.
  static const int maxFrameLength = 16 * 1024;

  /// Turns *every* decoding failure into a [ProtocolError]. A field of the
  /// wrong type raises a `TypeError` and an out-of-range number an
  /// `UnsupportedError`; left alone, either would escape the socket handler
  /// of whoever received the frame.
  static T _guard<T>(T Function() decode) {
    try {
      return decode();
    } on ProtocolError {
      rethrow;
    } on Object {
      throw ProtocolError('frame has a missing or mistyped field');
    }
  }

  static Map<String, dynamic> _asMap(String raw) {
    if (raw.length > maxFrameLength) {
      throw ProtocolError('frame is too large');
    }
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
