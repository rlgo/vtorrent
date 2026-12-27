import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../data/local_store.dart';
import '../../widgets/common.dart';
import '../../widgets/app_icons.dart';

/// Number of app-settings fields in [draft] that differ from [saved].
/// Structural settings (column widths, hidden columns, sort order, last
/// profile, details drawer width) are intentionally excluded: they are managed
/// elsewhere and must never be overwritten by the settings form.
int appSettingsDirtyCount(AppSettings draft, AppSettings saved) {
  var count = 0;
  if (draft.themeMode != saved.themeMode) count++;
  if (draft.confirmDelete != saved.confirmDelete) count++;
  if (draft.confirmRecheck != saved.confirmRecheck) count++;
  if (draft.confirmShutdown != saved.confirmShutdown) count++;
  if (draft.useAltRowColors != saved.useAltRowColors) count++;
  if (draft.hideZeroFilters != saved.hideZeroFilters) count++;
  if (draft.doubleClickAction != saved.doubleClickAction) count++;
  if (draft.showExternalIp != saved.showExternalIp) count++;
  if (draft.pollingMs != saved.pollingMs) count++;
  if (draft.compactRows != saved.compactRows) count++;
  return count;
}

/// Applies only the fields owned by the settings form onto [current], leaving
/// structural settings untouched.
AppSettings mergeAppSettingsDraft(AppSettings current, AppSettings draft) {
  return current.copyWith(
    themeMode: draft.themeMode,
    confirmDelete: draft.confirmDelete,
    confirmRecheck: draft.confirmRecheck,
    confirmShutdown: draft.confirmShutdown,
    useAltRowColors: draft.useAltRowColors,
    hideZeroFilters: draft.hideZeroFilters,
    doubleClickAction: draft.doubleClickAction,
    showExternalIp: draft.showExternalIp,
    pollingMs: draft.pollingMs,
    compactRows: draft.compactRows,
  );
}

/// Draft containing defaults for the fields owned by the settings form while
/// preserving structural settings.
AppSettings defaultAppSettingsDraft(AppSettings current) {
  return current.copyWith(
    themeMode: 'dark',
    confirmDelete: true,
    confirmRecheck: true,
    confirmShutdown: true,
    useAltRowColors: true,
    hideZeroFilters: false,
    doubleClickAction: 'details',
    showExternalIp: true,
    pollingMs: 1500,
    compactRows: false,
  );
}

class AppSettingsPanel extends StatelessWidget {
  const AppSettingsPanel({super.key, required this.draft, required this.onChanged});

  final AppSettings draft;
  final ValueChanged<AppSettings> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingsSection(
          title: 'Appearance',
          subtitle: 'Theme and density for this machine.',
          children: [
            _SettingRow(
              label: 'Theme',
              helper: 'Choose light, dark or follow the system appearance.',
              controlKey: const ValueKey('app-setting-theme-control'),
              control: AppSelect<String>(
                value: draft.themeMode,
                items: const [
                  (value: 'system', label: 'Follow system'),
                  (value: 'dark', label: 'Dark'),
                  (value: 'light', label: 'Light'),
                ],
                onChanged: (v) => onChanged(draft.copyWith(themeMode: v ?? 'system')),
              ),
            ),
            _SwitchRow(
              controlKey: const ValueKey('app-setting-alt-rows-control'),
              label: 'Alternate row colors',
              helper: 'Tint every other row in the transfer list for easier scanning.',
              value: draft.useAltRowColors,
              onChanged: (v) => onChanged(draft.copyWith(useAltRowColors: v)),
            ),
            _SwitchRow(
              controlKey: const ValueKey('app-setting-compact-rows-control'),
              label: 'Compact rows',
              helper: 'Use shorter transfer rows to fit more torrents on screen.',
              value: draft.compactRows,
              onChanged: (v) => onChanged(draft.copyWith(compactRows: v)),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _SettingsSection(
          title: 'Transfer list',
          subtitle: 'How the transfer list behaves and which extra details are shown.',
          children: [
            _SettingRow(
              label: 'Double-clicking a torrent',
              helper: 'Choose what happens when a torrent is double-clicked in the transfer list.',
              controlKey: const ValueKey('app-setting-double-click-control'),
              control: AppSelect<String>(
                value: draft.doubleClickAction,
                items: const [
                  (value: 'details', label: 'Shows torrent details'),
                  (value: 'toggle', label: 'Starts or stops the torrent'),
                  (value: 'none', label: 'Does nothing'),
                ],
                onChanged: (v) => onChanged(draft.copyWith(doubleClickAction: v ?? 'details')),
              ),
            ),
            _SwitchRow(
              controlKey: const ValueKey('app-setting-hide-empty-control'),
              label: 'Hide empty filters',
              helper: 'Hide categories, tags and trackers with no matching torrents.',
              value: draft.hideZeroFilters,
              onChanged: (v) => onChanged(draft.copyWith(hideZeroFilters: v)),
            ),
            _SwitchRow(
              controlKey: const ValueKey('app-setting-external-ip-control'),
              label: 'Show external IP in header',
              helper: 'Display the external address reported by qBittorrent when available.',
              value: draft.showExternalIp,
              onChanged: (v) => onChanged(draft.copyWith(showExternalIp: v)),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _SettingsSection(
          title: 'Confirmations',
          subtitle: 'Ask before actions that are difficult or impossible to undo.',
          children: [
            _SwitchRow(
              controlKey: const ValueKey('app-setting-confirm-delete-control'),
              label: 'Confirm before removing torrents',
              helper: 'Always ask before removing torrents, with a separate choice for deleting files.',
              value: draft.confirmDelete,
              onChanged: (v) => onChanged(draft.copyWith(confirmDelete: v)),
            ),
            _SwitchRow(
              controlKey: const ValueKey('app-setting-confirm-recheck-control'),
              label: 'Confirm before rechecking',
              value: draft.confirmRecheck,
              onChanged: (v) => onChanged(draft.copyWith(confirmRecheck: v)),
            ),
            _SwitchRow(
              controlKey: const ValueKey('app-setting-confirm-shutdown-control'),
              label: 'Confirm before shutting down qBittorrent',
              value: draft.confirmShutdown,
              onChanged: (v) => onChanged(draft.copyWith(confirmShutdown: v)),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _SettingsSection(
          title: 'Live updates',
          subtitle: 'How often the app asks qBittorrent for fresh transfer data.',
          children: [
            _SettingRow(
              label: 'Refresh interval',
              helper: 'How often vTorrent polls qBittorrent for fresh transfer data.',
              controlKey: const ValueKey('app-setting-refresh-control'),
              control: AppSelect<int>(
                value: draft.pollingMs,
                items: const [
                  (value: 1000, label: 'Every 1 second (fastest)'),
                  (value: 1500, label: 'Every 1.5 seconds (recommended)'),
                  (value: 2000, label: 'Every 2 seconds'),
                  (value: 3000, label: 'Every 3 seconds (lower bandwidth)'),
                  (value: 5000, label: 'Every 5 seconds'),
                ],
                onChanged: (v) => onChanged(draft.copyWith(pollingMs: v ?? 1500)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: context.colors.primary.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: context.colors.primary.withValues(alpha: 0.22)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(padding: const EdgeInsets.only(top: 1), child: Icon(AppIcons.laptopMac, size: 16, color: context.colors.primary)),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  'These preferences belong to vTorrent on this machine and never leave it. The refresh interval takes effect on the next sync cycle. Column widths, hidden columns, sort order, the last connection and the details drawer size are kept when you save.',
                  style: TextStyle(fontSize: 12, height: 1.45, color: context.colors.onSurface.withValues(alpha: 0.9)),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Shared label-left / control-right row used by every vTorrent setting so
/// dropdowns, switches and their spacing mirror the server Preferences tabs.
class _SettingRow extends StatelessWidget {
  const _SettingRow({required this.label, this.helper, required this.control, this.controlKey});

  final String label;
  final String? helper;
  final Widget control;
  final Key? controlKey;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                if (helper != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(helper!, style: TextStyle(fontSize: 11.5, color: palette.muted, height: 1.35)),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 18),
          SizedBox(
            key: controlKey,
            width: 250,
            child: Align(alignment: Alignment.centerRight, child: control),
          ),
        ],
      ),
    );
  }
}

class _SettingsSection extends StatelessWidget {
  const _SettingsSection({required this.title, required this.subtitle, required this.children});

  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 0, 2, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              const SizedBox(height: 1),
              Text(subtitle, style: TextStyle(fontSize: 11.5, color: palette.muted)),
            ],
          ),
        ),
        Panel(
          padding: EdgeInsets.zero,
          clip: true,
          child: Column(
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) Divider(height: 1, color: palette.border.withValues(alpha: 0.6)),
                children[i],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.label,
    this.helper,
    required this.value,
    required this.onChanged,
    required this.controlKey,
  });

  final String label;
  final String? helper;
  final bool value;
  final ValueChanged<bool> onChanged;
  final Key controlKey;

  @override
  Widget build(BuildContext context) {
    return AppInkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => onChanged(!value),
      child: _SettingRow(
        label: label,
        helper: helper,
        controlKey: controlKey,
        control: Switch.adaptive(value: value, onChanged: onChanged),
      ),
    );
  }
}
