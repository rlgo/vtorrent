import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/errors.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../state/app_providers.dart';
import '../../widgets/common.dart';

Future<void> showAboutDialog(BuildContext context) {
  return showDialog<void>(context: context, builder: (_) => const _AboutDialog());
}

class _AboutDialog extends ConsumerStatefulWidget {
  const _AboutDialog();

  @override
  ConsumerState<_AboutDialog> createState() => _AboutDialogState();
}

class _AboutDialogState extends ConsumerState<_AboutDialog> {
  int? _launchTime;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final session = ref.read(sessionProvider);
      final client = session.client;
      if (client == null || !(session.capabilities?.supportsProcessInfo ?? false)) return;
      try {
        final info = await client.processInfo();
        if (mounted) setState(() => _launchTime = (info['launch_time'] as num?)?.toInt());
      } catch (_) {}
    });
  }

  String _uptime() {
    if (_launchTime == null) return '—';
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final diff = now - _launchTime!;
    return diff >= 0 ? Fmt.duration(diff) : '—';
  }

  Future<void> _openUrl(String url) async {
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (e) {
      if (mounted) showAppSnack(context, 'Could not open browser: ${describeError(e)}', error: true);
    }
  }

  Future<void> _shutdown() async {
    final settings = ref.read(settingsProvider);
    if (settings.confirmShutdown) {
      final ok = await showConfirmDialog(
        context,
        title: 'Shut down qBittorrent?',
        message: 'This stops the qBittorrent process on the server. Any active transfers stop immediately and will not resume until qBittorrent is started again. You will need another way to start it (for example, Docker or a remote shell).',
        confirmLabel: 'Shut down server',
        destructive: true,
        checkboxLabel: 'I understand active transfers will stop',
        icon: Icons.power_settings_new_rounded,
      );
      if (!ok || !mounted) return;
    }
    await _run(() async {
      await ref.read(sessionProvider.notifier).mutate((c) => c.shutdown());
    }, success: 'Shutdown request sent');
  }

  Future<void> _rotateApiKey() async {
    final ok = await showConfirmDialog(
      context,
      title: 'Rotate Web API key?',
      message: 'The current API key stops working immediately. Any app or script using it will need the new key. Cookie-based sessions such as this one are not affected.',
      confirmLabel: 'Rotate key',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      final key = await ref.read(sessionProvider.notifier).mutate((c) => c.rotateApiKey());
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AppDialog(
          title: 'New Web API key',
          subtitle: 'Copy this key now. qBittorrent will not show it again.',
          icon: Icons.key_rounded,
          width: 540,
          actions: [
            AppButton(label: 'Copy key', icon: Icons.copy_rounded, onPressed: () => copyToClipboard(dialogContext, key, message: 'API key copied')),
            AppButton(label: 'Done', variant: AppButtonVariant.primary, onPressed: () => Navigator.of(dialogContext).pop()),
          ],
          child: SelectableText(key, style: const TextStyle(fontFamily: 'Menlo', fontSize: 13, height: 1.45)),
        ),
      );
    } catch (e) {
      if (mounted) showAppSnack(context, describeError(e), error: true);
    }
  }

  Future<void> _deleteApiKey() async {
    final ok = await showConfirmDialog(
      context,
      title: 'Delete Web API key?',
      message: 'Apps authenticating with the Web API key will lose access. Cookie and password sign-in keep working.',
      confirmLabel: 'Delete key',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await _run(() => ref.read(sessionProvider.notifier).mutate((c) => c.deleteApiKey()), success: 'Web API key deleted');
  }

  Future<void> _run(Future<void> Function() action, {String? success}) async {
    setState(() => _busy = true);
    try {
      await action();
      if (mounted && success != null) showAppSnack(context, success);
    } catch (e) {
      if (mounted) showAppSnack(context, describeError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colors = context.colors;
    final session = ref.watch(sessionProvider);
    final caps = session.capabilities;
    final profile = session.profile;

    final serverRows = <(String, String)>[
      ('qBittorrent', caps == null ? '—' : '${caps.appVersion.isEmpty ? '—' : caps.appVersion}${caps.bitness > 0 ? ' (${caps.bitness}-bit)' : ''}'),
      ('Web API', caps?.webApiVersion ?? '—'),
      ('Qt', caps?.qt.isNotEmpty == true ? caps!.qt : '—'),
      ('libtorrent', caps?.libtorrent.isNotEmpty == true ? caps!.libtorrent : '—'),
      ('Boost', caps?.boost.isNotEmpty == true ? caps!.boost : '—'),
      ('OpenSSL', caps?.openssl.isNotEmpty == true ? caps!.openssl : '—'),
      ('Server', profile?.baseUrl ?? '—'),
      ('Server uptime', _launchTime == null ? '—' : _uptime()),
    ];

    return AppDialog(
      title: 'About vTorrent',
      icon: Icons.swap_vert_rounded,
      width: 640,
      actions: [
        AppButton(label: 'Open source licenses', variant: AppButtonVariant.ghost, onPressed: () {
          Navigator.of(context).pop();
          showLicensePage(context: context, applicationName: 'vTorrent', applicationVersion: '1.0.0', applicationIcon: const Icon(Icons.swap_vert_rounded));
        }),
        AppButton(label: 'Close', variant: AppButtonVariant.primary, onPressed: () => Navigator.of(context).pop()),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFF5AA9FF), Color(0xFF37D7B0)]), borderRadius: BorderRadius.circular(13)),
                child: const Icon(Icons.swap_vert_rounded, color: Color(0xFF04111F), size: 29),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('vTorrent', style: context.texts.titleLarge?.copyWith(fontSize: 20)),
                    Text('Version 1.0.0 · Native qBittorrent desktop client', style: TextStyle(fontSize: 12.5, color: palette.muted)),
                  ],
                ),
              ),
              Pill('Flutter desktop', color: colors.primary, dense: true),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            'vTorrent is an independent, native front-end for the qBittorrent Web API. It does not include or modify qBittorrent and is not affiliated with the qBittorrent project. Transfers run entirely on your qBittorrent server.',
            style: TextStyle(fontSize: 13, height: 1.45, color: colors.onSurface.withValues(alpha: 0.9)),
          ),
          const SizedBox(height: 16),
          const SectionLabel('Connected server'),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
            decoration: BoxDecoration(color: palette.panelAlt.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(10), border: Border.all(color: palette.border)),
            child: Column(
              children: [
                for (final row in serverRows)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(width: 118, child: Text(row.$1, style: TextStyle(fontSize: 12, color: palette.muted))),
                        Expanded(child: SelectableText(row.$2, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500))),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              AppButton(label: 'qBittorrent.org', icon: Icons.open_in_new_rounded, dense: true, variant: AppButtonVariant.ghost, onPressed: () => _openUrl('https://www.qbittorrent.org')),
              AppButton(label: 'Web API docs', icon: Icons.open_in_new_rounded, dense: true, variant: AppButtonVariant.ghost, onPressed: () => _openUrl('https://github.com/qbittorrent/qBittorrent/wiki/WebUI-API-(qBittorrent-5.0)')),
              AppButton(
                label: 'Copy diagnostics',
                icon: Icons.copy_rounded,
                dense: true,
                variant: AppButtonVariant.ghost,
                onPressed: () {
                  final lines = ['vTorrent 1.0.0', for (final r in serverRows) '${r.$1}: ${r.$2}'];
                  copyToClipboard(context, lines.join('\n'), message: 'Diagnostics copied (no credentials included)');
                },
              ),
            ],
          ),
          if (caps?.supportsApiKey == true || profile != null) ...[
            const SizedBox(height: 16),
            const SectionLabel('Server controls'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (caps?.supportsApiKey == true) AppButton(label: 'Rotate API key…', icon: Icons.key_rounded, dense: true, onPressed: _busy ? null : _rotateApiKey),
                if (caps?.supportsApiKey == true) AppButton(label: 'Delete API key…', icon: Icons.key_off_rounded, dense: true, variant: AppButtonVariant.ghost, onPressed: _busy ? null : _deleteApiKey),
                AppButton(label: 'Shut down qBittorrent…', icon: Icons.power_settings_new_rounded, dense: true, variant: AppButtonVariant.ghost, onPressed: _busy ? null : _shutdown),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
