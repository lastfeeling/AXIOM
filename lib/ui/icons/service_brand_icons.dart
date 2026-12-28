import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/clash_api/service_unlock_prober.dart';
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

  /// Official Tailscale 3x3 dot-matrix vector brand badge.
  factory ServiceBrandIcon.tailscale({
    Key? key,
    double size = 26,
  }) {
    return ServiceBrandIcon._spec(
      key: key,
      size: size,
      spec: const _BrandSpec(
        slug: 'tailscale',
        brandColor: Color(0xFF18181B),
        darkBrandColor: Color(0xFFF4F4F5),
      ),
    );
  }

  /// Resolves the genuine official brand icon for an [UnlockServiceId] probe target.
  factory ServiceBrandIcon.forUnlockService({
    Key? key,
    required UnlockServiceId service,
    double size = 24,
  }) {
    final spec = switch (service) {
      UnlockServiceId.chatgpt => const _BrandSpec(
          slug: 'openai',
          brandColor: Color(0xFF10A37F),
        ),
      UnlockServiceId.claude => const _BrandSpec(
          slug: 'claude',
          brandColor: Color(0xFFD97757),
        ),
      UnlockServiceId.gemini => const _BrandSpec(
          slug: 'googlegemini',
          brandColor: Color(0xFF4285F4),
          multicolor: true,
        ),
      UnlockServiceId.grok => const _BrandSpec(
          slug: 'x',
          brandColor: Color(0xFF18181B),
          darkBrandColor: Color(0xFFF4F4F5),
        ),
      UnlockServiceId.perplexity => const _BrandSpec(
          slug: 'perplexity',
          brandColor: Color(0xFF14B8A6),
        ),
      UnlockServiceId.netflix => const _BrandSpec(
          slug: 'netflix',
          brandColor: Color(0xFFE50914),
        ),
      UnlockServiceId.youtube => const _BrandSpec(
          slug: 'youtube',
          brandColor: Color(0xFFFF0000),
        ),
      UnlockServiceId.tiktok => const _BrandSpec(
          slug: 'tiktok',
          brandColor: Color(0xFF18181B),
          darkBrandColor: Color(0xFFF4F4F5),
          tiktokDualTone: true,
        ),
      UnlockServiceId.maxHbo => const _BrandSpec(
          slug: 'hbo',
          brandColor: Color(0xFF5822B4),
          darkBrandColor: Color(0xFFA78BFA),
        ),
      UnlockServiceId.spotify => const _BrandSpec(
          slug: 'spotify',
          brandColor: Color(0xFF1DB954),
        ),
    };
    return ServiceBrandIcon._spec(key: key, spec: spec, size: size);
  }

  /// Exposes the matched brand SVG slug for unit tests.
  static String? slugForRule(String type, String payload, String target) =>
      _matchRuleSpec(type, payload, target).slug;

  /// Exposes the configured SVG slug for a [BuiltInRuleCategory] for asset checks.
  static String? slugForCategory(BuiltInRuleCategory c) =>
      _specForCategory(c).slug;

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
    final p = payload.trim().toLowerCase();
    final t = type.toUpperCase();
    final targetLower = target.trim().toLowerCase();

    // Tokenize on domain/rule separators so short labels like 'x.com', 't.co',
    // 'line', or 'pt' never falsely match substrings like 'netflix.com' or 'microsoft.com'.
    final tokens = p.split(RegExp(r'[^a-z0-9]+')).where((s) => s.isNotEmpty).toSet();

    bool domainIs(List<String> domains) =>
        domains.any((d) => p == d || p.endsWith('.$d'));
    bool hasToken(List<String> keys) => keys.any(tokens.contains);
    bool hasSub(List<String> keys) => keys.any((k) => p.contains(k));

    if (hasSub(['openai', 'chatgpt', 'oaistatic', 'oaiusercontent'])) {
      return _specForCategory(BuiltInRuleCategory.openai);
    }
    if (hasSub(['claude', 'anthropic'])) {
      return _specForCategory(BuiltInRuleCategory.anthropic);
    }
    if (hasSub(['gemini', 'aistudio']) || hasToken(['bard'])) {
      return _specForCategory(BuiltInRuleCategory.gemini);
    }
    if (hasToken(['cursor']) || domainIs(['cursor.sh', 'cursor.com'])) {
      return _specForCategory(BuiltInRuleCategory.xaiPerplexityCursor);
    }
    if (hasSub(['perplexity'])) {
      return const _BrandSpec(slug: 'perplexity', brandColor: Color(0xFF1FB8CD));
    }
    if (hasSub(['huggingface'])) {
      return _specForCategory(BuiltInRuleCategory.aiServices);
    }
    if (hasSub(['telegram', 'tdesktop']) || domainIs(['t.me', 'telegra.ph'])) {
      return _specForCategory(BuiltInRuleCategory.telegram);
    }
    if (hasSub(['discord'])) {
      return _specForCategory(BuiltInRuleCategory.discord);
    }
    if (hasSub(['netflix', 'nflx'])) {
      return _specForCategory(BuiltInRuleCategory.netflix);
    }
    if (hasSub(['youtube', 'googlevideo']) || domainIs(['youtu.be'])) {
      return _specForCategory(BuiltInRuleCategory.youtube);
    }
    if (hasSub(['twitter', 'twimg']) || domainIs(['x.com', 't.co'])) {
      return _specForCategory(BuiltInRuleCategory.twitterSocial);
    }
    if (hasSub(['reddit', 'redd.it'])) {
      return const _BrandSpec(slug: 'reddit', brandColor: Color(0xFFFF4500));
    }
    if (hasSub(['whatsapp'])) {
      return const _BrandSpec(slug: 'whatsapp', brandColor: Color(0xFF25D366));
    }
    if (hasSub(['instagram', 'cdninstagram'])) {
      return const _BrandSpec(slug: 'instagram', brandColor: Color(0xFFE4405F));
    }
    if (hasSub(['facebook', 'fbcdn']) || hasToken(['meta'])) {
      return _specForCategory(BuiltInRuleCategory.metaSocial);
    }
    if (domainIs(['line.me', 'line-apps.com', 'line-scdn.net']) ||
        hasToken(['line'])) {
      return _specForCategory(BuiltInRuleCategory.lineAndOtherSocial);
    }
    if (hasSub(['disney', 'primevideo']) || hasToken(['hbo', 'hbomax'])) {
      return _specForCategory(BuiltInRuleCategory.disneyAndHbo);
    }
    if (hasSub(['spotify', 'scdn.co'])) {
      return _specForCategory(BuiltInRuleCategory.spotifyAndTwitch);
    }
    if (hasSub(['twitch'])) {
      return const _BrandSpec(slug: 'twitch', brandColor: Color(0xFF9146FF));
    }
    if (hasSub(['tiktok', 'byteoversea', 'musical.ly'])) {
      return _specForCategory(BuiltInRuleCategory.tiktok);
    }
    if (hasSub(['pixiv', 'pximg', 'bahamut', 'gamer.com.tw'])) {
      return _specForCategory(BuiltInRuleCategory.acgAndBahamut);
    }
    if (hasSub(['github', 'githubusercontent'])) {
      return _specForCategory(BuiltInRuleCategory.githubDev);
    }
    if (hasSub(['docker'])) {
      return const _BrandSpec(slug: 'docker', brandColor: Color(0xFF2496ED));
    }
    if (hasSub(['google', 'gstatic', 'gmail', 'googleapis'])) {
      return _specForCategory(BuiltInRuleCategory.google);
    }
    if (hasSub(['cloudflare'])) {
      return _specForCategory(BuiltInRuleCategory.cloudflareAndScholar);
    }
    if (domainIs(['tailscale.com', 'ts.net']) ||
        hasSub(['tailscale', 'headscale'])) {
      return const _BrandSpec(
        slug: 'tailscale',
        brandColor: Color(0xFF18181B),
        darkBrandColor: Color(0xFFF4F4F5),
      );
    }
    if (hasSub(['apple', 'icloud', 'mzstatic', 'itunes'])) {
      return _specForCategory(BuiltInRuleCategory.appleGlobal);
    }
    if (hasSub(['microsoft', 'windows', 'onedrive', 'office', 'xbox']) ||
        hasToken(['bing', 'msn'])) {
      return _specForCategory(BuiltInRuleCategory.microsoftGlobal);
    }
    if (hasSub(['steam', 'steampowered'])) {
      return _specForCategory(BuiltInRuleCategory.steamAndGames);
    }
    if (hasSub(['epicgames'])) {
      return const _BrandSpec(
        slug: 'epicgames',
        brandColor: Color(0xFF18181B),
        darkBrandColor: Color(0xFFF4F4F5),
      );
    }
    if (hasSub(['playstation', 'sony'])) {
      return const _BrandSpec(
        slug: 'playstation',
        brandColor: Color(0xFF003791),
        darkBrandColor: Color(0xFF60A5FA),
      );
    }
    if (hasSub(['nintendo'])) {
      return const _BrandSpec(slug: 'nintendo', brandColor: Color(0xFFE60012));
    }
    if (hasSub(['riotgames', 'valorant', 'leagueoflegends']) ||
        hasToken(['riot'])) {
      return const _BrandSpec(slug: 'riotgames', brandColor: Color(0xFFEB0029));
    }
    if (hasSub(['nvidia'])) {
      return const _BrandSpec(slug: 'nvidia', brandColor: Color(0xFF76B900));
    }
    if (hasSub(['paypal'])) {
      return _specForCategory(BuiltInRuleCategory.financeAndCrypto);
    }
    if (hasSub(['binance', 'coinbase']) || hasToken(['okx', 'crypto'])) {
      return const _BrandSpec(slug: 'binance', brandColor: Color(0xFFF0B90B));
    }
    if (hasSub(['amazon']) || hasToken(['aws'])) {
      return _specForCategory(BuiltInRuleCategory.amazonAndSpeedtest);
    }
    if (hasSub(['speedtest', 'ookla'])) {
      return const _BrandSpec(slug: 'speedtest', brandColor: Color(0xFF0EA5E9));
    }
    if (hasSub(['bilibili', 'bilivideo', 'hdslb'])) {
      return _specForCategory(BuiltInRuleCategory.domesticMedia);
    }
    if (hasSub(['wechat', 'weixin'])) {
      return const _BrandSpec(slug: 'wechat', brandColor: Color(0xFF07C160));
    }
    if (hasSub(['weibo', 'sina'])) {
      return const _BrandSpec(slug: 'sinaweibo', brandColor: Color(0xFFE6162D));
    }
    if (hasSub(['netease']) || domainIs(['163.com'])) {
      return const _BrandSpec(
        slug: 'neteasecloudmusic',
        brandColor: Color(0xFFD43C33),
      );
    }
    if (hasSub(['baidu'])) {
      return const _BrandSpec(
        slug: 'baidu',
        brandColor: Color(0xFF2932E1),
        darkBrandColor: Color(0xFF60A5FA),
      );
    }
    if (hasSub(['bittorrent', 'torrent', 'tracker']) || hasToken(['pt', 'bt'])) {
      return _specForCategory(BuiltInRuleCategory.btPtDirect);
    }
    if (targetLower.contains('reject') ||
        hasSub(['adblock', 'adguard', 'category-ads']) ||
        hasToken(['ads', 'ad'])) {
      return _specForCategory(BuiltInRuleCategory.adBlock);
    }
    if (hasToken(['private', 'lan', 'local']) ||
        p.startsWith('192.168.') ||
        p.startsWith('10.') ||
        p.startsWith('127.')) {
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
