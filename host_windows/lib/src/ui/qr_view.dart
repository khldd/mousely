import 'package:flutter/material.dart';
import 'package:mousely_ui/mousely_ui.dart';
import 'package:qr/qr.dart';

/// Draws [data] as a QR code. Dark modules on a white quiet zone, because
/// phone cameras read high-contrast codes far more reliably than inverted
/// ones on a dark background.
class QrView extends StatelessWidget {
  const QrView({required this.data, this.size = 220, super.key});

  final String data;
  final double size;

  @override
  Widget build(BuildContext context) {
    final image = QrImage(
      QrCode(
        payload: QrPayload.fromString(data),
        errorCorrectLevel: QrErrorCorrectLevel.medium,
      ),
    );
    return Semantics(
      label: 'Pairing QR code',
      image: true,
      child: Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(size * 0.06),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: MRadius.small,
        ),
        child: CustomPaint(painter: _QrPainter(image)),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.image);

  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    final count = image.moduleCount;
    final cell = size.shortestSide / count;
    final paint = Paint()..color = const Color(0xFF0B0E13);
    final path = Path();
    for (var row = 0; row < count; row++) {
      for (var col = 0; col < count; col++) {
        if (image.isDark(row, col)) {
          // A hair of overlap avoids hairline seams between modules.
          path.addRect(
            Rect.fromLTWH(col * cell, row * cell, cell + 0.4, cell + 0.4),
          );
        }
      }
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.image != image;
}
