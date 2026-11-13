import 'dart:typed_data';

import 'package:mousely_protocol/mousely_protocol.dart';
import 'package:test/test.dart';

/// Round-trips every frame through the codec. A phone built against one
/// version of this package must stay readable by a host built against
/// another, so these tests pin the wire shape, not just the Dart types.
void main() {
  group('client frames round-trip', () {
    final samples = <ClientMessage>[
      const Hello(deviceName: 'Pixel 8', platform: 'android', deviceId: 'd1'),
      const PairRequest(
        pin: '481920',
        deviceName: 'Pixel 8',
        platform: 'android',
        deviceId: 'd1',
      ),
      const PairRequest(
        secret: 's3cret',
        deviceName: 'Pixel 8',
        platform: 'android',
        deviceId: 'd1',
      ),
      const MouseMove(12.5, -3.25),
      const MouseMove(1, 2, interval: Duration(microseconds: 8300)),
      const ScrollCommand(0, 4, interval: Duration(milliseconds: 16)),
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
      const PointerCommand(
        visible: true,
        style: PointerStyle.spotlight,
        size: 0.8,
      ),
      const DndCommand(enabled: true),
      const TypeText('hello wörld 👋'),
      const KeyPress(SpecialKey.f5),
      const Ping(7),
      const GestureCommand(GestureAction.taskView),
      const GestureCommand(GestureAction.switcherNext),
      const ZoomCommand(-1.5),
      const GamepadState(
        buttons: GamepadState.a,
        leftX: -32768,
        rightTrigger: 255,
      ),
      const RemoteCommand(RemoteAction.jumpForward),
      const ClaudeCommand(
        ClaudeAction.prompt,
        windowId: '42',
        text: 'run the tests',
      ),
      const ClaudeCommand(ClaudeAction.approve),
      const FeelSettings(
        acceleration: 0.5,
        scrollSpeed: 1.2,
        naturalScrolling: false,
      ),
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
      const Welcome(
        token: 'tok',
        hostId: 'h1',
        hostName: 'DESKTOP-1',
        hostVersion: '1.0.0',
      ),
      const PairPending(),
      const PairFailed(PairFailure.closed),
      const PairFailed(PairFailure.wrongPin, attemptsLeft: 2),
      const HostState(
        volume: 0.35,
        muted: false,
        dndEnabled: true,
        pointerVisible: false,
      ),
      const KeyboardHint(textFieldFocused: true),
      const KeyboardHint(textFieldFocused: false),
      const Pong(7),
      const HostError('nope'),
      const ClaudeWindows([
        ClaudeWindowInfo(
          id: '1',
          kind: ClaudeKind.code,
          title: 'Fix tests',
          active: true,
        ),
        ClaudeWindowInfo(id: '2', kind: ClaudeKind.desktop, title: 'Claude'),
      ]),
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
      expect(
        () => Codec.decodeClient('not json'),
        throwsA(isA<ProtocolError>()),
      );
    });

    test('JSON that is not an object', () {
      expect(
        () => Codec.decodeClient('[1,2,3]'),
        throwsA(isA<ProtocolError>()),
      );
    });

    test('missing type tag', () {
      expect(
        () => Codec.decodeClient('{"x":1}'),
        throwsA(isA<ProtocolError>()),
      );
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

  group('mistyped fields are protocol errors, never stray exceptions', () {
    for (final frame in [
      '{"t":"hello","name":5}',
      '{"t":"mv","x":"1"}',
      '{"t":"clk","b":"l","n":1e999}',
      '{"t":"ping","n":"x"}',
      '{"t":"txt","s":[1]}',
      '{"t":"btn","b":"l","d":"yes"}',
      '{"t":7}',
    ]) {
      test(frame, () {
        expect(() => Codec.decodeClient(frame), throwsA(isA<ProtocolError>()));
      });
    }

    test('an oversized frame is refused before parsing', () {
      final big = '{"t":"txt","s":"${'a' * Codec.maxFrameLength}"}';
      expect(() => Codec.decodeClient(big), throwsA(isA<ProtocolError>()));
    });
  });

  group('binary motion frames', () {
    test('are seven bytes and round-trip with sub-pixel precision', () {
      final bytes = Codec.encodeMotion(
        Codec.motionMove,
        12.3125,
        -3.0625,
        const Duration(microseconds: 8300),
      );
      expect(bytes, hasLength(7));
      final m = Codec.decodeClientBinary(bytes) as MouseMove;
      expect(m.dx, 12.3125);
      expect(m.dy, -3.0625);
      expect(m.interval, const Duration(microseconds: 8300));
    });

    test('carry scroll too', () {
      final m = Codec.decodeClientBinary(
        Codec.encodeMotion(Codec.motionScroll, 0, -40, null),
      );
      expect(m, isA<ScrollCommand>());
      expect((m as ScrollCommand).dy, -40);
      expect(m.interval, isNull);
    });

    test('clamp instead of wrapping around', () {
      final m =
          Codec.decodeClientBinary(
                Codec.encodeMotion(Codec.motionMove, 1e9, double.nan, null),
              )
              as MouseMove;
      expect(m.dx, closeTo(Codec.maxMotionPerFrame, 0.01));
      expect(m.dy, 0);
    });

    test('reuse a caller-supplied buffer', () {
      final buffer = Uint8List(Codec.motionFrameLength);
      final a = Codec.encodeMotion(Codec.motionMove, 1, 1, null, into: buffer);
      expect(identical(a, buffer), isTrue);
    });

    test('reject the wrong length or tag', () {
      expect(
        () => Codec.decodeClientBinary([1, 2, 3]),
        throwsA(isA<ProtocolError>()),
      );
      expect(
        () => Codec.decodeClientBinary([9, 0, 0, 0, 0, 0, 0]),
        throwsA(isA<ProtocolError>()),
      );
    });
  });

  group('binary gamepad frames', () {
    test('round-trip every field, including the extremes', () {
      const state = GamepadState(
        buttons: GamepadState.a | GamepadState.dpadLeft | GamepadState.guide,
        leftTrigger: 255,
        rightTrigger: 7,
        leftX: -32768,
        leftY: 32767,
        rightX: 1,
        rightY: -1,
      );
      final bytes = Codec.encodeGamepad(state);
      expect(bytes, hasLength(Codec.gamepadFrameLength));
      expect(Codec.decodeClientBinary(bytes), state);
    });

    test('reject the wrong length', () {
      expect(
        () => Codec.decodeClientBinary([3, 0, 0]),
        throwsA(isA<ProtocolError>()),
      );
    });

    test('JSON values are clamped into range', () {
      final s =
          Codec.decodeClient('{"t":"pad","b":999999,"lt":-4,"lx":99999999}')
              as GamepadState;
      expect(s.buttons, 0xFFFF);
      expect(s.leftTrigger, 0);
      expect(s.leftX, 32767);
    });
  });

  group('discovery beacon', () {
    test('round-trips, taking the address from the packet source', () {
      final payload = HostBeacon.encodePayload(
        hostId: 'id-1',
        port: defaultControlPort,
        protocol: protocolVersion,
        hostName: 'DESKTOP-1',
        pairingOpen: true,
      );
      final decoded = HostBeacon.tryDecode(
        payload.codeUnits,
        sourceAddress: '192.168.1.20',
      )!;
      expect(decoded.hostName, 'DESKTOP-1');
      expect(decoded.address, '192.168.1.20');
      expect(decoded.port, defaultControlPort);
      expect(decoded.pairingOpen, isTrue);
    });

    test('says nothing about the PC unless pairing is open', () {
      final payload = HostBeacon.encodePayload(
        hostId: 'id-1',
        port: defaultControlPort,
        protocol: protocolVersion,
        hostName: 'DESKTOP-1',
      );
      expect(payload, isNot(contains('DESKTOP-1')));
      final decoded = HostBeacon.tryDecode(
        payload.codeUnits,
        sourceAddress: '10.0.0.2',
      )!;
      expect(decoded.hostName, isNull);
      expect(decoded.pairingOpen, isFalse);
    });

    test('a payload cannot name a different address', () {
      const forged =
          '{"m":"MOUSELY/2","id":"id-1","port":47655,"v":2,"ip":"6.6.6.6"}';
      final decoded = HostBeacon.tryDecode(
        forged.codeUnits,
        sourceAddress: '10.0.0.9',
      )!;
      expect(decoded.address, '10.0.0.9');
    });

    test('ignores foreign and malformed traffic', () {
      HostBeacon? d(String s) =>
          HostBeacon.tryDecode(s.codeUnits, sourceAddress: '10.0.0.2');
      expect(d('hello'), isNull);
      expect(d('{"m":"OTHER/1"}'), isNull);
      expect(d('{"m":"MOUSELY/2"}'), isNull);
      expect(d('{"m":"MOUSELY/2","id":5,"port":1,"v":2}'), isNull);
      expect(d('{"m":"MOUSELY/2","id":"a","port":"x","v":2}'), isNull);
      expect(d('{"m":"MOUSELY/2","id":"a","port":99999,"v":2}'), isNull);
      expect(d('{"m":"MOUSELY/1","id":"a","port":47655,"v":1}'), isNull);
    });
  });

  group('pairing invite', () {
    final fp = 'ab' * 32;
    final invite = PairingInvite(
      hostId: 'id-1',
      hostName: 'DESKTOP & 1',
      addresses: const ['192.168.1.20', '10.0.0.4'],
      port: 47655,
      fingerprint: fp,
      secret: 'Zm9vYmFyYmF6cXV4MTIzNA',
    );

    test('round-trips through its QR text', () {
      final decoded = PairingInvite.tryParse(invite.encode())!;
      expect(decoded.hostId, 'id-1');
      expect(decoded.hostName, 'DESKTOP & 1');
      expect(decoded.addresses, ['192.168.1.20', '10.0.0.4']);
      expect(decoded.port, 47655);
      expect(decoded.fingerprint, fp);
      expect(decoded.secret, invite.secret);
    });

    test('rejects unrelated or damaged QR codes', () {
      expect(PairingInvite.tryParse('https://example.com'), isNull);
      expect(PairingInvite.tryParse('mousely://pair?v=2'), isNull);
      expect(
        PairingInvite.tryParse(invite.encode().replaceFirst(fp, 'abcd')),
        isNull,
      );
      expect(
        PairingInvite.tryParse(
          invite.encode().replaceFirst('192.168.1.20%2C10.0.0.4', 'evil.com'),
        ),
        isNull,
      );
    });
  });

  group('typed pairing code', () {
    final fp = 'cd' * 32;
    final other = 'ef' * 32;

    test('is ten digits and verifies against the right certificate', () {
      final code = PairingCode.compose('481920', fp);
      expect(code, matches(RegExp(r'^\d{10}$')));
      expect(PairingCode.verify(code, fp), '481920');
      expect(
        PairingCode.verify('${code.substring(0, 5)} ${code.substring(5)}', fp),
        '481920',
      );
    });

    test('fails against an impostor certificate', () {
      // Different certificates must not share check digits for most PINs.
      var collisions = 0;
      for (var i = 0; i < 2000; i++) {
        final pin = i.toString().padLeft(6, '0');
        if (PairingCode.verify(PairingCode.compose(pin, fp), other) != null) {
          collisions++;
        }
      }
      expect(collisions, lessThan(5));
    });

    test('rejects the wrong length', () {
      expect(PairingCode.verify('123456', fp), isNull);
      expect(PairingCode.verify('', fp), isNull);
    });
  });
}
