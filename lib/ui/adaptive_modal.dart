import 'package:flutter/material.dart';

/// Shows a crisp centered desktop [Dialog] on wide/desktop viewports (`width >= 720`)
/// and a native bottom sheet on mobile (`width < 720`).
Future<T?> showAdaptiveModal<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double desktopMaxWidth = 480,
  double desktopMaxHeightFactor = 0.84,
  bool isScrollControlled = true,
}) {
  final size = MediaQuery.sizeOf(context);
  if (size.width >= 720) {
    return showDialog<T>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        return Dialog(
          backgroundColor: isDark ? scheme.surfaceContainer : scheme.surfaceBright,
          surfaceTintColor: Colors.transparent,
          clipBehavior: Clip.antiAlias,
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(
              color: scheme.onSurface.withValues(alpha: isDark ? 0.10 : 0.07),
              width: 0.8,
            ),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: desktopMaxWidth,
              maxHeight: size.height * desktopMaxHeightFactor,
            ),
            child: builder(ctx),
          ),
        );
      },
    );
  }

  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    useSafeArea: true,
    builder: builder,
  );
}
