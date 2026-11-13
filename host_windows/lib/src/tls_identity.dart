import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';

/// Wraps and unwraps the private key before it touches the disk.
abstract class KeyProtector {
  Uint8List protect(Uint8List plain);
  Uint8List unprotect(Uint8List sealed);
}

/// Windows DPAPI: the key file can only be opened by the same Windows user on
/// the same machine, so a copied `%APPDATA%\Mousely` folder is useless.
class DpapiProtector implements KeyProtector {
  const DpapiProtector();

  static final _crypt32 = DynamicLibrary.open('crypt32.dll');
  static final _kernel32 = DynamicLibrary.open('kernel32.dll');

  static final _protect = _crypt32
      .lookupFunction<
        Int32 Function(
          Pointer<_Blob>,
          Pointer<Utf16>,
          Pointer<_Blob>,
          Pointer<Void>,
          Pointer<Void>,
          Uint32,
          Pointer<_Blob>,
        ),
        int Function(
          Pointer<_Blob>,
          Pointer<Utf16>,
          Pointer<_Blob>,
          Pointer<Void>,
          Pointer<Void>,
          int,
          Pointer<_Blob>,
        )
      >('CryptProtectData');

  static final _unprotect = _crypt32
      .lookupFunction<
        Int32 Function(
          Pointer<_Blob>,
          Pointer<Pointer<Utf16>>,
          Pointer<_Blob>,
          Pointer<Void>,
          Pointer<Void>,
          Uint32,
          Pointer<_Blob>,
        ),
        int Function(
          Pointer<_Blob>,
          Pointer<Pointer<Utf16>>,
          Pointer<_Blob>,
          Pointer<Void>,
          Pointer<Void>,
          int,
          Pointer<_Blob>,
        )
      >('CryptUnprotectData');

  static final _localFree = _kernel32
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>)
      >('LocalFree');

  /// CRYPTPROTECT_UI_FORBIDDEN: never pop a dialog from a background app.
  static const _noUi = 0x1;

  @override
  Uint8List protect(Uint8List plain) => _run(plain, seal: true);

  @override
  Uint8List unprotect(Uint8List sealed) => _run(sealed, seal: false);

  Uint8List _run(Uint8List input, {required bool seal}) => using((arena) {
    final inBlob = arena<_Blob>();
    final outBlob = arena<_Blob>();
    final buffer = arena<Uint8>(input.length);
    buffer.asTypedList(input.length).setAll(0, input);
    inBlob.ref
      ..size = input.length
      ..data = buffer;

    final ok = seal
        ? _protect(inBlob, nullptr, nullptr, nullptr, nullptr, _noUi, outBlob)
        : _unprotect(
            inBlob,
            nullptr,
            nullptr,
            nullptr,
            nullptr,
            _noUi,
            outBlob,
          );
    if (ok == 0) {
      throw StateError(
        'Windows could not ${seal ? 'protect' : 'open'} '
        'the host key',
      );
    }

    final result = Uint8List.fromList(
      outBlob.ref.data.asTypedList(outBlob.ref.size),
    );
    _localFree(outBlob.ref.data.cast());
    return result;
  });
}

final class _Blob extends Struct {
  @Uint32()
  external int size;

  external Pointer<Uint8> data;
}

/// The host's long-lived TLS identity.
///
/// A self-signed certificate is exactly right here: no authority could vouch
/// for "the PC on your desk" anyway. Trust comes from the phone learning this
/// certificate's [fingerprint] during pairing and refusing every other one
/// afterwards, which is what stops an impostor on the Wi-Fi from collecting
/// the phone's credentials or reading what is typed.
class TlsIdentity {
  TlsIdentity._(this.certificatePem, this._privateKeyPem)
    : fingerprint = fingerprintOfPem(certificatePem);

  final String certificatePem;
  final String _privateKeyPem;

  /// Lowercase hex SHA-256 of the certificate's DER encoding.
  final String fingerprint;

  static const _certFile = 'host-cert.pem';
  static const _keyFile = 'host-key.bin';

  SecurityContext get serverContext => SecurityContext(withTrustedRoots: false)
    ..useCertificateChainBytes(utf8.encode(certificatePem))
    ..usePrivateKeyBytes(utf8.encode(_privateKeyPem));

  /// Loads the identity from [directory], creating it on first run. A key that
  /// can no longer be opened (profile moved to another machine) is replaced,
  /// which simply means phones must pair again.
  static Future<TlsIdentity> loadOrCreate(
    Directory directory, {
    KeyProtector protector = const DpapiProtector(),
  }) async {
    final separator = Platform.pathSeparator;
    final certFile = File('${directory.path}$separator$_certFile');
    final keyFile = File('${directory.path}$separator$_keyFile');

    if (await certFile.exists() && await keyFile.exists()) {
      try {
        final cert = await certFile.readAsString();
        final key = utf8.decode(
          protector.unprotect(await keyFile.readAsBytes()),
        );
        final identity = TlsIdentity._(cert, key);
        // Building the context proves the pair actually matches.
        identity.serverContext;
        return identity;
      } on Object {
        // Fall through and mint a new identity.
      }
    }

    final identity = generate();
    await directory.create(recursive: true);
    await certFile.writeAsString(identity.certificatePem);
    await keyFile.writeAsBytes(
      protector.protect(
        Uint8List.fromList(utf8.encode(identity._privateKeyPem)),
      ),
      flush: true,
    );
    return identity;
  }

  /// Mints a fresh P-256 key and a certificate for it.
  static TlsIdentity generate() {
    final pair = CryptoUtils.generateEcKeyPair();
    final privateKey = pair.privateKey as ECPrivateKey;
    final publicKey = pair.publicKey as ECPublicKey;

    const subject = {'CN': 'Mousely Host'};
    final csr = X509Utils.generateEccCsrPem(subject, privateKey, publicKey);
    final cert = X509Utils.generateSelfSignedCertificate(
      privateKey,
      csr,
      // Pinned by fingerprint, so the date only has to stay out of the way.
      3650 * 3,
      serialNumber: DateTime.now().millisecondsSinceEpoch.toString(),
      notBefore: DateTime.now().subtract(const Duration(days: 1)),
    );

    return TlsIdentity._(cert, CryptoUtils.encodeEcPrivateKeyToPem(privateKey));
  }

  static String fingerprintOfPem(String pem) {
    final body = pem
        .split('\n')
        .where((line) => !line.startsWith('-----'))
        .join()
        .replaceAll(RegExp(r'\s'), '');
    return fingerprintOfDer(base64.decode(body));
  }

  static String fingerprintOfDer(List<int> der) =>
      sha256.convert(der).toString();
}
