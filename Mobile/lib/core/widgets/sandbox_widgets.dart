import 'package:flutter/material.dart';

import '../di/injection.dart';
import '../sandbox/app_mode.dart';

/// Rebuilds [builder] with `true` while the app runs in sandbox mode.
class SandboxModeBuilder extends StatelessWidget {
  const SandboxModeBuilder({super.key, required this.builder});

  final Widget Function(BuildContext context, bool isSandbox) builder;

  @override
  Widget build(BuildContext context) {
    if (!sl.isRegistered<AppModeController>()) return builder(context, false);
    return ValueListenableBuilder<AppMode>(
      valueListenable: sl<AppModeController>(),
      builder: (context, mode, _) => builder(context, mode == AppMode.sandbox),
    );
  }
}

/// A small "Sandbox" tag, shown only in sandbox mode.
class SandboxChip extends StatelessWidget {
  const SandboxChip({super.key});

  @override
  Widget build(BuildContext context) {
    return SandboxModeBuilder(
      builder: (context, isSandbox) {
        if (!isSandbox) return const SizedBox.shrink();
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
              Icon(Icons.science_outlined, size: 14, color: scheme.onTertiaryContainer),
              const SizedBox(width: 6),
              Text(
                'Sandbox mode',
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

/// A thin strip above the bottom navigation while in sandbox mode, so nobody mistakes mock data for real data.
class SandboxBanner extends StatelessWidget {
  const SandboxBanner({super.key});

  @override
  Widget build(BuildContext context) {
    return SandboxModeBuilder(
      builder: (context, isSandbox) {
        if (!isSandbox) return const SizedBox.shrink();
        final scheme = Theme.of(context).colorScheme;
        return Material(
          color: scheme.tertiaryContainer,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.science_outlined, size: 14, color: scheme.onTertiaryContainer),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'Sandbox mode · mock data kept on this phone',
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
