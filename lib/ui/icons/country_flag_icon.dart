import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Crisp, cross-platform vector country flag widget (zero Unicode emojis).
///
/// Renders identically on Windows 10/11 (where Segoe UI Emoji lacks flag glyphs)
/// and Android, with rounded corners and a subtle hairline border so white-field
/// flags (`JP`, `KR`, `FR`, `RU`) stay crisp on light cards.
class CountryFlagIcon extends StatelessWidget {
  const CountryFlagIcon({
    super.key,
    required this.countryCode,
    this.width = 21,
    this.height = 15,
    this.borderRadius = 3.5,
  });

  final String countryCode;
  final double width;
  final double height;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final code = countryCode.trim().toUpperCase();
    if (code.isEmpty || !_FlagPainter.supportedCodes.contains(code)) {
      final scheme = Theme.of(context).colorScheme;
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(borderRadius),
        ),
        alignment: Alignment.center,
        child: Icon(
          Icons.public_rounded,
          size: height * 0.78,
          color: scheme.primary,
        ),
      );
    }

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 2,
            offset: const Offset(0, 0.5),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: CustomPaint(
          size: Size(width, height),
          painter: _FlagPainter(code),
          foregroundPainter: _FlagBorderPainter(borderRadius),
        ),
      ),
    );
  }
}

class _FlagBorderPainter extends CustomPainter {
  const _FlagBorderPainter(this.radius);

  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7
      ..color = const Color(0x1F0F172A);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(covariant _FlagBorderPainter oldDelegate) =>
      oldDelegate.radius != radius;
}

class _FlagPainter extends CustomPainter {
  const _FlagPainter(this.code);

  final String code;

  static const Set<String> supportedCodes = <String>{
    'SG',
    'JP',
    'HK',
    'TW',
    'MO',
    'CN',
    'US',
    'GB',
    'UK',
    'KR',
    'DE',
    'FR',
    'NL',
    'RU',
    'IT',
    'IE',
    'CA',
    'AU',
    'IN',
    'TR',
    'BR',
    'AR',
    'MY',
    'TH',
    'VN',
    'PH',
    'ID',
    'PL',
    'CH',
    'SE',
    'FI',
    'NO',
    'ES',
    'AE',
    'LU',
    'KP',
    'AT',
    'BE',
    'UA',
    'HU',
    'RO',
    'BG',
    'EE',
    'LV',
    'LT',
    'CO',
    'PE',
    'NG',
    'DK',
    'IS',
    'CZ',
  };

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final p = Paint()..isAntiAlias = true;

    void fillBg(Color c) {
      p
        ..style = PaintingStyle.fill
        ..color = c;
      canvas.drawRect(Offset.zero & size, p);
    }

    void hBands(List<Color> colors) {
      final bh = h / colors.length;
      for (var i = 0; i < colors.length; i++) {
        p
          ..style = PaintingStyle.fill
          ..color = colors[i];
        canvas.drawRect(Rect.fromLTWH(0, i * bh, w, bh + 0.3), p);
      }
    }

    void vBands(List<Color> colors) {
      final bw = w / colors.length;
      for (var i = 0; i < colors.length; i++) {
        p
          ..style = PaintingStyle.fill
          ..color = colors[i];
        canvas.drawRect(Rect.fromLTWH(i * bw, 0, bw + 0.3, h), p);
      }
    }

    switch (code) {
      case 'SG':
        hBands(const [Color(0xFFEF3340), Color(0xFFFFFFFF)]);
        p.color = Colors.white;
        final cx = w * 0.24;
        final cy = h * 0.25;
        final r = h * 0.16;
        canvas.drawCircle(Offset(cx, cy), r, p);
        p.color = const Color(0xFFEF3340);
        canvas.drawCircle(Offset(cx + r * 0.42, cy), r * 0.86, p);
        p.color = Colors.white;
        for (var i = 0; i < 5; i++) {
          final a = -math.pi / 2 + i * (2 * math.pi / 5);
          canvas.drawCircle(
            Offset(
              cx + r * 0.62 + math.cos(a) * r * 0.48,
              cy + math.sin(a) * r * 0.48,
            ),
            h * 0.028,
            p,
          );
        }

      case 'JP':
        fillBg(Colors.white);
        p.color = const Color(0xFFBC002D);
        canvas.drawCircle(Offset(w / 2, h / 2), h * 0.29, p);

      case 'HK':
        fillBg(const Color(0xFFDE2910));
        p.color = Colors.white;
        final center = Offset(w / 2, h / 2);
        final pr = h * 0.22;
        for (var i = 0; i < 5; i++) {
          final a = -math.pi / 2 + i * (2 * math.pi / 5);
          final petalCenter = Offset(
            center.dx + math.cos(a) * pr * 0.62,
            center.dy + math.sin(a) * pr * 0.62,
          );
          canvas.save();
          canvas.translate(petalCenter.dx, petalCenter.dy);
          canvas.rotate(a + 0.4);
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset.zero,
              width: pr * 0.68,
              height: pr * 0.95,
            ),
            p,
          );
          canvas.restore();
        }
        p.color = const Color(0xFFDE2910);
        canvas.drawCircle(center, h * 0.045, p);

      case 'TW':
        fillBg(const Color(0xFFFE0000));
        p.color = const Color(0xFF000095);
        canvas.drawRect(Rect.fromLTWH(0, 0, w * 0.5, h * 0.5), p);
        _drawStar(
          canvas,
          Offset(w * 0.25, h * 0.25),
          h * 0.16,
          h * 0.085,
          12,
          Colors.white,
        );
        p.color = const Color(0xFF000095);
        canvas.drawCircle(Offset(w * 0.25, h * 0.25), h * 0.095, p);
        p.color = Colors.white;
        canvas.drawCircle(Offset(w * 0.25, h * 0.25), h * 0.075, p);

      case 'MO':
        fillBg(const Color(0xFF00785E));
        p.color = Colors.white;
        canvas.drawCircle(Offset(w / 2, h * 0.50), h * 0.20, p);
        p.color = const Color(0xFF00785E);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.62, w, h * 0.38), p);
        p.color = Colors.white;
        canvas.drawRect(Rect.fromLTWH(w * 0.32, h * 0.68, w * 0.36, h * 0.06), p);
        p.color = const Color(0xFFFFD100);
        canvas.drawCircle(Offset(w / 2, h * 0.24), h * 0.05, p);

      case 'CN':
        fillBg(const Color(0xFFEE1C25));
        _drawStar(
          canvas,
          Offset(w * 0.20, h * 0.28),
          h * 0.14,
          h * 0.055,
          5,
          const Color(0xFFFFFF00),
        );
        for (final pt in const [
          (0.35, 0.12),
          (0.41, 0.21),
          (0.41, 0.33),
          (0.35, 0.42),
        ]) {
          canvas.drawCircle(
            Offset(w * pt.$1, h * pt.$2),
            h * 0.032,
            p..color = const Color(0xFFFFFF00),
          );
        }

      case 'US':
        fillBg(Colors.white);
        p.color = const Color(0xFFB22234);
        final sh = h / 13.0;
        for (var i = 0; i < 13; i += 2) {
          canvas.drawRect(Rect.fromLTWH(0, i * sh, w, sh), p);
        }
        p.color = const Color(0xFF3C3B6E);
        final cw = w * 0.44;
        final ch = sh * 7;
        canvas.drawRect(Rect.fromLTWH(0, 0, cw, ch), p);
        p.color = Colors.white;
        for (var r = 0; r < 3; r++) {
          for (var c = 0; c < 4; c++) {
            canvas.drawCircle(
              Offset(cw * (0.16 + c * 0.22), ch * (0.22 + r * 0.28)),
              h * 0.025,
              p,
            );
          }
        }

      case 'GB':
      case 'UK':
        _drawUnionJack(canvas, Rect.fromLTWH(0, 0, w, h));

      case 'KR':
        fillBg(Colors.white);
        final c = Offset(w / 2, h / 2);
        final r = h * 0.24;
        p.color = const Color(0xFFCD2E3A);
        canvas.drawArc(
          Rect.fromCircle(center: c, radius: r),
          math.pi,
          math.pi,
          true,
          p,
        );
        p.color = const Color(0xFF0047A0);
        canvas.drawArc(
          Rect.fromCircle(center: c, radius: r),
          0,
          math.pi,
          true,
          p,
        );
        p.color = const Color(0xFFCD2E3A);
        canvas.drawCircle(Offset(c.dx - r / 2, c.dy), r / 2, p);
        p.color = const Color(0xFF0047A0);
        canvas.drawCircle(Offset(c.dx + r / 2, c.dy), r / 2, p);
        final trigramPaint = Paint()
          ..color = const Color(0xFF111827)
          ..strokeWidth = h * 0.045
          ..strokeCap = StrokeCap.square;
        for (final corner in const [
          (-1.0, -1.0),
          (1.0, -1.0),
          (-1.0, 1.0),
          (1.0, 1.0),
        ]) {
          final bx = c.dx + corner.$1 * w * 0.28;
          final by = c.dy + corner.$2 * h * 0.27;
          canvas.drawLine(
            Offset(bx - w * 0.05, by - corner.$1 * corner.$2 * h * 0.06),
            Offset(bx + w * 0.05, by + corner.$1 * corner.$2 * h * 0.06),
            trigramPaint,
          );
        }

      case 'DE':
        hBands(const [Color(0xFF000000), Color(0xFFDD0000), Color(0xFFFFCE00)]);

      case 'FR':
        vBands(const [Color(0xFF002395), Color(0xFFFFFFFF), Color(0xFFED2939)]);

      case 'NL':
        hBands(const [Color(0xFFAE1C28), Color(0xFFFFFFFF), Color(0xFF21468B)]);

      case 'RU':
        hBands(const [Color(0xFFFFFFFF), Color(0xFF0039A6), Color(0xFFD52B1E)]);

      case 'IT':
        vBands(const [Color(0xFF009246), Color(0xFFFFFFFF), Color(0xFFCE2B37)]);

      case 'IE':
        vBands(const [Color(0xFF169B62), Color(0xFFFFFFFF), Color(0xFFFF883E)]);

      case 'CA':
        fillBg(Colors.white);
        p.color = const Color(0xFFFF0000);
        canvas.drawRect(Rect.fromLTWH(0, 0, w * 0.26, h), p);
        canvas.drawRect(Rect.fromLTWH(w * 0.74, 0, w * 0.26, h), p);
        _drawStar(
          canvas,
          Offset(w / 2, h * 0.48),
          h * 0.22,
          h * 0.10,
          5,
          const Color(0xFFFF0000),
        );

      case 'AU':
        fillBg(const Color(0xFF00008B));
        _drawUnionJack(canvas, Rect.fromLTWH(0, 0, w * 0.5, h * 0.5));
        _drawStar(
          canvas,
          Offset(w * 0.25, h * 0.74),
          h * 0.11,
          h * 0.05,
          7,
          Colors.white,
        );
        p.color = Colors.white;
        for (final pt in const [
          (0.75, 0.20),
          (0.65, 0.42),
          (0.84, 0.38),
          (0.75, 0.76),
        ]) {
          canvas.drawCircle(Offset(w * pt.$1, h * pt.$2), h * 0.04, p);
        }

      case 'IN':
        hBands(const [Color(0xFFFF9933), Color(0xFFFFFFFF), Color(0xFF138808)]);
        p
          ..style = PaintingStyle.stroke
          ..strokeWidth = h * 0.045
          ..color = const Color(0xFF000080);
        canvas.drawCircle(Offset(w / 2, h / 2), h * 0.12, p);

      case 'TR':
        fillBg(const Color(0xFFE30A17));
        p.color = Colors.white;
        canvas.drawCircle(Offset(w * 0.40, h / 2), h * 0.23, p);
        p.color = const Color(0xFFE30A17);
        canvas.drawCircle(Offset(w * 0.46, h / 2), h * 0.185, p);
        _drawStar(
          canvas,
          Offset(w * 0.62, h / 2),
          h * 0.11,
          h * 0.045,
          5,
          Colors.white,
        );

      case 'BR':
        fillBg(const Color(0xFF009C3B));
        final diamond = Path()
          ..moveTo(w / 2, h * 0.12)
          ..lineTo(w * 0.88, h / 2)
          ..lineTo(w / 2, h * 0.88)
          ..lineTo(w * 0.12, h / 2)
          ..close();
        p.color = const Color(0xFFFFDF00);
        canvas.drawPath(diamond, p);
        p.color = const Color(0xFF002776);
        canvas.drawCircle(Offset(w / 2, h / 2), h * 0.19, p);

      case 'AR':
        hBands(const [Color(0xFF74ACDF), Color(0xFFFFFFFF), Color(0xFF74ACDF)]);
        p.color = const Color(0xFFF6B40E);
        canvas.drawCircle(Offset(w / 2, h / 2), h * 0.11, p);

      case 'MY':
        fillBg(Colors.white);
        p.color = const Color(0xFFCC0001);
        final sh = h / 14.0;
        for (var i = 0; i < 14; i += 2) {
          canvas.drawRect(Rect.fromLTWH(0, i * sh, w, sh), p);
        }
        p.color = const Color(0xFF010066);
        canvas.drawRect(Rect.fromLTWH(0, 0, w * 0.5, sh * 8), p);
        p.color = const Color(0xFFFFCC00);
        canvas.drawCircle(Offset(w * 0.20, sh * 4), h * 0.14, p);
        p.color = const Color(0xFF010066);
        canvas.drawCircle(Offset(w * 0.24, sh * 4), h * 0.115, p);
        p.color = const Color(0xFFFFCC00);
        canvas.drawCircle(Offset(w * 0.33, sh * 4), h * 0.065, p);

      case 'TH':
        p.color = const Color(0xFFA51931);
        canvas.drawRect(Rect.fromLTWH(0, 0, w, h), p);
        p.color = const Color(0xFFF4F5F8);
        canvas.drawRect(Rect.fromLTWH(0, h / 6, w, h * 4 / 6), p);
        p.color = const Color(0xFF2D2A4A);
        canvas.drawRect(Rect.fromLTWH(0, h * 2 / 6, w, h * 2 / 6), p);

      case 'VN':
        fillBg(const Color(0xFFDA251D));
        _drawStar(
          canvas,
          Offset(w / 2, h / 2),
          h * 0.27,
          h * 0.11,
          5,
          const Color(0xFFFFFF00),
        );

      case 'PH':
        hBands(const [Color(0xFF0038A8), Color(0xFFCE1126)]);
        final tri = Path()
          ..moveTo(0, 0)
          ..lineTo(w * 0.44, h / 2)
          ..lineTo(0, h)
          ..close();
        p.color = Colors.white;
        canvas.drawPath(tri, p);
        p.color = const Color(0xFFFCD116);
        canvas.drawCircle(Offset(w * 0.15, h / 2), h * 0.10, p);

      case 'ID':
        hBands(const [Color(0xFFFF0000), Color(0xFFFFFFFF)]);

      case 'PL':
        hBands(const [Color(0xFFFFFFFF), Color(0xFFDC143C)]);

      case 'CH':
        fillBg(const Color(0xFFFF0000));
        p.color = Colors.white;
        canvas.drawRect(
          Rect.fromCenter(center: Offset(w / 2, h / 2), width: w * 0.46, height: h * 0.18),
          p,
        );
        canvas.drawRect(
          Rect.fromCenter(center: Offset(w / 2, h / 2), width: h * 0.18, height: h * 0.62),
          p,
        );

      case 'SE':
        fillBg(const Color(0xFF006AA7));
        p.color = const Color(0xFFFECC02);
        canvas.drawRect(Rect.fromLTWH(w * 0.30, 0, w * 0.12, h), p);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.40, w, h * 0.20), p);

      case 'FI':
        fillBg(Colors.white);
        p.color = const Color(0xFF003580);
        canvas.drawRect(Rect.fromLTWH(w * 0.28, 0, w * 0.14, h), p);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.38, w, h * 0.24), p);

      case 'NO':
        fillBg(const Color(0xFFBA0C2F));
        p.color = Colors.white;
        canvas.drawRect(Rect.fromLTWH(w * 0.26, 0, w * 0.18, h), p);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.34, w, h * 0.32), p);
        p.color = const Color(0xFF00205B);
        canvas.drawRect(Rect.fromLTWH(w * 0.30, 0, w * 0.10, h), p);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.41, w, h * 0.18), p);

      case 'ES':
        fillBg(const Color(0xFFAA151B));
        p.color = const Color(0xFFF1BF00);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.25, w, h * 0.50), p);

      case 'AE':
        hBands(const [Color(0xFF00732F), Color(0xFFFFFFFF), Color(0xFF000000)]);
        p.color = const Color(0xFFFF0000);
        canvas.drawRect(Rect.fromLTWH(0, 0, w * 0.26, h), p);

      case 'LU':
        hBands(const [Color(0xFFED2939), Color(0xFFFFFFFF), Color(0xFF00A1DE)]);

      case 'KP':
        fillBg(const Color(0xFF024FA2));
        p.color = Colors.white;
        canvas.drawRect(Rect.fromLTWH(0, h * 0.18, w, h * 0.64), p);
        p.color = const Color(0xFFED1C27);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.23, w, h * 0.54), p);
        p.color = Colors.white;
        canvas.drawCircle(Offset(w * 0.34, h * 0.50), h * 0.19, p);
        _drawStar(
          canvas,
          Offset(w * 0.34, h * 0.50),
          h * 0.16,
          h * 0.065,
          5,
          const Color(0xFFED1C27),
        );

      case 'AT':
        hBands(const [Color(0xFFED2939), Color(0xFFFFFFFF), Color(0xFFED2939)]);

      case 'BE':
        vBands(const [Color(0xFF000000), Color(0xFFFAE042), Color(0xFFED2939)]);

      case 'UA':
        hBands(const [Color(0xFF0057B7), Color(0xFFFFDD00)]);

      case 'HU':
        hBands(const [Color(0xFFCD2A3E), Color(0xFFFFFFFF), Color(0xFF436F4D)]);

      case 'RO':
        vBands(const [Color(0xFF002B7F), Color(0xFFFCD116), Color(0xFFCE1126)]);

      case 'BG':
        hBands(const [Color(0xFFFFFFFF), Color(0xFF00966E), Color(0xFFD62612)]);

      case 'EE':
        hBands(const [Color(0xFF0072CE), Color(0xFF000000), Color(0xFFFFFFFF)]);

      case 'LV':
        fillBg(const Color(0xFF9E3039));
        p.color = Colors.white;
        canvas.drawRect(Rect.fromLTWH(0, h * 0.40, w, h * 0.20), p);

      case 'LT':
        hBands(const [Color(0xFFFDB913), Color(0xFF006A44), Color(0xFFC1272D)]);

      case 'CO':
        fillBg(const Color(0xFFFCD116));
        p.color = const Color(0xFF003893);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.50, w, h * 0.25), p);
        p.color = const Color(0xFFCE1126);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.75, w, h * 0.25), p);

      case 'PE':
        vBands(const [Color(0xFFD91023), Color(0xFFFFFFFF), Color(0xFFD91023)]);

      case 'NG':
        vBands(const [Color(0xFF008751), Color(0xFFFFFFFF), Color(0xFF008751)]);

      case 'DK':
        fillBg(const Color(0xFFC8102E));
        p.color = Colors.white;
        canvas.drawRect(Rect.fromLTWH(w * 0.28, 0, w * 0.13, h), p);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.40, w, h * 0.20), p);

      case 'IS':
        fillBg(const Color(0xFF02529C));
        p.color = Colors.white;
        canvas.drawRect(Rect.fromLTWH(w * 0.26, 0, w * 0.18, h), p);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.34, w, h * 0.32), p);
        p.color = const Color(0xFFDC1E35);
        canvas.drawRect(Rect.fromLTWH(w * 0.30, 0, w * 0.10, h), p);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.41, w, h * 0.18), p);

      case 'CZ':
        hBands(const [Color(0xFFFFFFFF), Color(0xFFD7141A)]);
        final tri = Path()
          ..moveTo(0, 0)
          ..lineTo(w * 0.48, h * 0.50)
          ..lineTo(0, h)
          ..close();
        canvas.drawPath(tri, p..color = const Color(0xFF11457E));
    }
  }

  static void _drawUnionJack(Canvas canvas, Rect rect) {
    canvas.save();
    canvas.clipRect(rect);
    final w = rect.width;
    final h = rect.height;
    final ox = rect.left;
    final oy = rect.top;

    final fill = Paint()
      ..style = PaintingStyle.fill
      ..color = const Color(0xFF012169);
    canvas.drawRect(rect, fill);

    final diagW = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = h * 0.20
      ..color = Colors.white;
    canvas.drawLine(Offset(ox, oy), Offset(ox + w, oy + h), diagW);
    canvas.drawLine(Offset(ox + w, oy), Offset(ox, oy + h), diagW);

    final diagR = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = h * 0.08
      ..color = const Color(0xFFC8102E);
    canvas.drawLine(Offset(ox, oy), Offset(ox + w, oy + h), diagR);
    canvas.drawLine(Offset(ox + w, oy), Offset(ox, oy + h), diagR);

    fill.color = Colors.white;
    canvas.drawRect(Rect.fromLTWH(ox + w * 0.40, oy, w * 0.20, h), fill);
    canvas.drawRect(Rect.fromLTWH(ox, oy + h * 0.35, w, h * 0.30), fill);

    fill.color = const Color(0xFFC8102E);
    canvas.drawRect(Rect.fromLTWH(ox + w * 0.44, oy, w * 0.12, h), fill);
    canvas.drawRect(Rect.fromLTWH(ox, oy + h * 0.41, w, h * 0.18), fill);
    canvas.restore();
  }

  static void _drawStar(
    Canvas canvas,
    Offset center,
    double outerR,
    double innerR,
    int points,
    Color color,
  ) {
    final path = Path();
    final step = math.pi / points;
    for (var i = 0; i < points * 2; i++) {
      final r = i.isEven ? outerR : innerR;
      final a = -math.pi / 2 + i * step;
      final pt = Offset(
        center.dx + math.cos(a) * r,
        center.dy + math.sin(a) * r,
      );
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..isAntiAlias = true
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _FlagPainter oldDelegate) =>
      oldDelegate.code != code;
}
