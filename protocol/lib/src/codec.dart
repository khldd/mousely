import 'dart:convert';
import 'dart:typed_data';

import 'enums.dart';
import 'messages.dart';

/// Encodes and decodes frames on the WebSocket control channel.
///
/// Almost everything is JSON text: readable, easy to inspect, and rare enough
/// that size does not matter. The exception is the one message sent on every
/// display frame while a finger moves — motion — which goes as a fixed
/// seven-byte binary frame with no parsing and no allocation on the hot path.
abstract final class Codec {
  /// Binary motion frame tags.
  static const int motionMove = 1;
  static const int motionScroll = 2;

  /// Motion travels in 1/16ths of a unit, enough for sub-pixel precision.
  static const double _motionScale = 16;
  static const int motionFrameLength = 7;

  /// Encodes a move or scroll as `[tag, dx:i16, dy:i16, dt:u16]`, little
  /// endian, with dt in tenths of a millisecond (0 meaning unknown). Writes
  /// into [into] when given so a sender can reuse one buffer for every frame.
  static Uint8List encodeMotion(
    int tag,
    double dx,
    double dy,
    Duration? interval, {
    Uint8List? into,
  }) {
    final bytes = into ?? Uint8List(motionFrameLength);
    final view = ByteData.sublistView(bytes);
    view
      ..setUint8(0, tag)
      ..setInt16(1, _fixed(dx), Endian.little)
      ..setInt16(3, _fixed(dy), Endian.little)
      ..setUint16(
        5,
        interval == null
            ? 0
            : (interval.inMicroseconds / 100).round().clamp(1, 0xFFFF),
        Endian.little,
      );
    return bytes;
  }

  static int _fixed(double v) =>
      v.isFinite ? (v * _motionScale).round().clamp(-32768, 32767) : 0;

  /// Largest distance one binary frame can carry; senders split anything
  /// bigger across several frames.
  static const double maxMotionPerFrame = 32767 / _motionScale;

  /// Decodes a binary frame from the phone.
  /// Binary gamepad frame tag and length:
  /// `[3, buttons:u16, lt:u8, rt:u8, lx:i16, ly:i16, rx:i16, ry:i16]`.
  static const int gamepadTag = 3;
  static const int gamepadFrameLength = 13;

  static Uint8List encodeGamepad(GamepadState s) {
    final bytes = Uint8List(gamepadFrameLength);
    ByteData.sublistView(bytes)
      ..setUint8(0, gamepadTag)
      ..setUint16(1, s.buttons & 0xFFFF, Endian.little)
      ..setUint8(3, s.leftTrigger.clamp(0, 255))
      ..setUint8(4, s.rightTrigger.clamp(0, 255))
      ..setInt16(5, s.leftX.clamp(-32768, 32767), Endian.little)
      ..setInt16(7, s.leftY.clamp(-32768, 32767), Endian.little)
      ..setInt16(9, s.rightX.clamp(-32768, 32767), Endian.little)
      ..setInt16(11, s.rightY.clamp(-32768, 32767), Endian.little);
    return bytes;
  }

  /// Decodes a binary frame from the phone: motion or gamepad.
  static ClientMessage decodeClientBinary(List<int> raw) {
    if (raw.isEmpty) throw ProtocolError('empty binary frame');
    final bytes = raw is Uint8List ? raw : Uint8List.fromList(raw);
    final view = ByteData.sublistView(bytes);
    final tag = view.getUint8(0);

    if (tag == gamepadTag) {
      if (raw.length != gamepadFrameLength) {
        throw ProtocolError('gamepad frame has the wrong length');
      }
      return GamepadState(
        buttons: view.getUint16(1, Endian.little),
        leftTrigger: view.getUint8(3),
        rightTrigger: view.getUint8(4),
        leftX: view.getInt16(5, Endian.little),
        leftY: view.getInt16(7, Endian.little),
        rightX: view.getInt16(9, Endian.little),
        rightY: view.getInt16(11, Endian.little),
      );
    }

    if (raw.length != motionFrameLength) {
      throw ProtocolError('binary frame has the wrong length');
    }
    final dx = view.getInt16(1, Endian.little) / _motionScale;
    final dy = view.getInt16(3, Endian.little) / _motionScale;
    final tenths = view.getUint16(5, Endian.little);
    final interval = tenths == 0 ? null : Duration(microseconds: tenths * 100);
    return switch (tag) {
      motionMove => MouseMove(dx, dy, interval: interval),
      motionScroll => ScrollCommand(dx, dy, interval: interval),
      _ => throw ProtocolError('unknown binary frame'),
    };
  }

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
      throw ProtocolError(
        'frame must be a JSON object, got ${decoded.runtimeType}',
      );
    }
    return decoded;
  }
}
