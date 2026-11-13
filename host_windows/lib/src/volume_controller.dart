import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

/// Reads and writes the system master volume through the Core Audio API.
///
/// The media keys alone can only nudge the volume in fixed steps and cannot
/// report the current level, which would leave the slider on the phone guessing.
/// Talking to the default audio endpoint directly gives us an exact level to
/// display and an exact level to set.
///
/// `package:win32` does not ship bindings for `IAudioEndpointVolume`, so that
/// one interface is called through its vtable by hand. The layout has been
/// stable since Windows Vista. Every entry point is defensive: if any step
/// fails the controller reports itself unavailable and the server falls back to
/// media keys, so volume control degrades rather than breaks.
class VolumeController {
  VolumeController._(this._endpointVolume);

  /// Raw `IAudioEndpointVolume*`.
  final Pointer<IntPtr> _endpointVolume;

  bool _disposed = false;

  // Vtable slots on IAudioEndpointVolume, after the three IUnknown entries.
  static const _slotSetMasterVolumeLevelScalar = 7;
  static const _slotGetMasterVolumeLevelScalar = 9;
  static const _slotSetMute = 14;
  static const _slotGetMute = 15;

  // Vtable slot for IMMDevice::Activate, after the three IUnknown entries.
  static const _slotActivate = 3;

  static const _clsidMMDeviceEnumerator =
      '{BCDE0395-E52F-467C-8E3D-C4579291692E}';
  static const _iidAudioEndpointVolume =
      '{5CDF2C82-841E-4546-9722-0CF74078229A}';

  /// Attempts to bind to the default playback device. Returns null when Core
  /// Audio is unavailable — for example on a machine with no output device.
  static VolumeController? tryCreate() {
    try {
      CoInitializeEx(COINIT_APARTMENTTHREADED);

      final enumerator = using((arena) {
        final clsid = arena<GUID>()..ref.setGUID(_clsidMMDeviceEnumerator);
        return CoCreateInstance<IMMDeviceEnumerator>(clsid, null, CLSCTX_ALL);
      });

      final device = enumerator.getDefaultAudioEndpoint(eRender, eConsole);
      if (device == null) {
        enumerator.release();
        return null;
      }

      final endpoint = using((arena) {
        final iid = arena<GUID>()..ref.setGUID(_iidAudioEndpointVolume);
        final out = arena<Pointer<IntPtr>>();

        final devicePtr = device.ptr.cast<IntPtr>();
        final activate = Pointer<NativeFunction<_ActivateNative>>.fromAddress(
          _slotAddress(devicePtr, _slotActivate),
        ).asFunction<_ActivateDart>();
        final hr = activate(devicePtr, iid, CLSCTX_ALL, nullptr, out);
        return hr == S_OK ? out.value : nullptr;
      });

      device.release();
      enumerator.release();

      if (endpoint == nullptr) return null;
      return VolumeController._(endpoint);
    } on Object {
      // Any COM failure at all means we simply do not offer precise volume.
      return null;
    }
  }

  /// Master volume as 0.0–1.0, or null if it could not be read.
  double? get level {
    if (_disposed) return null;
    return using((arena) {
      final out = arena<Float>();
      final fn = Pointer<NativeFunction<_GetFloatNative>>.fromAddress(
        _slotAddress(_endpointVolume, _slotGetMasterVolumeLevelScalar),
      ).asFunction<_GetFloatDart>();
      return fn(_endpointVolume, out) == S_OK ? out.value : null;
    });
  }

  /// Sets master volume from a 0.0–1.0 value. Returns whether it took effect.
  bool setLevel(double value) {
    if (_disposed) return false;
    final fn = Pointer<NativeFunction<_SetFloatNative>>.fromAddress(
      _slotAddress(_endpointVolume, _slotSetMasterVolumeLevelScalar),
    ).asFunction<_SetFloatDart>();
    return fn(_endpointVolume, value.clamp(0.0, 1.0), nullptr) == S_OK;
  }

  bool? get muted {
    if (_disposed) return null;
    return using((arena) {
      final out = arena<Int32>();
      final fn = Pointer<NativeFunction<_GetIntNative>>.fromAddress(
        _slotAddress(_endpointVolume, _slotGetMute),
      ).asFunction<_GetIntDart>();
      return fn(_endpointVolume, out) == S_OK ? out.value != 0 : null;
    });
  }

  bool setMuted(bool value) {
    if (_disposed) return false;
    final fn = Pointer<NativeFunction<_SetIntNative>>.fromAddress(
      _slotAddress(_endpointVolume, _slotSetMute),
    ).asFunction<_SetIntDart>();
    return fn(_endpointVolume, value ? 1 : 0, nullptr) == S_OK;
  }

  /// Adjusts by a relative amount, clamped to the valid range.
  bool nudge(double delta) {
    final current = level;
    if (current == null) return false;
    return setLevel((current + delta).clamp(0.0, 1.0));
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    // IUnknown::Release lives at vtable slot 2.
    final release = Pointer<NativeFunction<_ReleaseNative>>.fromAddress(
      _slotAddress(_endpointVolume, 2),
    ).asFunction<_ReleaseDart>();
    release(_endpointVolume);
  }

  /// Address of vtable slot [index] on a COM interface pointer. A COM object's
  /// first machine word points at its vtable, which is a flat array of function
  /// addresses.
  ///
  /// This returns a raw address rather than a callable because `asFunction`
  /// requires its type arguments to be known at compile time, so each call site
  /// has to name its own signature.
  static int _slotAddress(Pointer<IntPtr> object, int index) {
    final vtable = object.cast<Pointer<IntPtr>>().value;
    return vtable[index];
  }
}

typedef _ActivateNative =
    Int32 Function(
      Pointer<IntPtr>,
      Pointer<GUID>,
      Uint32,
      Pointer<Void>,
      Pointer<Pointer<IntPtr>>,
    );
typedef _ActivateDart =
    int Function(
      Pointer<IntPtr>,
      Pointer<GUID>,
      int,
      Pointer<Void>,
      Pointer<Pointer<IntPtr>>,
    );

typedef _GetFloatNative = Int32 Function(Pointer<IntPtr>, Pointer<Float>);
typedef _GetFloatDart = int Function(Pointer<IntPtr>, Pointer<Float>);

typedef _SetFloatNative = Int32 Function(Pointer<IntPtr>, Float, Pointer<GUID>);
typedef _SetFloatDart = int Function(Pointer<IntPtr>, double, Pointer<GUID>);

typedef _GetIntNative = Int32 Function(Pointer<IntPtr>, Pointer<Int32>);
typedef _GetIntDart = int Function(Pointer<IntPtr>, Pointer<Int32>);

typedef _SetIntNative = Int32 Function(Pointer<IntPtr>, Int32, Pointer<GUID>);
typedef _SetIntDart = int Function(Pointer<IntPtr>, int, Pointer<GUID>);

typedef _ReleaseNative = Uint32 Function(Pointer<IntPtr>);
typedef _ReleaseDart = int Function(Pointer<IntPtr>);
