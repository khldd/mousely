import 'package:mousely_protocol/mousely_protocol.dart';
import 'package:test/test.dart';

/// Round-trips every frame through the codec. A phone built against one
/// version of this package must stay readable by a host built against
/// another, so these tests pin the wire shape, not just the Dart types.
void main() {
  group('client frames round-trip', () {
    final samples = <ClientMessage>[
      const Hello(deviceName: 'Pixel 8', platform: 'android', token: 'abc123'),
      const Hello(deviceName: 'Pixel 8', platform: 'android'),
      const PairRequest(pin: '481920', deviceName: 'Pixel 8', platform: 'android'),
      const MouseMove(12.5, -3.25),
      const MouseButtonEvent(MouseButton.left, pressed: true),
      const MouseButtonEvent(MouseButton.right, pressed: false),
      const MouseClick(MouseButton.middle),
      const MouseClick(MouseButton.left, count: 2),
      const ScrollCommand(0, -40),
      const SlideCommand(SlideAction.next),
      const SlideCommand(SlideAction.blackScreen),
      const VolumeCommand(VolumeAction.up),
      const VolumeCommand(VolumeAction.set, level: 0.42),
      const MediaCommand(MediaAction.playPause),
      const PointerCommand(visible: true, style: PointerStyle.spotlight, size: 0.8),
      const DndCommand(enabled: true),
      const TypeText('hello wörld 👋'),
      const KeyPress(SpecialKey.f5),
      const Ping(7),
    ];

    for (final m in samples) {
      test('${m.runtimeType} ${m.toJson()}', () {
        final decoded = Codec.decodeClient(Codec.encodeClient(m));
        expect(decoded.runtimeType, m.runtimeType);
        expect(decoded.toJson(), m.toJson());
      });
    }
  });

  group('host frames round-trip', () {
    final samples = <HostMessage>[
      const Welcome(token: 'tok', hostName: 'DESKTOP-1', hostVersion: '1.0.0'),
      const PairRequired(),
      const PairFailed(PairFailure.wrongPin, attemptsLeft: 2),
      const HostState(volume: 0.35, muted: false, dndEnabled: true, pointerVisible: false),
      const KeyboardHint(textFieldFocused: true),
      const KeyboardHint(textFieldFocused: false),
      const Pong(7),
      const HostError('nope'),
    ];

    for (final m in samples) {
      test('${m.runtimeType} ${m.toJson()}', () {
        final decoded = Codec.decodeHost(Codec.encodeHost(m));
        expect(decoded.runtimeType, m.runtimeType);
        expect(decoded.toJson(), m.toJson());
      });
    }
  });

  group('malformed input is rejected, not crashed on', () {
    test('non-JSON', () {
      expect(() => Codec.decodeClient('not json'), throwsA(isA<ProtocolError>()));
    });

    test('JSON that is not an object', () {
      expect(() => Codec.decodeClient('[1,2,3]'), throwsA(isA<ProtocolError>()));
    });

    test('missing type tag', () {
      expect(() => Codec.decodeClient('{"x":1}'), throwsA(isA<ProtocolError>()));
    });

    test('unknown type tag', () {
      expect(
        () => Codec.decodeClient('{"t":"nope"}'),
        throwsA(isA<ProtocolError>()),
      );
    });

    test('unknown enum value', () {
      expect(
        () => Codec.decodeClient('{"t":"sld","a":"sideways"}'),
        throwsA(isA<ProtocolError>()),
      );
    });
  });

  group('discovery beacon', () {
    test('round-trips', () {
      const beacon = HostBeacon(
        hostName: 'DESKTOP-1',
        hostId: 'id-1',
        address: '192.168.1.20',
        port: defaultControlPort,
        version: '1.0.0',
      );
      final decoded = HostBeacon.tryDecode(beacon.encode().codeUnits)!;
      expect(decoded.hostName, 'DESKTOP-1');
      expect(decoded.address, '192.168.1.20');
      expect(decoded.port, defaultControlPort);
      expect(decoded.controlUri.toString(), 'ws://192.168.1.20:$defaultControlPort/ws');
    });

    test('ignores foreign broadcast traffic', () {
      expect(HostBeacon.tryDecode('hello'.codeUnits), isNull);
      expect(HostBeacon.tryDecode('{"m":"OTHER/1"}'.codeUnits), isNull);
      expect(HostBeacon.tryDecode('{"m":"MOUSELY/1"}'.codeUnits), isNull);
    });
  });
}
