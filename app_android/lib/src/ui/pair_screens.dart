import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

import '../connection.dart';
import 'theme.dart';

/// What to tell the user for each way pairing can end.
String describeOutcome(PairOutcome outcome) => switch (outcome) {
      PairOutcome.paired => 'Paired',
      PairOutcome.wrongCode => 'That code is not right. Check the PC and try '
          'again.',
      PairOutcome.mismatch => 'That code does not belong to the PC you reached. '
          'Check for a typo. If the code is right, something on this network '
          'is pretending to be your PC.',
      PairOutcome.closed => 'Pairing is not open on the PC. Press "Pair a '
          'phone" in Mousely Host first.',
      PairOutcome.denied => 'The PC declined.',
      PairOutcome.tooManyAttempts => 'Too many wrong codes, so the PC closed '
          'pairing. Open it again on the PC.',
      PairOutcome.unreachable => 'Could not reach the PC. Make sure both are on '
          'the same Wi-Fi.',
      PairOutcome.versionMismatch => 'The phone and PC apps are different '
          'versions. Update both.',
      PairOutcome.cancelled => 'Cancelled',
    };

/// Full-screen camera that reads a Mousely pairing QR code and returns it.
class ScanInviteScreen extends StatefulWidget {
  const ScanInviteScreen({super.key});

  @override
  State<ScanInviteScreen> createState() => _ScanInviteScreenState();
}

class _ScanInviteScreenState extends State<ScanInviteScreen> {
  final _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _done = false;
  bool _sawForeignCode = false;

  @override
  void dispose() {
    unawaited(_controller.dispose());
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    for (final code in capture.barcodes) {
      final raw = code.rawValue;
      if (raw == null) continue;
      final invite = proto.PairingInvite.tryParse(raw);
      if (invite != null) {
        _done = true;
        HapticFeedback.mediumImpact();
        Navigator.of(context).pop(invite);
        return;
      }
      if (!_sawForeignCode) setState(() => _sawForeignCode = true);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            MobileScanner(
              controller: _controller,
              onDetect: _onDetect,
              errorBuilder: (context, error) => _CameraError(error: error),
            ),
            const _Viewfinder(),
            SafeArea(
              child: Column(
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: IconButton(
                      tooltip: 'Back',
                      icon: const Icon(Icons.close, color: Colors.white),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const Spacer(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(32, 0, 32, 40),
                    child: Text(
                      _sawForeignCode
                          ? 'That is not a Mousely code. Point at the code in '
                              'Mousely Host on your PC.'
                          : 'Point at the code shown in Mousely Host',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
}

class _Viewfinder extends StatelessWidget {
  const _Viewfinder();

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: Center(
          child: Container(
            width: 250,
            height: 250,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: const [
                // A wide soft shadow darkens everything outside the frame.
                BoxShadow(color: Color(0x99000000), spreadRadius: 2000),
              ],
            ),
          ),
        ),
      );
}

class _CameraError extends StatelessWidget {
  const _CameraError({required this.error});

  final MobileScannerException error;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: MouselyTheme.background,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.no_photography_outlined,
                    size: 40, color: MouselyTheme.textMuted),
                const SizedBox(height: 16),
                Text(
                  error.errorCode == MobileScannerErrorCode.permissionDenied
                      ? 'Mousely needs the camera to scan the pairing code.'
                      : 'The camera is not available.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Text(
                  'You can type the ten-digit code instead.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 20),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Back'),
                ),
              ],
            ),
          ),
        ),
      );
}

/// Ten-digit code entry, with its own keypad so the system keyboard never
/// covers the digits being copied from the PC.
class CodePairScreen extends StatefulWidget {
  const CodePairScreen({
    required this.link,
    required this.address,
    required this.port,
    this.hostName,
    super.key,
  });

  final MouselyLink link;
  final String address;
  final int port;
  final String? hostName;

  @override
  State<CodePairScreen> createState() => _CodePairScreenState();
}

class _CodePairScreenState extends State<CodePairScreen> {
  String _code = '';
  String? _error;
  bool _busy = false;

  void _press(String digit) {
    if (_busy || _code.length >= proto.PairingCode.length) return;
    HapticFeedback.selectionClick();
    setState(() {
      _error = null;
      _code += digit;
    });
    if (_code.length == proto.PairingCode.length) unawaited(_submit());
  }

  void _backspace() {
    if (_busy || _code.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() => _code = _code.substring(0, _code.length - 1));
  }

  Future<void> _submit() async {
    setState(() => _busy = true);
    final outcome = await widget.link.pairWithCode(
      address: widget.address,
      port: widget.port,
      code: _code,
    );
    if (!mounted) return;
    if (outcome == PairOutcome.paired) {
      HapticFeedback.mediumImpact();
      Navigator.of(context).pop(true);
      return;
    }
    HapticFeedback.heavyImpact();
    setState(() {
      _busy = false;
      _code = '';
      _error = outcome == PairOutcome.cancelled ? null : describeOutcome(outcome);
    });
  }

  @override
  void dispose() {
    if (_busy) widget.link.cancelPairing();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: IconButton(
                  tooltip: 'Back',
                  icon: const Icon(Icons.arrow_back),
                  color: MouselyTheme.textSecondary,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Pair with ${widget.hostName ?? widget.address}',
                textAlign: TextAlign.center,
                style: text.headlineSmall,
              ),
              const SizedBox(height: 8),
              ValueListenableBuilder<PairStage>(
                valueListenable: widget.link.pairStage,
                builder: (context, stage, _) => Text(
                  _error ??
                      switch (stage) {
                        PairStage.connecting => 'Connecting…',
                        PairStage.verifying => 'Checking the code…',
                        PairStage.awaitingApproval =>
                          'Now click "Allow" on your PC',
                        PairStage.idle =>
                          'Type the ten-digit code shown in Mousely Host',
                      },
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: _error != null
                        ? MouselyTheme.bad
                        : stage == PairStage.awaitingApproval
                            ? MouselyTheme.warn
                            : MouselyTheme.textSecondary,
                    fontSize: 14,
                    height: 1.35,
                  ),
                ),
              ),
              const SizedBox(height: 28),
              _CodeBoxes(code: _code, error: _error != null),
              const Spacer(),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.only(bottom: 24),
                  child: SizedBox(
                    width: 28,
                    height: 28,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  ),
                ),
              _Keypad(onDigit: _press, onBackspace: _backspace),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}

class _CodeBoxes extends StatelessWidget {
  const _CodeBoxes({required this.code, required this.error});

  final String code;
  final bool error;

  @override
  Widget build(BuildContext context) {
    Widget box(int i) {
      final filled = i < code.length;
      return Container(
        width: 26,
        height: 40,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: MouselyTheme.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: error
                ? MouselyTheme.bad.withValues(alpha: 0.6)
                : filled
                    ? MouselyTheme.accent
                    : i == code.length
                        ? MouselyTheme.textMuted
                        : MouselyTheme.border,
          ),
        ),
        child: Text(
          filled ? code[i] : '',
          style: const TextStyle(
            color: MouselyTheme.textPrimary,
            fontSize: 20,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }

    // Grouped 3 · 3 · 4, matching how the PC displays it.
    return Semantics(
      label: '${code.length} of ten digits entered',
      child: FittedBox(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 3; i++) box(i),
            const SizedBox(width: 10),
            for (var i = 3; i < 6; i++) box(i),
            const SizedBox(width: 10),
            for (var i = 6; i < 10; i++) box(i),
          ],
        ),
      ),
    );
  }
}

class _Keypad extends StatelessWidget {
  const _Keypad({required this.onDigit, required this.onBackspace});

  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;

  @override
  Widget build(BuildContext context) => Column(
        children: [
          for (final row in const [
            ['1', '2', '3'],
            ['4', '5', '6'],
            ['7', '8', '9'],
            ['', '0', '<'],
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  for (final key in row)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        child: key.isEmpty
                            ? const SizedBox(height: 58)
                            : _KeypadKey(
                                label: key,
                                onTap: () =>
                                    key == '<' ? onBackspace() : onDigit(key),
                              ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      );
}

class _KeypadKey extends StatefulWidget {
  const _KeypadKey({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  State<_KeypadKey> createState() => _KeypadKeyState();
}

class _KeypadKeyState extends State<_KeypadKey> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: widget.label == '<' ? 'Delete' : widget.label,
        child: GestureDetector(
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 80),
            height: 58,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _pressed ? MouselyTheme.surfaceHigh : MouselyTheme.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: MouselyTheme.border),
            ),
            child: widget.label == '<'
                ? const Icon(Icons.backspace_outlined,
                    size: 19, color: MouselyTheme.textSecondary)
                : Text(
                    widget.label,
                    style: const TextStyle(
                      color: MouselyTheme.textPrimary,
                      fontSize: 23,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
          ),
        ),
      );
}
