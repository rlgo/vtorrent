import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/legacy.dart' as wm;

import '../../core/errors.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../state/app_providers.dart';
import '../../widgets/common.dart';
import '../about/about_dialog.dart' as about;
import '../cookies/cookies_dialog.dart';
import '../creator/creator_dialog.dart';
import '../logs/log_page.dart';
import '../preferences/preferences_page.dart';
import '../rss/rss_page.dart';
import '../search/search_page.dart';
import '../statistics/statistics_dialog.dart';
import '../transfers/global_limits_dialog.dart';
import '../transfers/transfers_page.dart';

enum AppSection { transfers, search, rss, logs, preferences }

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  AppSection _section = AppSection.transfers;
  final Set<AppSection> _visited = {AppSection.transfers};
  final FocusNode _focusNode = FocusNode(debugLabel: 'shell');

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _go(AppSection section) {
    setState(() {
      _section = section;
      _visited.add(section);
    });
  }

  /// Opens Options on the local vTorrent settings tab (used by the ⌘, shortcut).
  void _openAppSettingsTab() {
    ref.read(optionsTabProvider.notifier).select('app');
    _go(AppSection.preferences);
  }

  Map<ShortcutActivator, VoidCallback> _shortcuts() {
    final map = <ShortcutActivator, VoidCallback>{};
    const sections = [AppSection.transfers, AppSection.search, AppSection.rss, AppSection.logs, AppSection.preferences];
    for (var i = 0; i < sections.length; i++) {
      final section = sections[i];
      final key = LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i);
      map[SingleActivator(key, meta: true)] = () => _go(section);
      map[SingleActivator(key, control: true)] = () => _go(section);
    }
    map[const SingleActivator(LogicalKeyboardKey.comma, meta: true)] = () {
      if (mounted) _openAppSettingsTab();
    };
    map[const SingleActivator(LogicalKeyboardKey.comma, control: true)] = () {
      if (mounted) _openAppSettingsTab();
    };
    return map;
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final caps = session.capabilities;

    ref.listen<SessionState>(sessionProvider, (previous, next) {
      final changed = previous?.profile?.id != next.profile?.id;
      if (changed) {
        unawaited(
          wm.windowManager
              .setTitle(next.profile == null ? 'vTorrent' : 'vTorrent — ${next.profile!.name}')
              .catchError((Object _) {}),
        );
      }
    });

    final pages = <Widget>[];
    for (final section in AppSection.values) {
      if (!_visited.contains(section)) {
        pages.add(const SizedBox.shrink());
        continue;
      }
      final key = ValueKey('${section.name}-${session.profile?.id ?? 'none'}');
      pages.add(switch (section) {
        AppSection.transfers => TransfersPage(key: key),
        AppSection.search => SearchPage(key: key),
        AppSection.rss => RssPage(key: key),
        AppSection.logs => LogPage(key: key),
        AppSection.preferences => PreferencesPage(key: key),
      });
    }

    return Scaffold(
      // CallbackShortcuts must be an ancestor of the focused node; otherwise
      // shortcuts are not found from the shell's own autofocus Focus node.
      body: CallbackShortcuts(
        bindings: _shortcuts(),
        child: Focus(
          focusNode: _focusNode,
          autofocus: true,
          child: Row(
            children: [
              _buildRail(context, caps, session),
              Expanded(
                child: Column(
                  children: [
                    _buildHeader(context, session),
                    if (session.status == SessionStatus.reconnecting) _connectionBanner(context, amber: true, text: 'Connection interrupted — retrying automatically. Showing the last known state.'),
                    if (session.status == SessionStatus.failed) _connectionBanner(context, amber: false, text: session.error ?? 'The session has expired or access was denied.'),
                    Expanded(
                      child: IndexedStack(index: _section.index, children: pages),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRail(BuildContext context, dynamic caps, SessionState session) {
    final palette = context.palette;
    final creatorAvailable = caps?.supportsTorrentCreator ?? false;
    final cookiesAvailable = caps?.supportsCookiesManager ?? false;

    return Container(
      width: 70,
      decoration: BoxDecoration(color: context.isDark ? const Color(0xFF0A1018) : const Color(0xFFE9EEF6)),
      // Paint the edge line without letting it consume one pixel of layout
      // width, so the 62 px pills stay exactly centered in the 70 px rail.
      foregroundDecoration: BoxDecoration(border: Border(right: BorderSide(color: palette.border))),
      child: Column(
        children: [
          const SizedBox(height: 10),
          Tooltip(
            message: 'vTorrent',
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: [Color(0xFF5AA9FF), Color(0xFF37D7B0)]),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.swap_vert_rounded, color: Color(0xFF04111F), size: 23),
            ),
          ),
          const SizedBox(height: 16),
          _RailButton(key: const ValueKey('rail-transfers'), icon: Icons.swap_vert_rounded, label: 'Transfers', active: _section == AppSection.transfers, onTap: () => _go(AppSection.transfers), shortcut: '⌘1'),
          _RailButton(key: const ValueKey('rail-search'), icon: Icons.manage_search_rounded, label: 'Search', active: _section == AppSection.search, onTap: () => _go(AppSection.search), shortcut: '⌘2'),
          _RailButton(key: const ValueKey('rail-rss'), icon: Icons.rss_feed_rounded, label: 'RSS', active: _section == AppSection.rss, onTap: () => _go(AppSection.rss), shortcut: '⌘3'),
          _RailButton(key: const ValueKey('rail-log'), icon: Icons.receipt_long_outlined, label: 'Log', active: _section == AppSection.logs, onTap: () => _go(AppSection.logs), shortcut: '⌘4'),
          const Spacer(),
          _RailButton(
            key: const ValueKey('rail-create'),
            icon: Icons.add_box_outlined,
            label: 'Create',
            enabled: creatorAvailable,
            tooltip: creatorAvailable ? 'Torrent Creator' : 'Torrent Creator requires qBittorrent 5.0 or newer',
            onTap: creatorAvailable ? () => showCreatorDialog(context) : null,
          ),
          _RailButton(key: const ValueKey('rail-stats'), icon: Icons.query_stats_rounded, label: 'Stats', tooltip: 'Statistics', onTap: () => showStatisticsDialog(context)),
          _RailButton(
            key: const ValueKey('rail-cookies'),
            icon: Icons.cookie_outlined,
            label: 'Cookies',
            enabled: cookiesAvailable,
            tooltip: cookiesAvailable ? 'Manage download cookies' : 'Cookie manager requires Web API 2.11.3+',
            onTap: cookiesAvailable ? () => showCookiesDialog(context) : null,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 10),
            child: Divider(height: 1, thickness: 1, color: palette.border),
          ),
          _RailButton(key: const ValueKey('rail-options'), icon: Icons.settings_suggest_outlined, label: 'Options', active: _section == AppSection.preferences, onTap: () => _go(AppSection.preferences), shortcut: '⌘5', tooltip: 'qBittorrent & vTorrent settings (⌘5)'),
          _RailButton(key: const ValueKey('rail-about'), icon: Icons.info_outline_rounded, label: 'About', tooltip: 'About vTorrent', onTap: () => about.showAboutDialog(context)),
          const SizedBox(height: 10),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context, SessionState session) {
    final palette = context.palette;
    final caps = session.capabilities;
    final server = session.sync.serverState;
    final profile = session.profile;
    final profiles = ref.watch(profilesProvider);
    final title = switch (_section) {
      AppSection.transfers => 'Transfers',
      AppSection.search => 'Search',
      AppSection.rss => 'RSS Reader',
      AppSection.logs => 'Execution Log',
      AppSection.preferences => 'Options',
    };
    final statusColor = switch (session.status) {
      SessionStatus.connected => palette.success,
      SessionStatus.reconnecting || SessionStatus.connecting => palette.warning,
      SessionStatus.failed => palette.danger,
      SessionStatus.disconnected => palette.muted,
    };

    Future<void> onProfileMenu(String value) async {
      if (value == 'manage') {
        await ref.read(sessionProvider.notifier).disconnect(forget: false);
      } else if (value == 'forget') {
        await ref.read(sessionProvider.notifier).disconnect(forget: true);
      } else if (value.startsWith('profile:')) {
        final id = value.substring('profile:'.length);
        final next = profiles.where((p) => p.id == id).firstOrNull;
        if (next != null) await ref.read(sessionProvider.notifier).connect(next);
      }
    }

    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(color: palette.panel, border: Border(bottom: BorderSide(color: palette.border))),
      child: Row(
        children: [
          Flexible(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.texts.titleMedium?.copyWith(fontSize: 15, fontWeight: FontWeight.w700))),
          const SizedBox(width: 14),
          AppMenuButton(
            tooltip: 'Connection',
            onSelected: (value) => unawaited(onProfileMenu(value)),
            backgroundColor: palette.panelAlt,
            borderColor: palette.border,
            borderRadius: 8,
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            itemBuilder: (_) => [
              if (profile != null)
                PopupMenuItem<String>(
                  enabled: false,
                  height: 30,
                  child: Text('Connected to ${profile.baseUrl}', style: TextStyle(fontSize: 11, color: palette.muted)),
                ),
              ...profiles.where((p) => p.id != profile?.id).map((p) => PopupMenuItem<String>(
                    value: 'profile:${p.id}',
                    height: 36,
                    child: Row(
                      children: [
                        Icon(Icons.dns_outlined, size: 15, color: palette.muted),
                        const SizedBox(width: 8),
                        Expanded(child: Text('Switch to ${p.name}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13))),
                      ],
                    ),
                  )),
              if (profiles.length > 1) const PopupMenuDivider(height: 8),
              PopupMenuItem<String>(
                value: 'manage',
                height: 36,
                child: Row(children: [
                  Icon(Icons.manage_accounts_outlined, size: 16, color: palette.muted),
                  const SizedBox(width: 9),
                  const Text('Manage connections…', style: TextStyle(fontSize: 13)),
                ]),
              ),
              PopupMenuItem<String>(
                value: 'forget',
                height: 36,
                child: Row(children: [
                  Icon(Icons.logout_rounded, size: 16, color: palette.danger),
                  const SizedBox(width: 9),
                  Text('Sign out', style: TextStyle(fontSize: 13, color: palette.danger)),
                ]),
              ),
            ],
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(width: 7, height: 7, decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle, boxShadow: [BoxShadow(color: statusColor.withValues(alpha: 0.5), blurRadius: 5)])),
                const SizedBox(width: 7),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 170),
                  child: Text(profile?.name ?? 'qBittorrent', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 3),
                Icon(Icons.expand_more_rounded, size: 15, color: palette.muted),
              ],
            ),
          ),
          const Spacer(),
          _HeaderStat(icon: Icons.south_rounded, color: palette.download, label: 'Download', value: Fmt.speed(server.dlInfoSpeed)),
          const SizedBox(width: 14),
          _HeaderStat(icon: Icons.north_rounded, color: palette.success, label: 'Upload', value: Fmt.speed(server.upInfoSpeed)),
          const SizedBox(width: 14),
          _HeaderStat(icon: Icons.storage_rounded, color: palette.muted, label: 'Free', value: Fmt.bytes(server.freeSpaceOnDisk)),
          if (ref.watch(settingsProvider.select((s) => s.showExternalIp)) && server.externalIpV4.isNotEmpty) ...[
            const SizedBox(width: 14),
            Tooltip(
              message: 'External address reported by the tracker connection',
              child: _HeaderStat(icon: Icons.public_rounded, color: palette.muted, label: 'External IP', value: server.externalIpV4),
            ),
          ],
          const SizedBox(width: 12),
          Tooltip(
            message: server.useAltSpeedLimits ? 'Alternative speed limits are ON — click to turn off' : 'Alternative speed limits are OFF — click to turn on',
            child: AppInkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: session.isConnected
                  ? () async {
                      try {
                        await ref.read(sessionProvider.notifier).mutate((c) => c.toggleAltSpeedLimits());
                      } catch (e) {
                        if (context.mounted) showAppSnack(context, describeError(e), error: true);
                      }
                    }
                  : null,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                decoration: BoxDecoration(
                  color: server.useAltSpeedLimits ? palette.warning.withValues(alpha: 0.16) : palette.panelAlt,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: server.useAltSpeedLimits ? palette.warning.withValues(alpha: 0.5) : palette.border),
                ),
                child: Row(
                  children: [
                    Icon(Icons.speed_rounded, size: 15, color: server.useAltSpeedLimits ? palette.warning : palette.muted),
                    const SizedBox(width: 5),
                    Text('Alt speed', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: server.useAltSpeedLimits ? palette.warning : palette.muted)),
                  ],
                ),
              ),
            ),
          ),
          if (caps?.supportsSessionPause ?? false) ...[
            const SizedBox(width: 4),
            AppIconButton(icon: server.sessionState ? Icons.pause_circle_outline_rounded : Icons.play_circle_outline_rounded, tooltip: server.sessionState ? 'Pause session (all transfers)' : 'Resume session', color: server.sessionState ? null : palette.warning, onPressed: session.isConnected
                  ? () async {
                      if (server.sessionState) {
                        final ok = await showConfirmDialog(
                          context,
                          title: 'Pause qBittorrent session?',
                          message: 'All torrents stop transferring until you resume the session. Existing connections and queued torrents stay intact.',
                          confirmLabel: 'Pause session',
                        );
                        if (!ok || !context.mounted) return;
                      }
                      try {
                        await ref.read(sessionProvider.notifier).mutate((c) => server.sessionState ? c.pauseSession() : c.resumeSession());
                      } catch (e) {
                        if (context.mounted) showAppSnack(context, describeError(e), error: true);
                      }
                    }
                  : null),
          ],
          const SizedBox(width: 4),
          AppIconButton(icon: Icons.tune_rounded, tooltip: 'Global speed limits', onPressed: () => showGlobalLimitsDialog(context)),
        ],
      ),
    );
  }

  Widget _connectionBanner(BuildContext context, {required bool amber, required String text}) {
    final palette = context.palette;
    final color = amber ? palette.warning : palette.danger;
    final session = ref.watch(sessionProvider);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.1), border: Border(bottom: BorderSide(color: color.withValues(alpha: 0.28)))),
      child: Row(
        children: [
          if (amber)
            SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 1.8, color: color))
          else
            Icon(Icons.lock_outline_rounded, size: 15, color: color),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              amber ? '$text ${session.error ?? ''}'.trim() : text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: context.colors.onSurface.withValues(alpha: 0.9)),
            ),
          ),
          if (amber)
            AppButton(label: 'Retry now', dense: true, variant: AppButtonVariant.ghost, onPressed: () => ref.read(sessionProvider.notifier).requestSync())
          else ...[
            AppButton(label: 'Reconnect', icon: Icons.refresh_rounded, dense: true, variant: AppButtonVariant.primary, onPressed: () => ref.read(sessionProvider.notifier).reconnect()),
            const SizedBox(width: 6),
            AppButton(label: 'Manage connections', dense: true, variant: AppButtonVariant.ghost, onPressed: () => ref.read(sessionProvider.notifier).disconnect(forget: false)),
          ],
        ],
      ),
    );
  }
}

class _RailButton extends StatelessWidget {
  const _RailButton({
    super.key,
    required this.icon,
    required this.label,
    this.active = false,
    this.enabled = true,
    this.shortcut,
    this.tooltip,
    this.onTap,
  });

  static const double height = 52;
  static const double horizontalMargin = 4;
  static const double verticalMargin = 2;

  final IconData icon;
  final String label;
  final bool active;
  final bool enabled;
  final String? shortcut;
  final String? tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colors = context.colors;
    final isEnabled = enabled && onTap != null;
    final isDark = context.isDark;

    final Color foreground;
    if (!isEnabled) {
      foreground = palette.muted.withValues(alpha: 0.42);
    } else if (active) {
      foreground = colors.primary;
    } else {
      foreground = isDark ? const Color(0xFFA7B7CC) : const Color(0xFF516077);
    }

    final background = active && isEnabled ? colors.primary.withValues(alpha: isDark ? 0.15 : 0.11) : Colors.transparent;
    final pressed = isEnabled ? AppOverlays.pressed(context) : Colors.transparent;
    final hoverColor = isEnabled ? AppOverlays.hover(context) : Colors.transparent;
    final focusColor = isEnabled ? AppOverlays.focus(context) : Colors.transparent;

    final tip = tooltip ?? (shortcut != null ? '$label ($shortcut)' : label);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: horizontalMargin, vertical: verticalMargin),
      child: Tooltip(
        message: tip,
        waitDuration: const Duration(milliseconds: 600),
        child: Material(
          color: background,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: AppInkWell(
            onTap: isEnabled ? onTap : null,
            mouseCursor: isEnabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
            borderRadius: BorderRadius.circular(10),
            hoverColor: hoverColor,
            focusColor: focusColor,
            splashColor: pressed,
            highlightColor: pressed,
            child: SizedBox(
              height: height,
              width: double.infinity,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 21, color: foreground),
                    const SizedBox(height: 4),
                    SizedBox(
                      width: double.infinity,
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1.1,
                          fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                          letterSpacing: 0.1,
                          color: foreground,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HeaderStat extends StatelessWidget {
  const _HeaderStat({required this.icon, required this.color, required this.label, required this.value});
  final IconData icon;
  final Color color;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 5),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: TextStyle(fontSize: 9, fontWeight: FontWeight.w600, color: palette.muted, letterSpacing: 0.3, height: 1.1)),
            Text(value, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, height: 1.15)),
          ],
        ),
      ],
    );
  }
}
