import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../models/routing_config.dart';

/// Clean Material vector icon for each [RuleCategoryGroup] (zero emojis).
IconData ruleCategoryGroupIcon(RuleCategoryGroup group) => switch (group) {
      RuleCategoryGroup.securityAndNetwork => Icons.shield_outlined,
      RuleCategoryGroup.ai => Icons.auto_awesome_outlined,
      RuleCategoryGroup.socialAndMessaging => Icons.forum_outlined,
      RuleCategoryGroup.streamingAndAcg => Icons.play_circle_outline_rounded,
      RuleCategoryGroup.devAndScholar => Icons.code_rounded,
      RuleCategoryGroup.appleAndMicrosoft => Icons.devices_outlined,
      RuleCategoryGroup.gaming => Icons.sports_esports_outlined,
      RuleCategoryGroup.financeAndDomestic =>
        Icons.account_balance_wallet_outlined,
    };

class _BrandSpec {
  const _BrandSpec({
    this.slug,
    this.fallbackIcon,
    required this.brandColor,
    this.darkBrandColor,
    this.multicolor = false,
    this.tiktokDualTone = false,
    this.cnDot = false,
  });

  final String? slug;
  final IconData? fallbackIcon;
  final Color brandColor;
  final Color? darkBrandColor;
  final bool multicolor;
  final bool tiktokDualTone;
  final bool cnDot;
}

/// Renders the genuine official vector brand icon (Simple Icons / official multicolor SVG)
/// inside a uniform rounded-square badge matching AXIOM's minimalist design system.
class ServiceBrandIcon extends StatelessWidget {
  const ServiceBrandIcon({
    super.key,
    required this.category,
    this.size = 28,
  })  : _explicitSpec = null;

  const ServiceBrandIcon._spec({
    super.key,
    required _BrandSpec spec,
    this.size = 28,
  })  : category = null,
        _explicitSpec = spec;

  final BuiltInRuleCategory? category;
  final _BrandSpec? _explicitSpec;
  final double size;

  /// Resolves the genuine brand icon for a Full Profile rule (e.g. `DOMAIN-SUFFIX,openai.com`,
  /// `GEOSITE,youtube`, `GEOIP,telegram`, etc.) with a unified minimalist fallback for generic rules.
  factory ServiceBrandIcon.fromRule({
    Key? key,
    required String type,
    required String payload,
    required String target,
    double size = 26,
  }) {
    final spec = _matchRuleSpec(type, payload, target);
    return ServiceBrandIcon._spec(key: key, spec: spec, size: size);
  }

  static _BrandSpec _specForCategory(BuiltInRuleCategory c) => switch (c) {
        BuiltInRuleCategory.adBlock => const _BrandSpec(
            slug: 'adguard',
            brandColor: Color(0xFFEF4444),
          ),
        BuiltInRuleCategory.privateLan => const _BrandSpec(
            fallbackIcon: Icons.router_outlined,
            brandColor: Color(0xFF10B981),
          ),
        BuiltInRuleCategory.btPtDirect => const _BrandSpec(
            slug: 'bittorrent',
            brandColor: Color(0xFF0EA5E9),
          ),
        BuiltInRuleCategory.openai => const _BrandSpec(
            slug: 'openai',
            brandColor: Color(0xFF10A37F),
          ),
        BuiltInRuleCategory.anthropic => const _BrandSpec(
            slug: 'claude',
            brandColor: Color(0xFFD97757),
          ),
        BuiltInRuleCategory.gemini => const _BrandSpec(
            slug: 'googlegemini',
            brandColor: Color(0xFF4285F4),
            multicolor: true,
          ),
        BuiltInRuleCategory.xaiPerplexityCursor => const _BrandSpec(
            slug: 'cursor',
            brandColor: Color(0xFF18181B),
            darkBrandColor: Color(0xFFF4F4F5),
          ),
        BuiltInRuleCategory.aiServices => const _BrandSpec(
            slug: 'huggingface',
            brandColor: Color(0xFFF59E0B),
          ),
        BuiltInRuleCategory.telegram => const _BrandSpec(
            slug: 'telegram',
            brandColor: Color(0xFF26A5E4),
          ),
        BuiltInRuleCategory.discord => const _BrandSpec(
            slug: 'discord',
            brandColor: Color(0xFF5865F2),
          ),
        BuiltInRuleCategory.twitterSocial => const _BrandSpec(
            slug: 'x',
            brandColor: Color(0xFF18181B),
            darkBrandColor: Color(0xFFF4F4F5),
          ),
        BuiltInRuleCategory.metaSocial => const _BrandSpec(
            slug: 'meta',
            brandColor: Color(0xFF0866FF),
          ),
        BuiltInRuleCategory.lineAndOtherSocial => const _BrandSpec(
            slug: 'line',
            brandColor: Color(0xFF06C755),
          ),
        BuiltInRuleCategory.youtube => const _BrandSpec(
            slug: 'youtube',
            brandColor: Color(0xFFFF0000),
          ),
        BuiltInRuleCategory.netflix => const _BrandSpec(
            slug: 'netflix',
            brandColor: Color(0xFFE50914),
          ),
        BuiltInRuleCategory.disneyAndHbo => const _BrandSpec(
            slug: 'hbo',
            brandColor: Color(0xFF5822B4),
            darkBrandColor: Color(0xFFA78BFA),
          ),
        BuiltInRuleCategory.spotifyAndTwitch => const _BrandSpec(
            slug: 'spotify',
            brandColor: Color(0xFF1DB954),
          ),
        BuiltInRuleCategory.tiktok => const _BrandSpec(
            slug: 'tiktok',
            brandColor: Color(0xFF18181B),
            darkBrandColor: Color(0xFFF4F4F5),
            tiktokDualTone: true,
          ),
        BuiltInRuleCategory.acgAndBahamut => const _BrandSpec(
            slug: 'pixiv',
            brandColor: Color(0xFF0096FA),
          ),
        BuiltInRuleCategory.githubDev => const _BrandSpec(
            slug: 'github',
            brandColor: Color(0xFF24292F),
            darkBrandColor: Color(0xFFF4F4F5),
          ),
        BuiltInRuleCategory.googleCn => const _BrandSpec(
            slug: 'google',
            brandColor: Color(0xFF4285F4),
            multicolor: true,
            cnDot: true,
          ),
        BuiltInRuleCategory.google => const _BrandSpec(
            slug: 'google',
            brandColor: Color(0xFF4285F4),
            multicolor: true,
          ),
        BuiltInRuleCategory.cloudflareAndScholar => const _BrandSpec(
            slug: 'cloudflare',
            brandColor: Color(0xFFF38020),
          ),
        BuiltInRuleCategory.appleCn => const _BrandSpec(
            slug: 'apple',
            brandColor: Color(0xFF1D1D1F),
            darkBrandColor: Color(0xFFF4F4F5),
            cnDot: true,
          ),
        BuiltInRuleCategory.appleGlobal => const _BrandSpec(
            slug: 'apple',
            brandColor: Color(0xFF1D1D1F),
            darkBrandColor: Color(0xFFF4F4F5),
          ),
        BuiltInRuleCategory.microsoftCn => const _BrandSpec(
            slug: 'microsoft',
            brandColor: Color(0xFF00A4EF),
            multicolor: true,
            cnDot: true,
          ),
        BuiltInRuleCategory.microsoftGlobal => const _BrandSpec(
            slug: 'microsoft',
            brandColor: Color(0xFF00A4EF),
            multicolor: true,
          ),
        BuiltInRuleCategory.gameDownloads => const _BrandSpec(
            fallbackIcon: Icons.download_rounded,
            brandColor: Color(0xFF10B981),
          ),
        BuiltInRuleCategory.steamAndGames => const _BrandSpec(
            slug: 'steam',
            brandColor: Color(0xFF1B2838),
            darkBrandColor: Color(0xFF66C0F4),
          ),
        BuiltInRuleCategory.financeAndCrypto => const _BrandSpec(
            slug: 'paypal',
            brandColor: Color(0xFF0079C1),
            darkBrandColor: Color(0xFF38BDF8),
          ),
        BuiltInRuleCategory.amazonAndSpeedtest => const _BrandSpec(
            slug: 'amazon',
            brandColor: Color(0xFFFF9900),
          ),
        BuiltInRuleCategory.domesticMedia => const _BrandSpec(
            slug: 'bilibili',
            brandColor: Color(0xFFFB7299),
          ),
      };

  static _BrandSpec _matchRuleSpec(String type, String payload, String target) {
    final text = '${payload.toLowerCase()} ${target.toLowerCase()}';
    final p = payload.toLowerCase();
    final t = type.toUpperCase();

    bool has(List<String> keys) => keys.any((k) => p.contains(k));
    bool hasAny(List<String> keys) => keys.any((k) => text.contains(k));

    if (has(['openai', 'chatgpt', 'oaistatic', 'oaiusercontent'])) {
      return _specForCategory(BuiltInRuleCategory.openai);
    }
    if (has(['claude', 'anthropic'])) {
      return _specForCategory(BuiltInRuleCategory.anthropic);
    }
    if (has(['gemini', 'aistudio', 'bard'])) {
      return _specForCategory(BuiltInRuleCategory.gemini);
    }
    if (has(['cursor'])) {
      return _specForCategory(BuiltInRuleCategory.xaiPerplexityCursor);
    }
    if (has(['perplexity'])) {
      return const _BrandSpec(slug: 'perplexity', brandColor: Color(0xFF1FB8CD));
    }
    if (has(['huggingface'])) {
      return _specForCategory(BuiltInRuleCategory.aiServices);
    }
    if (has(['telegram', 't.me', 'tdesktop'])) {
      return _specForCategory(BuiltInRuleCategory.telegram);
    }
    if (has(['discord'])) {
      return _specForCategory(BuiltInRuleCategory.discord);
    }
    if (has(['twitter', 'twimg', 'x.com', 't.co'])) {
      return _specForCategory(BuiltInRuleCategory.twitterSocial);
    }
    if (has(['reddit'])) {
      return const _BrandSpec(slug: 'reddit', brandColor: Color(0xFFFF4500));
    }
    if (has(['whatsapp'])) {
      return const _BrandSpec(slug: 'whatsapp', brandColor: Color(0xFF25D366));
    }
    if (has(['instagram'])) {
      return const _BrandSpec(slug: 'instagram', brandColor: Color(0xFFE4405F));
    }
    if (has(['facebook', 'meta', 'fbcdn'])) {
      return _specForCategory(BuiltInRuleCategory.metaSocial);
    }
    if (has(['line'])) {
      return _specForCategory(BuiltInRuleCategory.lineAndOtherSocial);
    }
    if (has(['youtube', 'youtu.be', 'googlevideo'])) {
      return _specForCategory(BuiltInRuleCategory.youtube);
    }
    if (has(['netflix', 'nflx'])) {
      return _specForCategory(BuiltInRuleCategory.netflix);
    }
    if (has(['hbo', 'disney', 'primevideo'])) {
      return _specForCategory(BuiltInRuleCategory.disneyAndHbo);
    }
    if (has(['spotify'])) {
      return _specForCategory(BuiltInRuleCategory.spotifyAndTwitch);
    }
    if (has(['twitch'])) {
      return const _BrandSpec(slug: 'twitch', brandColor: Color(0xFF9146FF));
    }
    if (has(['tiktok', 'byteoversea', 'musical.ly'])) {
      return _specForCategory(BuiltInRuleCategory.tiktok);
    }
    if (has(['pixiv', 'bahamut', 'gamer.com.tw'])) {
      return _specForCategory(BuiltInRuleCategory.acgAndBahamut);
    }
    if (has(['github', 'githubusercontent'])) {
      return _specForCategory(BuiltInRuleCategory.githubDev);
    }
    if (has(['docker'])) {
      return const _BrandSpec(slug: 'docker', brandColor: Color(0xFF2496ED));
    }
    if (has(['google', 'gstatic', 'gmail', 'googleapis'])) {
      return _specForCategory(BuiltInRuleCategory.google);
    }
    if (has(['cloudflare'])) {
      return _specForCategory(BuiltInRuleCategory.cloudflareAndScholar);
    }
    if (has(['apple', 'icloud', 'mzstatic', 'itunes'])) {
      return _specForCategory(BuiltInRuleCategory.appleGlobal);
    }
    if (has(['microsoft', 'windows', 'bing', 'onedrive', 'office', 'xbox', 'msn'])) {
      return _specForCategory(BuiltInRuleCategory.microsoftGlobal);
    }
    if (has(['steam', 'steampowered'])) {
      return _specForCategory(BuiltInRuleCategory.steamAndGames);
    }
    if (has(['epicgames'])) {
      return const _BrandSpec(
        slug: 'epicgames',
        brandColor: Color(0xFF18181B),
        darkBrandColor: Color(0xFFF4F4F5),
      );
    }
    if (has(['playstation', 'sony'])) {
      return const _BrandSpec(slug: 'playstation', brandColor: Color(0xFF003791), darkBrandColor: Color(0xFF60A5FA));
    }
    if (has(['nintendo'])) {
      return const _BrandSpec(slug: 'nintendo', brandColor: Color(0xFFE60012));
    }
    if (has(['riot', 'valorant', 'leagueoflegends'])) {
      return const _BrandSpec(slug: 'riotgames', brandColor: Color(0xFFEB0029));
    }
    if (has(['nvidia'])) {
      return const _BrandSpec(slug: 'nvidia', brandColor: Color(0xFF76B900));
    }
    if (has(['paypal'])) {
      return _specForCategory(BuiltInRuleCategory.financeAndCrypto);
    }
    if (has(['binance', 'okx', 'coinbase', 'crypto'])) {
      return const _BrandSpec(slug: 'binance', brandColor: Color(0xFFF0B90B));
    }
    if (has(['amazon', 'aws'])) {
      return _specForCategory(BuiltInRuleCategory.amazonAndSpeedtest);
    }
    if (has(['speedtest', 'ookla'])) {
      return const _BrandSpec(slug: 'speedtest', brandColor: Color(0xFF0EA5E9));
    }
    if (has(['bilibili', 'bilivideo', 'hdslb'])) {
      return _specForCategory(BuiltInRuleCategory.domesticMedia);
    }
    if (has(['wechat', 'weixin'])) {
      return const _BrandSpec(slug: 'wechat', brandColor: Color(0xFF07C160));
    }
    if (has(['weibo', 'sina'])) {
      return const _BrandSpec(slug: 'sinaweibo', brandColor: Color(0xFFE6162D));
    }
    if (has(['netease', '163.com'])) {
      return const _BrandSpec(slug: 'neteasecloudmusic', brandColor: Color(0xFFD43C33));
    }
    if (has(['baidu'])) {
      return const _BrandSpec(slug: 'baidu', brandColor: Color(0xFF2932E1), darkBrandColor: Color(0xFF60A5FA));
    }
    if (has(['bittorrent', 'tracker', 'pt'])) {
      return _specForCategory(BuiltInRuleCategory.btPtDirect);
    }
    if (target.toUpperCase().contains('REJECT') || hasAny(['adblock', 'category-ads', 'ads'])) {
      return _specForCategory(BuiltInRuleCategory.adBlock);
    }
    if (has(['private', 'lan', '192.168.', '10.0.', '127.0.', 'local'])) {
      return _specForCategory(BuiltInRuleCategory.privateLan);
    }
    if (t == 'MATCH' || t == 'FINAL') {
      return const _BrandSpec(
        fallbackIcon: Icons.alt_route_rounded,
        brandColor: Color(0xFF6366F1),
      );
    }
    if (t.contains('IP') || t == 'GEOIP') {
      return const _BrandSpec(
        fallbackIcon: Icons.hub_outlined,
        brandColor: Color(0xFF10B981),
      );
    }
    if (t.contains('PROCESS') || t.contains('PACKAGE')) {
      return const _BrandSpec(
        fallbackIcon: Icons.apps_rounded,
        brandColor: Color(0xFF8B5CF6),
      );
    }
    if (t.contains('RULE-SET') || t.contains('GEOSITE')) {
      return const _BrandSpec(
        fallbackIcon: Icons.layers_outlined,
        brandColor: Color(0xFF0EA5E9),
      );
    }
    return const _BrandSpec(
      fallbackIcon: Icons.language_rounded,
      brandColor: Color(0xFF64748B),
      darkBrandColor: Color(0xFF94A3B8),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final spec = _explicitSpec ?? _specForCategory(category!);
    final fg = isDark ? (spec.darkBrandColor ?? spec.brandColor) : spec.brandColor;
    final bgTint = (spec.tiktokDualTone ? const Color(0xFFFE2C55) : fg)
        .withValues(alpha: isDark ? 0.16 : 0.10);
    final iconSize = size * 0.58;

    Widget glyph;
    if (spec.slug != null) {
      final asset = 'assets/icons/services/${spec.slug}.svg';
      if (spec.multicolor) {
        glyph = SvgPicture.asset(asset, width: iconSize, height: iconSize);
      } else if (spec.tiktokDualTone) {
        glyph = SizedBox.square(
          dimension: iconSize,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Transform.translate(
                offset: const Offset(-0.7, -0.5),
                child: SvgPicture.asset(
                  asset,
                  width: iconSize,
                  height: iconSize,
                  colorFilter: const ColorFilter.mode(
                    Color(0xFF25F4EE),
                    BlendMode.srcIn,
                  ),
                ),
              ),
              Transform.translate(
                offset: const Offset(0.7, 0.5),
                child: SvgPicture.asset(
                  asset,
                  width: iconSize,
                  height: iconSize,
                  colorFilter: const ColorFilter.mode(
                    Color(0xFFFE2C55),
                    BlendMode.srcIn,
                  ),
                ),
              ),
              SvgPicture.asset(
                asset,
                width: iconSize,
                height: iconSize,
                colorFilter: ColorFilter.mode(fg, BlendMode.srcIn),
              ),
            ],
          ),
        );
      } else {
        glyph = SvgPicture.asset(
          asset,
          width: iconSize,
          height: iconSize,
          colorFilter: ColorFilter.mode(fg, BlendMode.srcIn),
        );
      }
    } else {
      glyph = Icon(spec.fallbackIcon, size: iconSize, color: fg);
    }

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: bgTint,
              borderRadius: BorderRadius.circular(size * 0.28),
            ),
            child: Center(child: glyph),
          ),
          if (spec.cnDot)
            Positioned(
              right: -1,
              bottom: -1,
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Theme.of(context).colorScheme.surface,
                    width: 1.4,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
