import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Crisp, cross-platform official 4:3 vector country flag widget (zero Unicode emojis).
///
/// Renders identically on Windows 10/11 (where Segoe UI Emoji lacks flag glyphs)
/// and Android using bundled MIT-licensed `flag-icons` 4:3 SVGs with rounded
/// corners and a subtle hairline border so white-field flags (`JP`, `KR`, `FR`,
/// `RU`) stay crisp on light cards.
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

  /// Complete set of bundled official 4:3 SVG country/region codes (ISO 3166-1 alpha-2 + `EU` + `UK` alias).
  static const Set<String> supportedCodes = <String>{
    'AE',
    'AL',
    'AM',
    'AQ',
    'AR',
    'AT',
    'AU',
    'AZ',
    'BA',
    'BD',
    'BE',
    'BG',
    'BH',
    'BR',
    'BY',
    'CA',
    'CH',
    'CL',
    'CN',
    'CO',
    'CR',
    'CY',
    'CZ',
    'DE',
    'DK',
    'DO',
    'DZ',
    'EC',
    'EE',
    'EG',
    'ES',
    'EU',
    'FI',
    'FR',
    'GB',
    'GE',
    'GR',
    'GT',
    'HK',
    'HR',
    'HU',
    'ID',
    'IE',
    'IL',
    'IN',
    'IQ',
    'IS',
    'IT',
    'JO',
    'JP',
    'KE',
    'KH',
    'KP',
    'KR',
    'KW',
    'KZ',
    'LA',
    'LK',
    'LT',
    'LU',
    'LV',
    'MA',
    'MD',
    'ME',
    'MK',
    'MM',
    'MN',
    'MO',
    'MT',
    'MX',
    'MY',
    'NG',
    'NL',
    'NO',
    'NP',
    'NZ',
    'OM',
    'PA',
    'PE',
    'PH',
    'PK',
    'PL',
    'PR',
    'PT',
    'QA',
    'RO',
    'RS',
    'RU',
    'SA',
    'SE',
    'SG',
    'SI',
    'SK',
    'TH',
    'TN',
    'TR',
    'TW',
    'UA',
    'UK',
    'US',
    'UY',
    'UZ',
    'VE',
    'VN',
    'ZA',
  };

  /// Normalizes a raw ISO code (`UK` -> `GB`, uppercase) and returns its asset
  /// path if bundled, or `null` when unsupported.
  static String? assetPathForCode(String rawCode) {
    final upper = rawCode.trim().toUpperCase();
    if (upper.isEmpty || !supportedCodes.contains(upper)) return null;
    final canonical = upper == 'UK' ? 'GB' : upper;
    return 'assets/icons/flags/${canonical.toLowerCase()}.svg';
  }

  @override
  Widget build(BuildContext context) {
    final assetPath = assetPathForCode(countryCode);
    if (assetPath == null) {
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
          foregroundPainter: _FlagBorderPainter(borderRadius),
          child: SvgPicture.asset(
            assetPath,
            width: width,
            height: height,
            fit: BoxFit.cover,
            placeholderBuilder: (_) => Container(
              width: width,
              height: height,
              color: Theme.of(context)
                  .colorScheme
                  .surfaceContainerHighest
                  .withValues(alpha: 0.5),
            ),
          ),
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
