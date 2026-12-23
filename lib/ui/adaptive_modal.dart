import 'package:flutter/material.dart';

/// Shows a crisp centered desktop [Dialog] with subtle `0.96 -> 1.0` damped
/// scale-fade transitions on wide/desktop viewports (`width >= 720`), and a
/// native bottom sheet on mobile (`width < 720`).
Future<T?> showAdaptiveModal<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double desktopMaxWidth = 480,
  double desktopMaxHeightFactor = 0.84,
  bool isScrollControlled = true,
}) {
  final size = MediaQuery.sizeOf(context);
  if (size.width >= 720) {
    final reduceMotion =
        MediaQuery.maybeDisableAnimationsOf(context) == true;
    return showGeneralDialog<T>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black54,
      transitionDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 185),
      pageBuilder: (ctx, _, _) {
        final scheme = Theme.of(ctx).colorScheme;
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        final modalSize = MediaQuery.sizeOf(ctx);
        return SafeArea(
          child: Center(
            child: Dialog(
              backgroundColor:
                  isDark ? scheme.surfaceContainer : scheme.surfaceBright,
              surfaceTintColor: Colors.transparent,
              clipBehavior: Clip.antiAlias,
              insetPadding:
                  const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(
                  color:
                      scheme.onSurface.withValues(alpha: isDark ? 0.10 : 0.07),
                  width: 0.8,
                ),
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: desktopMaxWidth,
                  maxHeight: modalSize.height * desktopMaxHeightFactor,
                ),
                child: builder(ctx),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (ctx, animation, _, child) {
        if (reduceMotion) return child;
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.962, end: 1.0).animate(curved),
            child: child,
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
