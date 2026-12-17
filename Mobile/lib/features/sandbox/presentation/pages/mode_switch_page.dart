import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/sandbox/app_mode.dart';
import '../../../../core/sandbox/sandbox_store.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';

/// Hidden screen (login logo, held for 3 s): pick where the app gets its data, and wipe the sandbox data.
class ModeSwitchPage extends StatefulWidget {
  const ModeSwitchPage({super.key});

  @override
  State<ModeSwitchPage> createState() => _ModeSwitchPageState();
}

class _ModeSwitchPageState extends State<ModeSwitchPage> {
  final _controller = sl<AppModeController>();
  late AppMode _selected = _controller.value;
  late final _url = TextEditingController(text: _controller.localUrl);
  final _formKey = GlobalKey<FormState>();
  bool _busy = false;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    if (_selected == AppMode.local && !_formKey.currentState!.validate()) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    final authBloc = context.read<AuthBloc>();

    final changed = _selected != _controller.value ||
        (_selected == AppMode.local &&
            AppModeController.normalizeUrl(_url.text) != _controller.localUrl);
    await _controller.switchTo(_selected, localUrl: _selected == AppMode.local ? _url.text : null);
    authBloc.add(const AuthErrorDismissed());
    router.pop();
    messenger.showSnackBar(SnackBar(
      content: Text(changed ? '${_selected.label} mode is on.' : 'Nothing changed.'),
    ));
  }

  Future<void> _reset() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reset sandbox data?'),
        content: const Text(
          'This deletes every sandbox account, wallet, transaction and bet stored on this phone. '
          'It cannot be undone. Live server data is not touched.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete everything'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    await sl<SandboxStore>().reset();
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Sandbox data was reset.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('App mode')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppTheme.screenPadding),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Choose where the app gets its data. You can only change this while logged out. '
                    'Each mode has its own accounts: log in again after switching.',
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 16),
                  _ModeOption(
                    icon: Icons.cloud_outlined,
                    title: 'Live server',
                    description: 'Real accounts, wallets and bets from the BlockBet backend.',
                    selected: _selected == AppMode.live,
                    onTap: _busy ? null : () => setState(() => _selected = AppMode.live),
                  ),
                  const SizedBox(height: 12),
                  _ModeOption(
                    icon: Icons.computer_outlined,
                    title: 'Local server',
                    description: 'The backend running on your computer (development).',
                    selected: _selected == AppMode.local,
                    onTap: _busy ? null : () => setState(() => _selected = AppMode.local),
                  ),
                  if (_selected == AppMode.local) ...[
                    const SizedBox(height: 12),
                    Form(
                      key: _formKey,
                      child: TextFormField(
                        controller: _url,
                        enabled: !_busy,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          labelText: 'Local server address',
                          helperMaxLines: 4,
                          helperText: 'Android emulator: http://10.0.2.2:8080\n'
                              'Real phone: http://<your computer\'s Wi-Fi IP>:8080 '
                              '(same Wi-Fi, port 8080 open in the firewall)',
                        ),
                        validator: (value) => AppModeController.isValidLocalUrl(value ?? '')
                            ? null
                            : 'Enter an http(s) address, e.g. http://192.168.1.10:8080',
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  _ModeOption(
                    icon: Icons.science_outlined,
                    title: 'Sandbox',
                    description: 'Everything runs on this phone with mock data: no server, no internet. '
                        'Sign up first, then log in with that account.',
                    selected: _selected == AppMode.sandbox,
                    onTap: _busy ? null : () => setState(() => _selected = AppMode.sandbox),
                  ),
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: _busy ? null : _apply,
                    child: const Text('Apply'),
                  ),
                  const SizedBox(height: 32),
                  Text('Sandbox data', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Text(
                    'Remove all sandbox accounts and their data from this phone.',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(foregroundColor: theme.colorScheme.error),
                    onPressed: _busy ? null : _reset,
                    icon: const Icon(Icons.delete_outline_rounded),
                    label: const Text('Reset sandbox data'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ModeOption extends StatelessWidget {
  const _ModeOption({
    required this.icon,
    required this.title,
    required this.description,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String description;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: title,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected ? scheme.primary : scheme.outlineVariant,
              width: selected ? 2 : 1,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: selected ? scheme.primary : scheme.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      description,
                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              if (selected) Icon(Icons.check_circle_rounded, color: scheme.primary),
            ],
          ),
        ),
      ),
    );
  }
}
