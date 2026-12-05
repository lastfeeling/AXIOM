import 'dart:math' as math;

import 'package:flutter/foundation.dart' show clampDouble, listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/l10n/app_i18n.dart';
import '../../models/app_settings.dart';
import '../../ui/adaptive_modal.dart';
import '../settings/settings_subscreens.dart';

/// FlClash-inspired Theme & Appearance Customization screen:
/// - Mobile (`width < 720`): live interactive phone preview, 3-tier Liquid Glass,
///   floating/docked bottom navigation bar selector.
/// - Desktop (`width >= 720`): live Windows desktop window preview, clean desktop
///   window backdrop toggle (Solid / Frosted), zero mobile bottom-bar clutter.
class ThemeScreen extends ConsumerWidget {
  const ThemeScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings =
        ref.watch(uiCoreStateProvider.select((s) => s.data.settings));
    final notifier = ref.read(appStateProvider.notifier);
    final isDesktop = MediaQuery.sizeOf(context).width >= 720;

    final list = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            embedded ? 28 : 16,
            embedded ? 20 : 8,
            embedded ? 28 : 16,
            40,
          ),
          children: [
            if (embedded) ...[
              Text(
                tr('Appearance'),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 16),
            ],
            if (!isDesktop) ...[
              _ThemeLivePreviewCard(settings: settings),
              const SizedBox(height: 20),
            ],
            SettingsSection(
              children: [
                SettingsNavRow(
                  icon: Icons.language_rounded,
                  title: tr('Language'),
                  showChevron: false,
                  trailingWidget: SegmentedButton<AppLanguage>(
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity:
                          VisualDensity(horizontal: -2, vertical: -3),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    segments: [
                      ButtonSegment<AppLanguage>(
                        value: AppLanguage.en,
                        label: Text(AppLanguage.en.nativeLabel),
                      ),
                      ButtonSegment<AppLanguage>(
                        value: AppLanguage.zh,
                        label: Text(AppLanguage.zh.nativeLabel),
                      ),
                    ],
                    selected: {settings.language},
                    onSelectionChanged: (v) {
                      if (v.isEmpty) return;
                      HapticFeedback.selectionClick();
                      notifier.updateSettings(
                        settings.copyWith(language: v.first),
                      );
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            _ThemeModeSection(
              settings: settings,
              isDesktop: isDesktop,
              onChanged: (pref) => notifier.updateSettings(
                settings.copyWith(themePreference: pref),
              ),
            ),
            const SizedBox(height: 20),
            _PureBlackSection(
              settings: settings,
              isDesktop: isDesktop,
              onChanged: (pure) => notifier.updateSettings(
                settings.copyWith(pureBlack: pure),
              ),
            ),
            const SizedBox(height: 20),
            _PrimaryColorSection(
              settings: settings,
              onUpdate: notifier.updateSettings,
            ),
            const SizedBox(height: 20),
            if (isDesktop)
              _DesktopBackdropSection(
                settings: settings,
                onChanged: (enabled) => notifier.updateSettings(
                  settings.copyWith(
                    liquidGlassMode:
                        enabled ? LiquidGlassMode.ultra : LiquidGlassMode.none,
                  ),
                ),
              )
            else ...[
              _LiquidGlassSection(
                settings: settings,
                onChanged: (mode) => notifier.updateSettings(
                  settings.copyWith(liquidGlassMode: mode),
                ),
              ),
              const SizedBox(height: 20),
              _NavigationBarSection(
                settings: settings,
                onChanged: (floating) => notifier.updateSettings(
                  settings.copyWith(floatingNavBar: floating),
                ),
              ),
            ],
            const SizedBox(height: 20),
            SettingsSection(
              title: tr('Node Display'),
              children: [
                SettingsNavRow(
                  icon: Icons.view_agenda_outlined,
                  title: tr('Node List'),
                  showChevron: false,
                  trailingWidget: SegmentedButton<NodeListLayout>(
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity(horizontal: -2, vertical: -3),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    segments: [
                      ButtonSegment<NodeListLayout>(
                        value: NodeListLayout.standard,
                        label: Text(NodeListLayout.standard.shortLabel),
                      ),
                      ButtonSegment<NodeListLayout>(
                        value: NodeListLayout.spacious,
                        label: Text(NodeListLayout.spacious.shortLabel),
                      ),
                    ],
                    selected: {settings.nodeListLayout},
                    onSelectionChanged: (v) {
                      if (v.isEmpty) return;
                      HapticFeedback.selectionClick();
                      notifier.updateSettings(
                        settings.copyWith(nodeListLayout: v.first),
                      );
                    },
                  ),
                ),
                SettingsSwitchRow(
                  icon: Icons.label_outline_rounded,
                  title: tr('Show Node Source'),
                  value: settings.showNodeSource,
                  onChanged: (v) => notifier.updateSettings(
                    settings.copyWith(showNodeSource: v),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            _TextScaleSection(
              settings: settings,
              onUpdate: notifier.updateSettings,
            ),
          ],
        ),
      ),
    );

    if (embedded) return list;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Appearance'))),
      body: list,
    );
  }
}

// =============================================================================
// Section Header & FlClash-style Grouped Choice Card
// =============================================================================

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.icon,
    required this.label,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 4, right: 4, bottom: 8),
      child: Row(
        children: [
          Icon(icon, size: 17, color: scheme.onSurfaceVariant),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              label,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurfaceVariant,
                  ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class _ChoiceOption<T> {
  const _ChoiceOption({
    required this.value,
    required this.label,
    this.subtitle,
    this.leading,
  });

  final T value;
  final String label;
  final String? subtitle;
  final Widget? leading;
}

class _GroupedChoiceCard<T> extends StatelessWidget {
  const _GroupedChoiceCard({
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final T value;
  final List<_ChoiceOption<T>> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    return Material(
      color: cardBg,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (int i = 0; i < options.length; i++) ...[
            _GroupedChoiceTile<T>(
              option: options[i],
              selected: options[i].value == value,
              onTap: () {
                HapticFeedback.selectionClick();
                onChanged(options[i].value);
              },
            ),
            if (i < options.length - 1)
              Divider(
                height: 0.6,
                thickness: 0.6,
                indent: options[i].leading != null ? 68 : 16,
                endIndent: 16,
                color: scheme.onSurface.withValues(alpha: 0.08),
              ),
          ],
        ],
      ),
    );
  }
}

class _GroupedChoiceTile<T> extends StatelessWidget {
  const _GroupedChoiceTile({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final _ChoiceOption<T> option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            if (option.leading != null) ...[
              option.leading!,
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    option.label,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: scheme.onSurface,
                    ),
                  ),
                  if (option.subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      option.subtitle!,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            AnimatedOpacity(
              duration: const Duration(milliseconds: 160),
              opacity: selected ? 1.0 : 0.0,
              child: Icon(
                Icons.check_rounded,
                size: 20,
                color: scheme.primary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// 1. Interactive Live Phone Preview
// =============================================================================

class _ColorSchemeTween extends Tween<ColorScheme> {
  _ColorSchemeTween({super.end});

  @override
  ColorScheme lerp(double t) => ColorScheme.lerp(begin!, end!, t);
}

class _ThemeLivePreviewCard extends StatefulWidget {
  const _ThemeLivePreviewCard({required this.settings});

  final AppSettings settings;

  @override
  State<_ThemeLivePreviewCard> createState() => _ThemeLivePreviewCardState();
}

class _ThemeLivePreviewCardState extends State<_ThemeLivePreviewCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _slide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  );
  late final CurvedAnimation _slideCurve = CurvedAnimation(
    parent: _slide,
    curve: Curves.easeOutCubic,
  );
  int _selected = 0;
  int? _previous;

  Future<void> _select(int index) async {
    if (index == _selected) return;
    HapticFeedback.selectionClick();
    setState(() {
      _previous = _selected;
      _selected = index;
    });
    await _slide.forward(from: 0).orCancel.catchError((_) {});
    if (mounted && _selected == index) {
      setState(() => _previous = null);
    }
  }

  @override
  void dispose() {
    _slideCurve.dispose();
    _slide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    final hostScheme = Theme.of(context).colorScheme;
    final brightness = switch (settings.themePreference) {
      ThemePreference.light => Brightness.light,
      ThemePreference.dark => Brightness.dark,
      ThemePreference.system => MediaQuery.platformBrightnessOf(context),
    };
    final previewScheme = MifanTheme.buildColorScheme(
      seedColor: settings.primaryColor,
      brightness: brightness,
      style: settings.colorStyle,
      pureBlack: settings.pureBlack,
    );
    final floatingBar = settings.floatingNavBar;
    final glassMode = settings.effectiveLiquidGlassMode;

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 22),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: MifanSurfaceLevel.card.colorOf(hostScheme),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Container(
        width: 168,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(26),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(
                alpha: hostScheme.brightness == Brightness.dark ? 0.36 : 0.12,
              ),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: AspectRatio(
          aspectRatio: 9 / 16.5,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(26),
            child: TweenAnimationBuilder<ColorScheme>(
              tween: _ColorSchemeTween(end: previewScheme),
              duration: const Duration(milliseconds: 260),
              builder: (_, animatedScheme, _) => AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                child: AnimatedBuilder(
                  key: ValueKey((floatingBar, glassMode)),
                  animation: _slideCurve,
                  builder: (_, _) => _AxiomMiniScreen(
                    colorScheme: animatedScheme,
                    floatingBar: floatingBar,
                    glassMode: glassMode,
                    selected: _selected,
                    previous: _previous,
                    progress: _previous == null ? 1.0 : _slideCurve.value,
                    onSelect: _select,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// 1b. Desktop Backdrop Thumbnail Primitives (Windows / macOS / Linux)
// =============================================================================

class _MiniDesktopWindow extends StatelessWidget {
  const _MiniDesktopWindow({
    required this.colorScheme,
    this.translucent = false,
    this.compact = false,
  });

  final ColorScheme colorScheme;
  final bool translucent;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final isDark = colorScheme.brightness == Brightness.dark;
    final pageBg = MifanSurfaceLevel.page.colorOf(colorScheme);
    final cardBg = MifanSurfaceLevel.card.colorOf(colorScheme);
    final blockBg = MifanSurfaceLevel.block.colorOf(colorScheme);
    final sidebarBg = isDark ? colorScheme.surfaceContainerLow : cardBg;
    final muted = colorScheme.onSurfaceVariant.withValues(alpha: 0.35);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: pageBg,
        gradient: translucent
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.lerp(pageBg, colorScheme.primary, isDark ? 0.08 : 0.06)!,
                  pageBg,
                ],
              )
            : null,
        border: Border.all(
          color: colorScheme.onSurface.withValues(alpha: 0.10),
          width: compact ? 0.6 : 1.0,
        ),
      ),
      child: Row(
        children: [
          // Mini Desktop Sidebar
          Container(
            width: compact ? 15 : 68,
            color: sidebarBg,
            padding: EdgeInsets.all(compact ? 2.5 : 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  height: compact ? 3.5 : 11,
                  decoration: BoxDecoration(
                    color: colorScheme.primary,
                    borderRadius: BorderRadius.circular(compact ? 1.5 : 4),
                  ),
                ),
                SizedBox(height: compact ? 2.5 : 8),
                for (int i = 0; i < (compact ? 2 : 4); i++) ...[
                  Container(
                    height: compact ? 2.5 : 9,
                    decoration: BoxDecoration(
                      color: i == 0
                          ? colorScheme.primary.withValues(alpha: 0.22)
                          : muted.withValues(alpha: 0.30),
                      borderRadius: BorderRadius.circular(compact ? 1.2 : 4),
                    ),
                  ),
                  SizedBox(height: compact ? 2 : 4),
                ],
                const Spacer(),
                Container(
                  height: compact ? 4 : 18,
                  decoration: BoxDecoration(
                    color: blockBg,
                    borderRadius: BorderRadius.circular(compact ? 1.5 : 5),
                  ),
                ),
              ],
            ),
          ),
          // Mini Desktop Content Area
          Expanded(
            child: Padding(
              padding: EdgeInsets.all(compact ? 3.5 : 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!compact) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        for (int i = 0; i < 3; i++) ...[
                          Container(
                            width: 7,
                            height: 2.2,
                            margin: const EdgeInsets.only(left: 5),
                            decoration: BoxDecoration(
                              color: muted,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                  ],
                  // Mini Hero Status Strip
                  Container(
                    height: compact ? 7 : 26,
                    padding: EdgeInsets.symmetric(horizontal: compact ? 2 : 7),
                    decoration: BoxDecoration(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(compact ? 2.5 : 7),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: compact ? 3 : 6,
                          height: compact ? 3 : 6,
                          decoration: const BoxDecoration(
                            color: Color(0xFF10B981),
                            shape: BoxShape.circle,
                          ),
                        ),
                        SizedBox(width: compact ? 2 : 6),
                        Expanded(
                          child: Container(
                            height: compact ? 2 : 5,
                            decoration: BoxDecoration(
                              color: muted,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ),
                        SizedBox(width: compact ? 2 : 6),
                        Container(
                          width: compact ? 6 : 24,
                          height: compact ? 4 : 12,
                          decoration: BoxDecoration(
                            color: colorScheme.primary,
                            borderRadius: BorderRadius.circular(compact ? 2 : 4),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: compact ? 3 : 8),
                  // Mini 3-column Node Grid
                  Expanded(
                    child: GridView.count(
                      physics: const NeverScrollableScrollPhysics(),
                      crossAxisCount: compact ? 2 : 3,
                      mainAxisSpacing: compact ? 2.5 : 6,
                      crossAxisSpacing: compact ? 2.5 : 6,
                      childAspectRatio: compact ? 1.5 : 2.0,
                      children: [
                        for (int i = 0; i < (compact ? 4 : 6); i++)
                          Container(
                            decoration: BoxDecoration(
                              color: i == 0
                                  ? colorScheme.primary.withValues(alpha: 0.18)
                                  : cardBg,
                              borderRadius:
                                  BorderRadius.circular(compact ? 2 : 6),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DesktopBackdropSection extends StatelessWidget {
  const _DesktopBackdropSection({
    required this.settings,
    required this.onChanged,
  });

  final AppSettings settings;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(
          icon: Icons.blur_on_rounded,
          label: tr('Window Backdrop'),
        ),
        _GroupedChoiceCard<bool>(
          value: settings.liquidGlassEnabled,
          onChanged: onChanged,
          options: [
            _ChoiceOption(
              value: false,
              label: tr('Solid Surface'),
              leading: _MiniDesktopThumb(
                child: _MiniDesktopWindow(
                  colorScheme: scheme,
                  translucent: false,
                  compact: true,
                ),
              ),
            ),
            _ChoiceOption(
              value: true,
              label: tr('Frosted Acrylic'),
              leading: _MiniDesktopThumb(
                child: _MiniDesktopWindow(
                  colorScheme: scheme,
                  translucent: true,
                  compact: true,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _MiniDesktopThumb extends StatelessWidget {
  const _MiniDesktopThumb({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 48,
      height: 32,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: child,
      ),
    );
  }
}

// =============================================================================
// 2. Theme Mode / Pure Black / Liquid Glass / Navigation Bar Sections
// =============================================================================

class _ThemeModeSection extends StatelessWidget {
  const _ThemeModeSection({
    required this.settings,
    required this.isDesktop,
    required this.onChanged,
  });

  final AppSettings settings;
  final bool isDesktop;
  final ValueChanged<ThemePreference> onChanged;

  @override
  Widget build(BuildContext context) {
    final lightScheme = MifanTheme.buildColorScheme(
      seedColor: settings.primaryColor,
      brightness: Brightness.light,
      style: settings.colorStyle,
    );
    final darkScheme = MifanTheme.buildColorScheme(
      seedColor: settings.primaryColor,
      brightness: Brightness.dark,
      style: settings.colorStyle,
      pureBlack: settings.pureBlack,
    );
    final Widget light = isDesktop
        ? _MiniDesktopWindow(
            colorScheme: lightScheme,
            translucent: settings.liquidGlassEnabled,
            compact: true,
          )
        : _AxiomMiniScreen(
            colorScheme: lightScheme,
            floatingBar: settings.floatingNavBar,
            glassMode: settings.effectiveLiquidGlassMode,
          );
    final Widget dark = isDesktop
        ? _MiniDesktopWindow(
            colorScheme: darkScheme,
            translucent: settings.liquidGlassEnabled,
            compact: true,
          )
        : _AxiomMiniScreen(
            colorScheme: darkScheme,
            floatingBar: settings.floatingNavBar,
            glassMode: settings.effectiveLiquidGlassMode,
          );

    Widget wrapThumb(Widget child) =>
        isDesktop ? _MiniDesktopThumb(child: child) : _MiniScreenThumb(screen: child);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(
          icon: Icons.wb_sunny_outlined,
          label: tr('Theme Mode'),
        ),
        _GroupedChoiceCard<ThemePreference>(
          value: settings.themePreference,
          onChanged: onChanged,
          options: [
            _ChoiceOption(
              value: ThemePreference.system,
              label: ThemePreference.system.displayName,
              leading: wrapThumb(_MiniSplitScreen(light: light, dark: dark)),
            ),
            _ChoiceOption(
              value: ThemePreference.light,
              label: ThemePreference.light.displayName,
              leading: wrapThumb(light),
            ),
            _ChoiceOption(
              value: ThemePreference.dark,
              label: ThemePreference.dark.displayName,
              leading: wrapThumb(dark),
            ),
          ],
        ),
      ],
    );
  }
}

class _PureBlackSection extends StatelessWidget {
  const _PureBlackSection({
    required this.settings,
    required this.isDesktop,
    required this.onChanged,
  });

  final AppSettings settings;
  final bool isDesktop;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget thumb(bool pureBlack) {
      final scheme = MifanTheme.buildColorScheme(
        seedColor: settings.primaryColor,
        brightness: Brightness.dark,
        style: settings.colorStyle,
        pureBlack: pureBlack,
      );
      if (isDesktop) {
        return _MiniDesktopThumb(
          child: _MiniDesktopWindow(
            colorScheme: scheme,
            translucent: settings.liquidGlassEnabled,
            compact: true,
          ),
        );
      }
      return _MiniScreenThumb(
        screen: _AxiomMiniScreen(
          colorScheme: scheme,
          floatingBar: settings.floatingNavBar,
          glassMode: settings.effectiveLiquidGlassMode,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(
          icon: Icons.contrast_rounded,
          label: tr('Pure Black OLED'),
        ),
        _GroupedChoiceCard<bool>(
          value: settings.pureBlack,
          onChanged: onChanged,
          options: [
            _ChoiceOption(
              value: false,
              label: tr('Standard'),
              leading: thumb(false),
            ),
            _ChoiceOption(
              value: true,
              label: tr('Pure Black'),
              leading: thumb(true),
            ),
          ],
        ),
      ],
    );
  }
}

class _LiquidGlassSection extends StatelessWidget {
  const _LiquidGlassSection({
    required this.settings,
    required this.onChanged,
  });

  final AppSettings settings;
  final ValueChanged<LiquidGlassMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget thumb(LiquidGlassMode mode) => _MiniScreenThumb(
          screen: _AxiomMiniScreen(
            colorScheme: scheme,
            floatingBar: true,
            glassMode: mode,
            selected: 1,
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(
          icon: Icons.blur_on_rounded,
          label: tr('Liquid Glass'),
        ),
        _GroupedChoiceCard<LiquidGlassMode>(
          value: settings.effectiveLiquidGlassMode,
          onChanged: onChanged,
          options: [
            for (final mode in LiquidGlassMode.values)
              _ChoiceOption(
                value: mode,
                label: mode.displayName,
                leading: thumb(mode),
              ),
          ],
        ),
      ],
    );
  }
}

class _NavigationBarSection extends StatelessWidget {
  const _NavigationBarSection({
    required this.settings,
    required this.onChanged,
  });

  final AppSettings settings;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(
          icon: Icons.layers_outlined,
          label: tr('Navigation Bar'),
        ),
        _GroupedChoiceCard<bool>(
          value: settings.floatingNavBar,
          onChanged: onChanged,
          options: [
            _ChoiceOption(
              value: true,
              label: tr('Floating'),
              leading: _MiniScreenThumb(
                screen: _AxiomMiniScreen(
                  colorScheme: scheme,
                  floatingBar: true,
                  glassMode: settings.effectiveLiquidGlassMode,
                ),
              ),
            ),
            _ChoiceOption(
              value: false,
              label: tr('Docked'),
              leading: _MiniScreenThumb(
                screen: _AxiomMiniScreen(
                  colorScheme: scheme,
                  floatingBar: false,
                  glassMode: LiquidGlassMode.none,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// =============================================================================
// 3. Theme Color Swatches + 4 Color Styles + 3-Tab iOS Palette Sheet
// =============================================================================

class _PrimaryColorSection extends StatelessWidget {
  const _PrimaryColorSection({
    required this.settings,
    required this.onUpdate,
  });

  final AppSettings settings;
  final Future<void> Function(AppSettings next) onUpdate;

  bool get _isDefault =>
      settings.primaryColorValue == kDefaultPrimaryColorValue &&
      listEquals(settings.customPrimaryColors, kDefaultPrimaryColors) &&
      settings.colorStyle == ThemeColorStyle.vivid;

  Future<void> _reset(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Reset Theme Colors')),
        content: Text(
          tr(
            'Restore default color swatches, classic blue accent, and Vivid style.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Reset')),
          ),
        ],
      ),
    );
    if (ok == true) {
      await onUpdate(
        settings.copyWith(
          primaryColorValue: kDefaultPrimaryColorValue,
          customPrimaryColors: kDefaultPrimaryColors,
          colorStyle: ThemeColorStyle.vivid,
        ),
      );
    }
  }

  Future<void> _openPaletteSheet(
    BuildContext context, {
    required Color initialColor,
    required String title,
    required Future<void> Function(int argb) onConfirmed,
  }) async {
    final picked = await showAdaptiveModal<int>(
      context: context,
      desktopMaxWidth: 420,
      builder: (_) => _CustomColorPickerSheet(
        title: title,
        initialColor: initialColor,
        settings: settings,
      ),
    );
    if (picked != null) {
      await onConfirmed(picked);
    }
  }

  Future<void> _showSwatchMenu(BuildContext context, int colorValue) async {
    final action = await showAdaptiveModal<String>(
      context: context,
      desktopMaxWidth: 320,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: Color(colorValue),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      _colorToHex(Color(colorValue)),
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: Text(tr('Edit Color')),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  onTap: () => Navigator.pop(ctx, 'edit'),
                ),
                if (settings.customPrimaryColors.length > 1)
                  ListTile(
                    leading: Icon(Icons.delete_outline, color: scheme.error),
                    title: Text(
                      tr('Delete Color'),
                      style: TextStyle(color: scheme.error),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    onTap: () => Navigator.pop(ctx, 'delete'),
                  ),
              ],
            ),
          ),
        );
      },
    );

    if (!context.mounted || action == null) return;
    if (action == 'edit') {
      await _openPaletteSheet(
        context,
        initialColor: Color(colorValue),
        title: tr('Edit Accent Color'),
        onConfirmed: (edited) async {
          final list = List<int>.from(settings.customPrimaryColors);
          final idx = list.indexOf(colorValue);
          if (idx == -1 || edited == colorValue) return;
          if (list.contains(edited)) {
            list.removeAt(idx);
          } else {
            list[idx] = edited;
          }
          await onUpdate(
            settings.copyWith(
              customPrimaryColors: list,
              primaryColorValue: settings.primaryColorValue == colorValue
                  ? edited
                  : settings.primaryColorValue,
            ),
          );
        },
      );
    } else if (action == 'delete') {
      final list = List<int>.from(settings.customPrimaryColors)
        ..remove(colorValue);
      if (list.isEmpty) return;
      final nextPrimary = settings.primaryColorValue == colorValue
          ? (list.contains(kDefaultPrimaryColorValue)
              ? kDefaultPrimaryColorValue
              : list.first)
          : settings.primaryColorValue;
      await onUpdate(
        settings.copyWith(
          customPrimaryColors: list,
          primaryColorValue: nextPrimary,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    final blockBg = MifanSurfaceLevel.block.colorOf(scheme);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(
          icon: Icons.palette_outlined,
          label: tr('Accent Color'),
          trailing: !_isDefault
              ? TextButton.icon(
                  onPressed: () => _reset(context),
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: Text(
                    tr('Reset'),
                    style: const TextStyle(fontSize: 12.5),
                  ),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                )
              : null,
        ),
        // Swatch Card (clean, zero hint clutter)
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(20),
          ),
          child: LayoutBuilder(
            builder: (_, constraints) {
              const cell = 44.0;
              const minGap = 6.0;
              final width = constraints.maxWidth;
              final cols = math.max(
                1,
                ((width + minGap) / (cell + minGap)).floor(),
              );
              final gap = cols > 1
                  ? ((width - cols * cell) / (cols - 1)).floorToDouble()
                  : 0.0;
              return Wrap(
                spacing: gap,
                runSpacing: 8,
                children: [
                  for (final colorVal in settings.customPrimaryColors)
                    _ColorSwatchCircle(
                      color: Color(colorVal),
                      selected: colorVal == settings.primaryColorValue,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        onUpdate(
                          settings.copyWith(primaryColorValue: colorVal),
                        );
                      },
                      onLongPress: () => _showSwatchMenu(context, colorVal),
                    ),
                  Tooltip(
                    message: tr('Custom Accent Color'),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => _openPaletteSheet(
                        context,
                        initialColor: settings.primaryColor,
                        title: tr('Custom Color'),
                        onConfirmed: (picked) async {
                          final list =
                              List<int>.from(settings.customPrimaryColors);
                          if (!list.contains(picked)) {
                            list.add(picked);
                          }
                          await onUpdate(
                            settings.copyWith(
                              customPrimaryColors: list,
                              primaryColorValue: picked,
                            ),
                          );
                        },
                      ),
                      child: SizedBox.square(
                        dimension: cell,
                        child: Center(
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: blockBg,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.add_rounded,
                              size: 20,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 16),
        _SectionHeader(
          icon: Icons.tonality_rounded,
          label: tr('Color Style'),
        ),
        // Compact 4-Style Selector (FlClash vivid / tinted / soft / monochrome)
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<ThemeColorStyle>(
            showSelectedIcon: false,
            segments: [
              for (final style in ThemeColorStyle.values)
                ButtonSegment(
                  value: style,
                  label: Text(style.displayName),
                ),
            ],
            selected: {settings.colorStyle},
            onSelectionChanged: (s) {
              HapticFeedback.selectionClick();
              onUpdate(settings.copyWith(colorStyle: s.first));
            },
          ),
        ),
      ],
    );
  }
}

class _ColorSwatchCircle extends StatelessWidget {
  const _ColorSwatchCircle({
    required this.color,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
  });

  final Color color;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final checkColor =
        ThemeData.estimateBrightnessForColor(color) == Brightness.dark
            ? Colors.white
            : Colors.black;
    return SizedBox.square(
      dimension: 44,
      child: GestureDetector(
        onSecondaryTapUp: (_) => onLongPress(),
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            child: Stack(
              alignment: Alignment.center,
              children: [
                AnimatedOpacity(
                  opacity: selected ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 180),
                  child: Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: color, width: 2.5),
                    ),
                  ),
                ),
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                AnimatedScale(
                  scale: selected ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutBack,
                  child: Icon(
                    Icons.check_rounded,
                    size: 18,
                    color: checkColor,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// 4. Text Scale Factor Section (FlClash Aa Preview + Stepped Slider)
// =============================================================================

class _TextScaleSection extends StatefulWidget {
  const _TextScaleSection({
    required this.settings,
    required this.onUpdate,
  });

  final AppSettings settings;
  final Future<void> Function(AppSettings next) onUpdate;

  @override
  State<_TextScaleSection> createState() => _TextScaleSectionState();
}

class _TextScaleSectionState extends State<_TextScaleSection> {
  static const double _min = 0.80;
  static const double _max = 1.40;
  static const int _divisions = 12;

  double? _draft;

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    final scheme = Theme.of(context).colorScheme;
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    final blockBg = MifanSurfaceLevel.block.colorOf(scheme);

    final scale = _draft ??
        (settings.customTextScaleEnabled ? settings.textScaleFactor : 1.0)
            .clamp(_min, _max)
            .toDouble();
    final percent = '${(scale * 100).round()}%';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(
          icon: Icons.text_fields_rounded,
          label: tr('Text Scale'),
          trailing: settings.customTextScaleEnabled &&
                  (settings.textScaleFactor - 1.0).abs() > 0.01
              ? TextButton.icon(
                  onPressed: () {
                    setState(() => _draft = null);
                    widget.onUpdate(settings.copyWith(textScaleFactor: 1.0));
                  },
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: Text(
                    tr('Reset'),
                    style: const TextStyle(fontSize: 12.5),
                  ),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                )
              : null,
        ),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: false, label: Text(tr('System'))),
              ButtonSegment(value: true, label: Text(tr('Custom'))),
            ],
            selected: {settings.customTextScaleEnabled},
            onSelectionChanged: (s) {
              setState(() => _draft = null);
              widget.onUpdate(
                settings.copyWith(customTextScaleEnabled: s.first),
              );
            },
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: AnimatedSize(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.topLeft,
                      child: MediaQuery(
                        data: MediaQuery.of(context).copyWith(
                          textScaler: TextScaler.linear(scale),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Aa',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              tr('Text size preview'),
                              style: TextStyle(
                                fontSize: 13,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: blockBg,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      percent,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              MediaQuery.withNoTextScaling(
                child: Row(
                  children: [
                    Text(
                      'A',
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    Expanded(
                      child: Slider(
                        min: _min,
                        max: _max,
                        divisions: _divisions,
                        value: scale,
                        label: percent,
                        onChanged: settings.customTextScaleEnabled
                            ? (v) => setState(() => _draft = v)
                            : null,
                        onChangeEnd: (v) {
                          setState(() => _draft = null);
                          widget.onUpdate(
                            settings.copyWith(textScaleFactor: v),
                          );
                        },
                      ),
                    ),
                    Text(
                      'A',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// =============================================================================
// 5. FlClash 3-Tab iOS Custom Color Picker Bottom Sheet (Grid / Spectrum / HSV)
// =============================================================================

enum _PaletteTab { grid, spectrum, sliders }

class _CustomColorPickerSheet extends StatefulWidget {
  const _CustomColorPickerSheet({
    required this.title,
    required this.initialColor,
    required this.settings,
  });

  final String title;
  final Color initialColor;
  final AppSettings settings;

  @override
  State<_CustomColorPickerSheet> createState() =>
      _CustomColorPickerSheetState();
}

class _CustomColorPickerSheetState extends State<_CustomColorPickerSheet> {
  late Color _color = widget.initialColor;
  late HSVColor _hsv = HSVColor.fromColor(widget.initialColor);
  late final TextEditingController _hexController = TextEditingController(
    text: _colorToHex(widget.initialColor).substring(1),
  );
  _PaletteTab _tab = _PaletteTab.grid;

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  void _setColor(Color next, {bool updateHex = true, bool updateHsv = true}) {
    setState(() {
      _color = next;
      if (updateHsv) {
        _hsv = HSVColor.fromColor(next);
      }
      if (updateHex) {
        final digits = _colorToHex(next).substring(1);
        _hexController.value = TextEditingValue(
          text: digits,
          selection: TextSelection.collapsed(offset: digits.length),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cardBg = MifanSurfaceLevel.card.colorOf(scheme);
    final lightScheme = MifanTheme.buildColorScheme(
      seedColor: _color,
      brightness: Brightness.light,
      style: widget.settings.colorStyle,
    );
    final darkScheme = MifanTheme.buildColorScheme(
      seedColor: _color,
      brightness: Brightness.dark,
      style: widget.settings.colorStyle,
      pureBlack: widget.settings.pureBlack,
    );

    Widget mini(ColorScheme cs) => SizedBox(
          width: 68,
          height: 92,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: FittedBox(
              child: SizedBox(
                width: 96,
                height: 130,
                child: _AxiomMiniScreen(
                  colorScheme: cs,
                  floatingBar: widget.settings.floatingNavBar,
                  glassMode: widget.settings.effectiveLiquidGlassMode,
                ),
              ),
            ),
          ),
        );

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.55,
      maxChildSize: 0.94,
      expand: false,
      builder: (context, scrollController) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
            child: Row(
              children: [
                Text(
                  widget.title,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: () => Navigator.pop(context, _color.toARGB32()),
                  icon: const Icon(Icons.check_rounded, size: 18),
                  label: Text(tr('Apply')),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              controller: scrollController,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                // Dual Light + Dark Mini Preview + Hex Input
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    children: [
                      mini(lightScheme),
                      const SizedBox(width: 10),
                      mini(darkScheme),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 18,
                                  height: 18,
                                  decoration: BoxDecoration(
                                    color: _color,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  tr('HEX Color'),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: _hexController,
                              autocorrect: false,
                              textCapitalization: TextCapitalization.characters,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                              decoration: const InputDecoration(
                                prefixText: '#',
                                hintText: '007AFF',
                                isDense: true,
                              ),
                              inputFormatters: [
                                FilteringTextInputFormatter.allow(
                                  RegExp('[0-9a-fA-F]'),
                                ),
                                LengthLimitingTextInputFormatter(6),
                                TextInputFormatter.withFunction(
                                  (_, v) => v.copyWith(
                                    text: v.text.toUpperCase(),
                                  ),
                                ),
                              ],
                              onChanged: (text) {
                                if (text.length == 6) {
                                  final parsed = int.tryParse(text, radix: 16);
                                  if (parsed != null) {
                                    _setColor(
                                      Color(0xFF000000 | parsed),
                                      updateHex: false,
                                    );
                                  }
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // 3-Tab Segmented Control
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<_PaletteTab>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: _PaletteTab.grid,
                        label: Text(tr('Grid')),
                      ),
                      ButtonSegment(
                        value: _PaletteTab.spectrum,
                        label: Text(tr('Spectrum')),
                      ),
                      ButtonSegment(
                        value: _PaletteTab.sliders,
                        label: Text(tr('Sliders')),
                      ),
                    ],
                    selected: {_tab},
                    onSelectionChanged: (s) => setState(() => _tab = s.first),
                  ),
                ),
                const SizedBox(height: 16),

                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: switch (_tab) {
                    _PaletteTab.grid => _IosColorGrid(
                        selected: _color,
                        onPicked: (c) => _setColor(c),
                      ),
                    _PaletteTab.spectrum => _SpectrumPad(
                        color: _color,
                        onPicked: (c) => _setColor(c),
                      ),
                    _PaletteTab.sliders => _HsvGradientSliders(
                        hsv: _hsv,
                        onChanged: (nextHsv) {
                          setState(() => _hsv = nextHsv);
                          _setColor(nextHsv.toColor(), updateHsv: false);
                        },
                      ),
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _IosColorGrid extends StatelessWidget {
  const _IosColorGrid({required this.selected, required this.onPicked});

  static const List<double> _hues = [
    205.0,
    225.0,
    255.0,
    285.0,
    315.0,
    345.0,
    10.0,
    32.0,
    52.0,
    78.0,
    115.0,
    158.0,
  ];
  static const List<double> _lightnesses = [
    0.22,
    0.30,
    0.38,
    0.46,
    0.53,
    0.61,
    0.69,
    0.77,
    0.85,
  ];

  static final List<List<Color>> _rows = [
    [
      for (int col = 0; col < _hues.length; col++)
        HSLColor.fromAHSL(1.0, 0.0, 0.0, 1.0 - col / (_hues.length - 1))
            .toColor(),
    ],
    for (final l in _lightnesses)
      [
        for (final h in _hues) HSLColor.fromAHSL(1.0, h, 0.90, l).toColor(),
      ],
  ];

  final Color selected;
  final ValueChanged<Color> onPicked;

  @override
  Widget build(BuildContext context) {
    final cols = _hues.length;
    final rows = _rows.length;
    return AspectRatio(
      aspectRatio: cols / rows,
      child: _TouchPickArea(
        onPicked: (pos, size) {
          final col = (pos.dx / size.width * cols).floor().clamp(0, cols - 1);
          final row = (pos.dy / size.height * rows).floor().clamp(0, rows - 1);
          onPicked(_rows[row][col]);
        },
        child: CustomPaint(
          painter: _ColorGridPainter(rows: _rows, selected: selected),
        ),
      ),
    );
  }
}

class _ColorGridPainter extends CustomPainter {
  const _ColorGridPainter({required this.rows, required this.selected});

  final List<List<Color>> rows;
  final Color selected;

  @override
  void paint(Canvas canvas, Size size) {
    final cellW = size.width / rows.first.length;
    final cellH = size.height / rows.length;
    canvas.save();
    canvas.clipRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(14)),
    );
    final fillPaint = Paint()..isAntiAlias = false;
    Rect? activeRect;
    for (int r = 0; r < rows.length; r++) {
      for (int c = 0; c < rows[r].length; c++) {
        final rect = Rect.fromLTWH(c * cellW, r * cellH, cellW, cellH);
        final color = rows[r][c];
        canvas.drawRect(rect, fillPaint..color = color);
        if (color.toARGB32() == selected.toARGB32()) {
          activeRect = rect;
        }
      }
    }
    if (activeRect != null) {
      final ringColor =
          ThemeData.estimateBrightnessForColor(selected) == Brightness.dark
              ? Colors.white
              : Colors.black;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          activeRect.deflate(1.5),
          const Radius.circular(4),
        ),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.0
          ..color = ringColor,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ColorGridPainter oldDelegate) =>
      oldDelegate.selected != selected;
}

class _SpectrumPad extends StatefulWidget {
  const _SpectrumPad({required this.color, required this.onPicked});

  final Color color;
  final ValueChanged<Color> onPicked;

  @override
  State<_SpectrumPad> createState() => _SpectrumPadState();
}

class _SpectrumPadState extends State<_SpectrumPad> {
  ({Offset frac, Color color})? _picked;

  Offset _positionOf(Color c) {
    final p = _picked;
    if (p != null && p.color.toARGB32() == c.toARGB32()) return p.frac;
    final hsl = HSLColor.fromColor(c);
    return Offset(hsl.hue / 360.0, 1.0 - hsl.lightness);
  }

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 6 / 5,
      child: _TouchPickArea(
        onPicked: (pos, size) {
          final frac = Offset(pos.dx / size.width, pos.dy / size.height);
          final color = HSLColor.fromAHSL(
            1.0,
            clampDouble(frac.dx * 360.0, 0.0, 359.99),
            1.0,
            (1.0 - frac.dy).clamp(0.0, 1.0),
          ).toColor();
          _picked = (frac: frac, color: color);
          widget.onPicked(color);
        },
        child: CustomPaint(
          painter: _SpectrumPadPainter(
            color: widget.color,
            position: _positionOf(widget.color),
          ),
        ),
      ),
    );
  }
}

class _SpectrumPadPainter extends CustomPainter {
  const _SpectrumPadPainter({required this.color, required this.position});

  static final List<Color> _hueStops = [
    for (int h = 0; h <= 360; h += 60)
      HSLColor.fromAHSL(1.0, (h % 360).toDouble(), 1.0, 0.5).toColor(),
  ];

  final Color color;
  final Offset position;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(14));
    canvas.drawRRect(
      rrect,
      Paint()..shader = LinearGradient(colors: _hueStops).createShader(rect),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white,
            Color(0x00FFFFFF),
            Color(0x00000000),
            Colors.black,
          ],
          stops: [0.0, 0.5, 0.5, 1.0],
        ).createShader(rect),
    );
    _paintColorThumb(
      canvas,
      Offset(position.dx * size.width, position.dy * size.height),
      13.0,
      color,
    );
  }

  @override
  bool shouldRepaint(covariant _SpectrumPadPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.position != position;
}

class _HsvGradientSliders extends StatelessWidget {
  const _HsvGradientSliders({
    required this.hsv,
    required this.onChanged,
  });

  static final List<Color> _hueColors = [
    for (int h = 0; h <= 360; h += 60)
      HSVColor.fromAHSV(1.0, (h % 360).toDouble(), 1.0, 1.0).toColor(),
  ];

  final HSVColor hsv;
  final ValueChanged<HSVColor> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = hsv.toColor();
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
      decoration: BoxDecoration(
        color: MifanSurfaceLevel.card.colorOf(scheme),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: [
          _GradientTrackSlider(
            label: tr('Hue'),
            valueLabel: '${hsv.hue.round()}°',
            fraction: hsv.hue / 360.0,
            thumbColor: hsv.withSaturation(1.0).withValue(1.0).toColor(),
            colors: _hueColors,
            onChanged: (t) => onChanged(hsv.withHue((t * 360.0).clamp(0, 359.9))),
          ),
          const SizedBox(height: 18),
          _GradientTrackSlider(
            label: tr('Saturation'),
            valueLabel: '${(hsv.saturation * 100).round()}%',
            fraction: hsv.saturation,
            thumbColor: color,
            colors: [
              hsv.withSaturation(0.0).toColor(),
              hsv.withSaturation(1.0).toColor(),
            ],
            onChanged: (t) => onChanged(hsv.withSaturation(t)),
          ),
          const SizedBox(height: 18),
          _GradientTrackSlider(
            label: tr('Brightness'),
            valueLabel: '${(hsv.value * 100).round()}%',
            fraction: hsv.value,
            thumbColor: color,
            colors: [
              hsv.withValue(0.0).toColor(),
              hsv.withValue(1.0).toColor(),
            ],
            onChanged: (t) => onChanged(hsv.withValue(t)),
          ),
        ],
      ),
    );
  }
}

class _GradientTrackSlider extends StatelessWidget {
  const _GradientTrackSlider({
    required this.label,
    required this.valueLabel,
    required this.fraction,
    required this.thumbColor,
    required this.colors,
    required this.onChanged,
  });

  final String label;
  final String valueLabel;
  final double fraction;
  final Color thumbColor;
  final List<Color> colors;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            Text(
              valueLabel,
              style: TextStyle(
                fontSize: 13,
                color: scheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 28,
          child: _TouchPickArea(
            onPicked: (pos, size) {
              const r = 14.0;
              final travel = math.max(1.0, size.width - r * 2);
              onChanged(((pos.dx - r) / travel).clamp(0.0, 1.0));
            },
            child: CustomPaint(
              painter: _GradientBarPainter(
                fraction: fraction,
                colors: colors,
                thumbColor: thumbColor,
                outlineColor: scheme.outlineVariant,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _GradientBarPainter extends CustomPainter {
  const _GradientBarPainter({
    required this.fraction,
    required this.colors,
    required this.thumbColor,
    required this.outlineColor,
  });

  final double fraction;
  final List<Color> colors;
  final Color thumbColor;
  final Color outlineColor;

  @override
  void paint(Canvas canvas, Size size) {
    const trackH = 20.0;
    const thumbR = 13.5;
    final top = (size.height - trackH) * 0.5;
    final rect = Rect.fromLTWH(0, top, size.width, trackH);
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(10));
    canvas.drawRRect(
      rrect,
      Paint()
        ..shader = LinearGradient(colors: colors).createShader(
          Rect.fromLTWH(thumbR, top, math.max(1, size.width - thumbR * 2), trackH),
        ),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = outlineColor.withValues(alpha: 0.55),
    );
    final cx = thumbR + math.max(0, size.width - thumbR * 2) * fraction;
    _paintColorThumb(canvas, Offset(cx, size.height * 0.5), thumbR, thumbColor);
  }

  @override
  bool shouldRepaint(covariant _GradientBarPainter oldDelegate) =>
      oldDelegate.fraction != fraction ||
      oldDelegate.thumbColor != thumbColor ||
      !listEquals(oldDelegate.colors, colors);
}

void _paintColorThumb(Canvas canvas, Offset center, double radius, Color color) {
  canvas.drawCircle(
    center.translate(0, 1),
    radius,
    Paint()
      ..color = Colors.black.withValues(alpha: 0.26)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
  );
  canvas.drawCircle(center, radius, Paint()..color = Colors.white);
  canvas.drawCircle(center, radius - 3.0, Paint()..color = color);
}

class _ImmediatePanRecognizer extends PanGestureRecognizer {
  _ImmediatePanRecognizer({super.debugOwner});

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

class _TouchPickArea extends StatelessWidget {
  const _TouchPickArea({required this.onPicked, required this.child});

  final void Function(Offset pos, Size size) onPicked;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (_, constraints) {
        final size = constraints.biggest;
        void emit(Offset local) => onPicked(
              Offset(
                clampDouble(local.dx, 0, size.width),
                clampDouble(local.dy, 0, size.height),
              ),
              size,
            );
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          child: RawGestureDetector(
            behavior: HitTestBehavior.opaque,
            gestures: {
              _ImmediatePanRecognizer:
                  GestureRecognizerFactoryWithHandlers<_ImmediatePanRecognizer>(
                () => _ImmediatePanRecognizer(debugOwner: this),
                (r) => r
                  ..onDown = ((d) => emit(d.localPosition))
                  ..onUpdate = ((d) => emit(d.localPosition)),
              ),
            },
            child: child,
          ),
        );
      },
    );
  }
}

// =============================================================================
// 6. MiniScreen & MiniScreenThumb (FlClash-inspired Live Vector Preview)
// =============================================================================

class _MiniScreenThumb extends StatelessWidget {
  const _MiniScreenThumb({required this.screen});

  static const Size _screenSize = Size(96, 128);
  static const double _shownHeight = 66;
  static const double _height = 30;

  final Widget screen;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _height,
      width: _height * _screenSize.width / _shownHeight,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: FittedBox(
          child: SizedBox(
            width: _screenSize.width,
            height: _shownHeight,
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.bottomCenter,
                minHeight: _screenSize.height,
                maxHeight: _screenSize.height,
                child: screen,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniSplitScreen extends StatelessWidget {
  const _MiniSplitScreen({required this.light, required this.dark});

  final Widget light;
  final Widget dark;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        light,
        ClipPath(clipper: _DiagonalSplitClipper(), child: dark),
      ],
    );
  }
}

class _DiagonalSplitClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) {
    return Path()
      ..moveTo(size.width * 0.70, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(size.width * 0.30, size.height)
      ..close();
  }

  @override
  bool shouldReclip(covariant _DiagonalSplitClipper oldClipper) => false;
}

class _AxiomMiniScreen extends StatelessWidget {
  const _AxiomMiniScreen({
    required this.colorScheme,
    required this.floatingBar,
    required this.glassMode,
    this.selected = 0,
    this.previous,
    this.progress = 1.0,
    this.onSelect,
  });

  final ColorScheme colorScheme;
  final bool floatingBar;
  final LiquidGlassMode glassMode;
  final int selected;
  final int? previous;
  final double progress;
  final ValueChanged<int>? onSelect;

  @override
  Widget build(BuildContext context) {
    final sketch = SizedBox.expand(
      child: CustomPaint(
        painter: _AxiomMiniScreenPainter(
          colorScheme: colorScheme,
          floatingBar: floatingBar,
          glassMode: glassMode,
          selected: selected,
          previous: previous,
          progress: progress,
        ),
      ),
    );
    final selectCb = onSelect;
    if (selectCb == null) return sketch;

    return LayoutBuilder(
      builder: (_, constraints) {
        final size = constraints.biggest;
        final unit = size.width / 20;
        final margin = unit * 1.4;
        final barH = floatingBar ? unit * 3.2 : unit * 3.6;
        final barRect = floatingBar
            ? Rect.fromLTWH(
                margin,
                size.height - margin - barH,
                size.width - margin * 2,
                barH,
              )
            : Rect.fromLTWH(0, size.height - barH, size.width, barH);
        return Stack(
          children: [
            sketch,
            Positioned.fromRect(
              rect: barRect,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (int i = 0; i < 4; i++)
                    Expanded(
                      child: MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => selectCb(i),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _AxiomMiniScreenPainter extends CustomPainter {
  const _AxiomMiniScreenPainter({
    required this.colorScheme,
    required this.floatingBar,
    required this.glassMode,
    required this.selected,
    required this.previous,
    required this.progress,
  });

  final ColorScheme colorScheme;
  final bool floatingBar;
  final LiquidGlassMode glassMode;
  final int selected;
  final int? previous;
  final double progress;

  bool get _isGlass => floatingBar && glassMode != LiquidGlassMode.none;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.width / 20;
    final margin = unit * 1.4;
    final barH = floatingBar ? unit * 3.2 : unit * 3.6;
    final barRect = floatingBar
        ? Rect.fromLTWH(
            margin,
            size.height - margin - barH,
            size.width - margin * 2,
            barH,
          )
        : Rect.fromLTWH(0, size.height - barH, size.width, barH);

    _paintScene(canvas, size, unit, margin, floatingBar ? 0 : barH);

    final dockFill = MifanSurfaceLevel.floatingOf(colorScheme).colorOf(colorScheme);
    if (_isGlass) {
      _paintGlassDock(canvas, size, barRect, unit, margin);
    } else if (floatingBar) {
      final rrect =
          RRect.fromRectAndRadius(barRect, Radius.circular(barRect.height * 0.5));
      canvas.drawRRect(
        rrect.shift(Offset(0, unit * 0.25)),
        Paint()
          ..color = Colors.black.withValues(alpha: 0.14)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, unit * 0.5),
      );
      canvas.drawRRect(rrect, Paint()..color = dockFill);
    } else {
      canvas.drawRect(barRect, Paint()..color = dockFill);
      canvas.drawLine(
        barRect.topLeft,
        barRect.topRight,
        Paint()
          ..color = colorScheme.onSurface.withValues(alpha: 0.10)
          ..strokeWidth = 0.6,
      );
    }

    _paintDockTabs(canvas, barRect, unit);
  }

  void _paintScene(
    Canvas canvas,
    Size size,
    double unit,
    double margin,
    double pageBottom, {
    MaskFilter? blur,
  }) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = MifanSurfaceLevel.page.colorOf(colorScheme),
    );
    canvas.save();
    canvas.clipRect(Offset.zero & size, doAntiAlias: false);

    final prev = previous;
    if (prev == null) {
      _paintMiniPage(canvas, size, unit, margin, pageBottom, selected, 0, blur: blur);
    } else {
      final dir = prev > selected ? -1.0 : 1.0;
      _paintMiniPage(
        canvas,
        size,
        unit,
        margin,
        pageBottom,
        prev,
        -dir * size.width * progress,
        blur: blur,
      );
      _paintMiniPage(
        canvas,
        size,
        unit,
        margin,
        pageBottom,
        selected,
        dir * size.width * (1.0 - progress),
        blur: blur,
      );
    }
    canvas.restore();
  }

  void _paintGlassDock(
    Canvas canvas,
    Size size,
    Rect bar,
    double unit,
    double margin,
  ) {
    final isDark = colorScheme.brightness == Brightness.dark;
    final rrect = RRect.fromRectAndRadius(bar, Radius.circular(bar.height * 0.5));
    final pillPath = Path()..addRRect(rrect);

    // Outside-only ambient shadow
    canvas
      ..save()
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(bar.inflate(unit * 2.5))
          ..addPath(pillPath, Offset.zero),
      )
      ..drawRRect(
        rrect.shift(Offset(0, unit * 0.3)),
        Paint()
          ..color = Colors.black.withValues(alpha: isDark ? 0.28 : 0.12)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, unit * 0.6),
      )
      ..restore();

    // Frosted mini-backdrop clipped strictly to pill
    canvas
      ..save()
      ..clipPath(pillPath);
    _paintScene(
      canvas,
      size,
      unit,
      margin,
      0,
      blur: MaskFilter.blur(BlurStyle.normal, unit * 0.42),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = isDark
            ? const Color(0xFF242832).withValues(alpha: 0.52)
            : const Color(0xFFF6F6F9).withValues(alpha: 0.62),
    );
    // Rim sheen (extra subtle cyan/amber prism hint when Ultra)
    final isUltra = glassMode == LiquidGlassMode.ultra;
    canvas.drawRRect(
      rrect.deflate(unit * 0.08),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = unit * 0.16
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isUltra
              ? [
                  Colors.white.withValues(alpha: isDark ? 0.45 : 0.85),
                  colorScheme.primary.withValues(alpha: 0.28),
                  Colors.white.withValues(alpha: isDark ? 0.35 : 0.72),
                ]
              : [
                  Colors.white.withValues(alpha: isDark ? 0.30 : 0.68),
                  Colors.white.withValues(alpha: 0.08),
                  Colors.white.withValues(alpha: isDark ? 0.22 : 0.52),
                ],
        ).createShader(bar),
    );
    canvas.restore();
  }

  void _paintDockTabs(Canvas canvas, Rect bar, double unit) {
    final cell = bar.width / 4;
    final isDark = colorScheme.brightness == Brightness.dark;
    final indicatorColor = _isGlass
        ? colorScheme.onSurface.withValues(alpha: isDark ? 0.15 : 0.085)
        : (isDark
            ? colorScheme.surfaceContainerHighest
            : MifanSurfaceLevel.inset.colorOf(colorScheme));

    for (int i = 0; i < 4; i++) {
      final center = Offset(bar.left + cell * (i + 0.5), bar.center.dy);
      final iconCenter = center.translate(0, -unit * 0.38);
      final isSel = i == selected;
      if (isSel) {
        final indRect = floatingBar
            ? Rect.fromCenter(
                center: center,
                width: cell - unit * 0.45,
                height: bar.height - unit * 0.45,
              )
            : Rect.fromCenter(
                center: iconCenter,
                width: unit * 2.6,
                height: unit * 1.4,
              );
        canvas.drawRRect(
          RRect.fromRectAndRadius(indRect, Radius.circular(indRect.height * 0.5)),
          Paint()..color = indicatorColor,
        );
      }
      final ink = isSel ? colorScheme.primary : colorScheme.onSurfaceVariant;
      canvas.drawCircle(iconCenter, unit * 0.42, Paint()..color = ink);
      final labelRect = Rect.fromCenter(
        center: center.translate(0, unit * 0.76),
        width: unit * 1.65,
        height: unit * 0.32,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(labelRect, Radius.circular(unit * 0.16)),
        Paint()..color = isSel ? ink : ink.withValues(alpha: 0.55),
      );
    }
  }

  void _paintMiniPage(
    Canvas canvas,
    Size size,
    double unit,
    double margin,
    double pageBottom,
    int pageIndex,
    double dx, {
    MaskFilter? blur,
  }) {
    final cardColor = MifanSurfaceLevel.card.colorOf(colorScheme);
    final blockColor = MifanSurfaceLevel.block.colorOf(colorScheme);
    final textColor = colorScheme.onSurface.withValues(alpha: 0.72);
    final subColor = colorScheme.onSurfaceVariant.withValues(alpha: 0.38);

    final content = Rect.fromLTRB(
      dx + margin,
      margin,
      dx + size.width - margin,
      size.height - pageBottom,
    );
    final w = content.width / unit;

    Rect r(double x, double y, double rw, double rh) => Rect.fromLTWH(
          content.left + x * unit,
          content.top + y * unit,
          rw * unit,
          rh * unit,
        );

    void drawCard(Rect rect, Color color, {double radius = 1.1}) {
      final p = Paint()..color = color;
      if (blur != null) p.maskFilter = blur;
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(radius * unit)),
        p,
      );
    }

    void pill(double x, double y, double pw, double ph, Color color) {
      drawCard(r(x, y, pw, ph), color, radius: ph * 0.5);
    }

    void dot(double x, double y, double rad, Color color) {
      final p = Paint()..color = color;
      if (blur != null) p.maskFilter = blur;
      canvas.drawCircle(
        Offset(content.left + x * unit, content.top + y * unit),
        rad * unit,
        p,
      );
    }

    canvas.save();
    canvas.clipRect(content, doAntiAlias: false);

    // Header bar
    pill(0, 0.4, 6.2, 1.0, textColor);
    dot(w - 0.9, 0.9, 0.85, cardColor);
    var y = 2.5;

    switch (pageIndex % 4) {
      case 0: // Dashboard: Hero + Uniform 2-col Policy Grid
        final hero = r(0, y, w, 5.8);
        drawCard(hero, cardColor);
        dot(w - 2.6, y + 2.9, 1.65, colorScheme.primary);
        pill(w - 3.1, y + 2.4, 1.0, 1.0, colorScheme.onPrimary);
        pill(1.0, y + 1.1, 4.2, 0.75, subColor);
        pill(1.0, y + 2.4, 6.8, 1.0, textColor);
        pill(1.0, y + 4.1, 4.6, 0.7, colorScheme.primary.withValues(alpha: 0.7));
        y += 6.5;

        // Uniform 2-column policy group card
        final gridCard = r(0, y, w, 12.2);
        drawCard(gridCard, cardColor);
        pill(1.0, y + 0.9, 4.8, 0.75, textColor);
        final colW = (w - 2.6) / 2;
        for (int row = 0; row < 3; row++) {
          for (int col = 0; col < 2; col++) {
            final tx = 1.0 + col * (colW + 0.6);
            final ty = y + 2.3 + row * 3.1;
            final isSel = row == 0 && col == 0;
            drawCard(
              r(tx, ty, colW, 2.5),
              isSel
                  ? colorScheme.primary.withValues(alpha: 0.16)
                  : blockColor,
              radius: 0.7,
            );
            pill(
              tx + 0.5,
              ty + 0.55,
              colW - 1.4,
              0.55,
              isSel ? colorScheme.primary : textColor,
            );
            pill(
              tx + 0.5,
              ty + 1.5,
              2.2,
              0.42,
              isSel ? colorScheme.primary : subColor,
            );
          }
        }
      case 1: // Subscriptions (runs full height under glass dock!)
        for (int i = 0; i < 6; i++) {
          drawCard(r(0, y, w, 4.4), cardColor);
          dot(1.4, y + 1.5, 0.65, i == 0 ? colorScheme.primary : blockColor);
          pill(2.6, y + 1.0, 6.4, 0.75, textColor);
          pill(2.6, y + 2.1, 4.2, 0.55, subColor);
          pill(1.0, y + 3.2, w - 2.0, 0.45, blockColor);
          pill(
            1.0,
            y + 3.2,
            (w - 2.0) * (0.28 + (i % 3) * 0.22),
            0.45,
            colorScheme.primary,
          );
          y += 5.1;
        }
      case 2: // Routing & DNS
        drawCard(r(0, y, w, 3.0), cardColor);
        final segW = (w - 1.6) / 3;
        for (int i = 0; i < 3; i++) {
          pill(
            0.5 + i * (segW + 0.3),
            y + 0.65,
            segW,
            1.7,
            i == 0 ? colorScheme.primary : blockColor,
          );
        }
        y += 3.8;
        for (int i = 0; i < 5; i++) {
          drawCard(r(0, y, w, 3.6), cardColor);
          pill(1.0, y + 1.0, 5.6, 0.7, textColor);
          pill(1.0, y + 2.1, 8.2, 0.55, subColor);
          pill(w - 3.0, y + 1.15, 2.1, 1.2, i.isEven ? colorScheme.primary : blockColor);
          y += 4.3;
        }
      default: // Settings
        for (int i = 0; i < 6; i++) {
          drawCard(r(0, y, w, 3.3), cardColor);
          dot(1.4, y + 1.65, 0.6, colorScheme.primary.withValues(alpha: 0.85));
          pill(2.6, y + 1.25, 6.2, 0.8, textColor);
          pill(w - 3.0, y + 1.05, 2.2, 1.2, i.isEven ? colorScheme.primary : blockColor);
          y += 4.0;
        }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AxiomMiniScreenPainter oldDelegate) =>
      oldDelegate.colorScheme != colorScheme ||
      oldDelegate.floatingBar != floatingBar ||
      oldDelegate.glassMode != glassMode ||
      oldDelegate.selected != selected ||
      oldDelegate.previous != previous ||
      oldDelegate.progress != progress;
}

String _colorToHex(Color color) {
  final argb = color.toARGB32();
  final rgb = (argb & 0x00FFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();
  return '#$rgb';
}
