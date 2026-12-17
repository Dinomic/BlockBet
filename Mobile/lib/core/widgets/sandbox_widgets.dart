import 'package:flutter/material.dart';

import '../di/injection.dart';
import '../sandbox/app_mode.dart';

/// Rebuilds [builder] with the current [AppMode] (live when the controller is not registered, e.g. in tests).
class AppModeBuilder extends StatelessWidget {
  const AppModeBuilder({super.key, required this.builder});

  final Widget Function(BuildContext context, AppMode mode, String localUrl) builder;

  @override
  Widget build(BuildContext context) {
    if (!sl.isRegistered<AppModeController>()) {
      return builder(context, AppMode.live, AppModeController.defaultLocalUrl);
    }
    final controller = sl<AppModeController>();
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => builder(context, controller.value, controller.localUrl),
    );
  }
}

/// A small tag on the login screen, shown only when the app is not on the live server.
class ModeChip extends StatelessWidget {
  const ModeChip({super.key});

  @override
  Widget build(BuildContext context) {
    return AppModeBuilder(
      builder: (context, mode, _) {
        if (mode == AppMode.live) return const SizedBox.shrink();
        final scheme = Theme.of(context).colorScheme;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: scheme.tertiaryContainer,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_icon(mode), size: 14, color: scheme.onTertiaryContainer),
              const SizedBox(width: 6),
              Text(
                mode == AppMode.sandbox ? 'Sandbox mode' : 'Local server',
                style: Theme.of(context)
                    .textTheme
                    .labelMedium
                    ?.copyWith(color: scheme.onTertiaryContainer),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A thin strip above the bottom navigation when not on the live server, so nobody mistakes mock or
/// local data for real data.
class ModeBanner extends StatelessWidget {
  const ModeBanner({super.key});

  @override
  Widget build(BuildContext context) {
    return AppModeBuilder(
      builder: (context, mode, localUrl) {
        if (mode == AppMode.live) return const SizedBox.shrink();
        final scheme = Theme.of(context).colorScheme;
        final text = mode == AppMode.sandbox
            ? 'Sandbox mode · mock data kept on this phone'
            : 'Local server · $localUrl';
        return Material(
          color: scheme.tertiaryContainer,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(_icon(mode), size: 14, color: scheme.onTertiaryContainer),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    text,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context)
                        .textTheme
                        .labelSmall
                        ?.copyWith(color: scheme.onTertiaryContainer),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

IconData _icon(AppMode mode) =>
    mode == AppMode.sandbox ? Icons.science_outlined : Icons.computer_outlined;
