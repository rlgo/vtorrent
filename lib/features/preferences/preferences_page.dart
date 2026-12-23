import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/theme.dart';
import '../../state/app_providers.dart';
import '../../widgets/common.dart';
import '../../data/local_store.dart';
import '../settings/app_settings_dialog.dart';
import '../transfers/remote_directory_dialog.dart';
import 'preference_schema.dart';

const _dirKeys = {'save_path', 'temp_path', 'alternative_webui_path'};

class PreferencesPage extends ConsumerStatefulWidget {
  const PreferencesPage({super.key});

  @override
  ConsumerState<PreferencesPage> createState() => _PreferencesPageState();
}

class _PreferencesPageState extends ConsumerState<PreferencesPage> {
  Map<String, dynamic> _original = const {};
  Map<String, dynamic> _values = {};
  final Map<String, String> _errors = {};
  String? _loadError;
  String? _saveError;
  bool _loading = true;
  bool _saving = false;
  bool _sendingTestEmail = false;
  late AppSettings _appDraft;
  int _formVersion = 0;

  @override
  void initState() {
    super.initState();
    _appDraft = ref.read(settingsProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  void _selectTab(String tab) => ref.read(optionsTabProvider.notifier).select(tab);

  List<PrefField> _visibleFields() {
    // Secret fields are write-only and therefore never present in the server
    // response; every other field is shown only when the server reported it.
    return kPrefFields.where((f) => f.isSecret || _original.containsKey(f.key)).toList();
  }

  Map<String, dynamic> _initialValues(Map<String, dynamic> raw) {
    final values = <String, dynamic>{};
    for (final f in kPrefFields) {
      final value = raw[f.key];
      switch (f.kind) {
        case PrefKind.boolean:
          values[f.key] = value == true;
        case PrefKind.integer:
        case PrefKind.number:
        case PrefKind.text:
          values[f.key] = value?.toString() ?? '';
        case PrefKind.secret:
          values[f.key] = '';
        case PrefKind.select:
          values[f.key] = value is num ? value.toInt() : (f.options.isNotEmpty ? f.options.first.value : 0);
        case PrefKind.selectString:
          values[f.key] = value?.toString() ?? (f.options.isNotEmpty ? f.options.first.value.toString() : '');
      }
    }
    return values;
  }

  Future<void> _load({bool keepTab = true}) async {
    final client = ref.read(clientProvider);
    if (client == null) return;
    setState(() {
      _loading = true;
      _loadError = null;
      _saveError = null;
      _errors.clear();
    });
    try {
      final prefs = await client.appPreferences();
      if (!mounted) return;
      setState(() {
        _original = prefs;
        _values = _initialValues(prefs);
        _loading = false;
        _formVersion++;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = describeError(e);
      });
    }
  }

  bool _isDirty(PrefField f) {
    final value = _values[f.key];
    final original = _original[f.key];
    switch (f.kind) {
      case PrefKind.boolean:
        return (value == true) != (original == true);
      case PrefKind.integer:
      case PrefKind.number:
        final text = (value ?? '').toString().trim();
        if (text.isEmpty) return original != null;
        final parsed = num.tryParse(text);
        if (parsed == null) return true;
        return original is! num || parsed != original;
      case PrefKind.text:
        return (value ?? '').toString() != (original?.toString() ?? '');
      case PrefKind.secret:
        return (value ?? '').toString().isNotEmpty;
      case PrefKind.select:
        final current = value is int ? value : int.tryParse(value?.toString() ?? '');
        return current != (original is num ? original.toInt() : null);
      case PrefKind.selectString:
        return (value ?? '').toString() != (original?.toString() ?? '');
    }
  }

  int get _dirtyCount => _visibleFields().where(_isDirty).length;

  int get _appDirtyCount => appSettingsDirtyCount(_appDraft, ref.read(settingsProvider));

  void _saveAppSettings() {
    final merged = mergeAppSettingsDraft(ref.read(settingsProvider), _appDraft);
    ref.read(settingsProvider.notifier).update(merged);
    setState(() => _appDraft = merged);
    showAppSnack(context, 'vTorrent settings saved');
  }

  void _resetAppDraft() {
    setState(() => _appDraft = defaultAppSettingsDraft(ref.read(settingsProvider)));
  }

  Future<void> _discardAppDraft() async {
    if (_appDirtyCount > 0) {
      final ok = await showConfirmDialog(
        context,
        title: 'Discard unsaved vTorrent settings?',
        message: 'Your edits on the vTorrent tab have not been saved. Discarding restores the settings currently in use.',
        confirmLabel: 'Discard changes',
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    setState(() => _appDraft = ref.read(settingsProvider));
  }

  Future<void> _reloadWithConfirm() async {
    if (_dirtyCount > 0) {
      final ok = await showConfirmDialog(
        context,
        title: 'Discard unsaved changes?',
        message: 'Your edits on this page have not been saved to qBittorrent. Reloading replaces them with the values currently stored on the server.',
        confirmLabel: 'Discard changes',
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    await _load();
  }

  Future<void> _save() async {
    final client = ref.read(clientProvider);
    if (client == null) return;
    final diff = <String, dynamic>{};
    final errors = <String, String>{};
    String? firstErrorTab;
    for (final f in _visibleFields()) {
      if (!_isDirty(f)) continue;
      final value = _values[f.key];
      switch (f.kind) {
        case PrefKind.boolean:
        case PrefKind.select:
        case PrefKind.selectString:
        case PrefKind.text:
          diff[f.key] = value;
        case PrefKind.secret:
          diff[f.key] = value.toString();
        case PrefKind.integer:
          final parsed = int.tryParse(value.toString().trim());
          if (parsed == null) {
            errors[f.key] = 'Enter a whole number';
            firstErrorTab ??= f.tab;
          } else {
            diff[f.key] = parsed;
          }
        case PrefKind.number:
          final parsed = double.tryParse(value.toString().trim());
          if (parsed == null) {
            errors[f.key] = 'Enter a number';
            firstErrorTab ??= f.tab;
          } else {
            diff[f.key] = parsed;
          }
      }
    }
    if (errors.isNotEmpty) {
      setState(() {
        _errors
          ..clear()
          ..addAll(errors);
        _saveError = 'Some fields need attention before saving.';
        if (firstErrorTab != null) _selectTab(firstErrorTab);
      });
      return;
    }
    if (diff.isEmpty) {
      showAppSnack(context, 'No changes to save');
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
      _errors.clear();
    });
    try {
      await client.setAppPreferences(diff);
      ref.read(sessionProvider.notifier).requestSync();
      final changedKeys = diff.keys.toSet();
      final sensitiveWebChanges = changedKeys.any((k) => const {
            'web_ui_address',
            'web_ui_port',
            'use_https',
            'web_ui_https_cert_path',
            'web_ui_https_key_path',
            'web_ui_username',
            'web_ui_password',
            'alternative_webui_enabled',
          }.contains(k));
      if (!mounted) return;
      setState(() => _saving = false);
      await _load();
      if (!mounted) return;
      showAppSnack(
        context,
        sensitiveWebChanges
            ? 'Saved ${diff.length} preference${diff.length == 1 ? '' : 's'}. WebUI network or sign-in changes may require restarting qBittorrent or reconnecting.'
            : 'Saved ${diff.length} preference${diff.length == 1 ? '' : 's'}',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = describeError(e);
      });
    }
  }

  Future<void> _sendTestEmail() async {
    final client = ref.read(clientProvider);
    if (client == null) return;
    setState(() => _sendingTestEmail = true);
    try {
      await client.sendTestEmail();
      if (mounted) showAppSnack(context, 'Test email requested. Save your mail settings first if you changed them.');
    } catch (e) {
      if (mounted) showAppSnack(context, describeError(e), error: true);
    } finally {
      if (mounted) setState(() => _sendingTestEmail = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colors = context.colors;
    final session = ref.watch(sessionProvider);
    final tab = ref.watch(optionsTabProvider);
    final savedSettings = ref.watch(settingsProvider);
    final appDirty = appSettingsDirtyCount(_appDraft, savedSettings);
    final fields = _visibleFields();
    final dirty = _dirtyCount;
    final isAppTab = tab == 'app';

    return Column(
      children: [
        Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(color: palette.panel.withValues(alpha: context.isDark ? 0.5 : 0.82), border: Border(bottom: BorderSide(color: palette.border))),
          child: Row(
            children: [
              Icon(isAppTab ? Icons.swap_vert_rounded : Icons.settings_suggest_outlined, size: 18, color: colors.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: isAppTab ? 'vTorrent settings' : 'Server preferences', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: colors.onSurface)),
                      TextSpan(
                        text: isAppTab
                            ? '  ·  stored on this Mac'
                            : '  ·  ${session.profile?.name ?? 'qBittorrent'}${session.capabilities == null ? '' : ' · qBittorrent ${session.capabilities!.appVersion}'}',
                        style: TextStyle(fontSize: 12, color: palette.muted),
                      ),
                    ],
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (isAppTab) ...[
                if (appDirty > 0) ...[
                  Pill('$appDirty unsaved change${appDirty == 1 ? '' : 's'}', color: palette.warning, icon: Icons.circle, dense: true),
                  const SizedBox(width: 10),
                ],
                AppButton(
                  label: 'Reset defaults',
                  icon: Icons.restart_alt_rounded,
                  dense: true,
                  variant: AppButtonVariant.ghost,
                  onPressed: _resetAppDraft,
                  tooltip: 'Reset this form to recommended defaults (not saved until you click Save)',
                ),
                const SizedBox(width: 4),
                AppButton(
                  label: 'Discard',
                  icon: Icons.undo_rounded,
                  dense: true,
                  variant: AppButtonVariant.ghost,
                  onPressed: appDirty == 0 ? null : _discardAppDraft,
                  tooltip: 'Discard unsaved edits',
                ),
                const SizedBox(width: 6),
                AppButton(
                  label: appDirty > 0 ? 'Save $appDirty change${appDirty == 1 ? '' : 's'}' : 'Save settings',
                  icon: Icons.save_outlined,
                  dense: true,
                  variant: AppButtonVariant.primary,
                  onPressed: appDirty == 0 ? null : _saveAppSettings,
                ),
              ] else ...[
                if (dirty > 0) ...[
                  Pill('$dirty unsaved change${dirty == 1 ? '' : 's'}', color: palette.warning, icon: Icons.circle, dense: true),
                  const SizedBox(width: 10),
                ],
                AppButton(label: 'Reload', icon: Icons.refresh_rounded, dense: true, variant: AppButtonVariant.ghost, onPressed: _loading || _saving ? null : _reloadWithConfirm, tooltip: 'Reload values from the server'),
                const SizedBox(width: 6),
                AppButton(label: dirty > 0 ? 'Save $dirty change${dirty == 1 ? '' : 's'}' : 'Save changes', icon: Icons.save_outlined, dense: true, variant: AppButtonVariant.primary, busy: _saving, onPressed: _loading || _saving || dirty == 0 ? null : _save),
              ],
            ],
          ),
        ),
        if (!isAppTab && _saveError != null) Container(padding: const EdgeInsets.fromLTRB(16, 10, 16, 0), child: InlineError(message: _saveError!)),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildTabs(context, fields, tab, appDirty),
              VerticalDivider(width: 1, color: palette.border),
              Expanded(child: _buildTabContent(context, tab, currentTabFields(fields, tab), palette)),
            ],
          ),
        ),
      ],
    );
  }

  List<PrefField> currentTabFields(List<PrefField> fields, String tab) => fields.where((f) => f.tab == tab).toList();

  Widget _buildTabContent(BuildContext context, String tab, List<PrefField> currentTabFields, AppPalette palette) {
    if (tab == 'app') {
      return Scrollbar(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 36),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 980),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('vTorrent', style: context.texts.titleLarge?.copyWith(fontSize: 22)),
                            const SizedBox(height: 3),
                            Text('Appearance, confirmations and live updates for this desktop app.', style: TextStyle(fontSize: 13, color: palette.muted)),
                          ],
                        ),
                      ),
                      const Pill('Local · this Mac', dense: true),
                    ],
                  ),
                  const SizedBox(height: 16),
                  AppSettingsPanel(draft: _appDraft, onChanged: (next) => setState(() => _appDraft = next)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (_loading) return const LoadingView(label: 'Loading server preferences…');
    if (_loadError != null) {
      return Center(child: Padding(padding: const EdgeInsets.all(24), child: InlineError(message: _loadError!, onRetry: _load)));
    }

    final tabInfo = _tabSpec(tab);
    return Scrollbar(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 36),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(tabInfo.label, style: context.texts.titleLarge?.copyWith(fontSize: 22)),
                          const SizedBox(height: 3),
                          Text(tabInfo.subtitle, style: TextStyle(fontSize: 13, color: palette.muted)),
                        ],
                      ),
                    ),
                    Pill('${currentTabFields.length} settings', dense: true),
                  ],
                ),
                const SizedBox(height: 16),
                if (currentTabFields.isEmpty)
                  Panel(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: EmptyState(icon: Icons.tune_rounded, title: 'No editable settings here', message: 'This qBittorrent version did not report settings for this tab.'),
                    ),
                  )
                else
                  Panel(
                    padding: EdgeInsets.zero,
                    clip: true,
                    child: Column(
                      children: [
                        for (var i = 0; i < currentTabFields.length; i++) ...[
                          if (i > 0) Divider(height: 1, color: palette.border.withValues(alpha: 0.6)),
                          _buildFieldTile(context, currentTabFields[i]),
                        ],
                      ],
                    ),
                  ),
                if (tab == 'downloads' && _original.containsKey('mail_notification_smtp')) ...[
                  const SizedBox(height: 14),
                  _InfoNote(
                    icon: Icons.email_outlined,
                    text: 'Email notifications are sent by qBittorrent using the SMTP settings above. Save changes first, then send a test message to the configured recipient.',
                    action: AppButton(
                      label: 'Send test email',
                      icon: Icons.send_outlined,
                      dense: true,
                      variant: AppButtonVariant.ghost,
                      busy: _sendingTestEmail,
                      onPressed: _sendingTestEmail ? null : _sendTestEmail,
                    ),
                  ),
                ],
                if (tab == 'webui') ...[
                  const SizedBox(height: 14),
                  const _InfoNote(
                    icon: Icons.info_outline_rounded,
                    text: 'The WebUI password and other secret fields are write-only: the server never sends them back. Leave them blank to keep the current value. Changing the port, HTTPS or address can disconnect this app until qBittorrent is restarted.',
                  ),
                ],
                if (tab == 'advanced') ...[
                  const SizedBox(height: 14),
                  _InfoNote(
                    icon: Icons.warning_amber_rounded,
                    color: palette.warning,
                    text: 'Advanced settings map directly to qBittorrent and libtorrent options. Changes can affect network performance, memory use or connectivity. Only fields reported by your server are shown.',
                  ),
                ],
                if (tab == 'behavior') ...[
                  const SizedBox(height: 14),
                  _InfoNote(
                    icon: Icons.tune_rounded,
                    text: 'WebUI-only preferences such as theme, alternate row colors, double-click action, confirmations and hide-empty filters belong to vTorrent on this Mac.',
                    action: AppButton(label: 'Open vTorrent settings', variant: AppButtonVariant.ghost, dense: true, onPressed: () => _selectTab('app')),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  TabSpec _tabSpec(String id) {
    final tab = kPrefTabs.firstWhere((t) => t.id == id);
    return TabSpec(tab.id, tab.label, tab.subtitle, _tabIcon(tab.id));
  }

  IconData _tabIcon(String id) => switch (id) {
        'behavior' => Icons.tune_rounded,
        'downloads' => Icons.download_rounded,
        'connection' => Icons.lan_outlined,
        'speed' => Icons.speed_rounded,
        'bittorrent' => Icons.hub_outlined,
        'rss' => Icons.rss_feed_rounded,
        'webui' => Icons.language_rounded,
        _ => Icons.settings_outlined,
      };

  Widget _buildTabs(BuildContext context, List<PrefField> fields, String tab, int appDirty) {
    final palette = context.palette;
    final colors = context.colors;

    Widget buildTab({
      required String id,
      required String label,
      required String subtitle,
      required IconData icon,
      required bool dirty,
      required String trailing,
      required VoidCallback onTap,
    }) {
      final active = tab == id;
      return Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Material(
          color: active ? colors.primary.withValues(alpha: context.isDark ? 0.15 : 0.11) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: AppInkWell(
            key: ValueKey('options-tab-$id'),
            borderRadius: BorderRadius.circular(8),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
              child: Row(
                children: [
                  Icon(icon, size: 17, color: active ? colors.primary : palette.muted),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(label, style: TextStyle(fontSize: 13, fontWeight: active ? FontWeight.w700 : FontWeight.w500, color: active ? colors.primary : colors.onSurface)),
                        Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: palette.muted)),
                      ],
                    ),
                  ),
                  if (dirty)
                    Container(width: 6, height: 6, decoration: BoxDecoration(color: palette.warning, shape: BoxShape.circle))
                  else
                    Text(trailing, style: TextStyle(fontSize: 11, color: palette.muted.withValues(alpha: 0.8))),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      width: 222,
      color: palette.panel.withValues(alpha: context.isDark ? 0.48 : 0.7),
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
              children: [
                for (final serverTab in kPrefTabs)
                  buildTab(
                    id: serverTab.id,
                    label: serverTab.label,
                    subtitle: serverTab.subtitle,
                    icon: _tabIcon(serverTab.id),
                    dirty: fields.any((f) => f.tab == serverTab.id && _isDirty(f)),
                    trailing: '${fields.where((f) => f.tab == serverTab.id).length}',
                    onTap: () => _selectTab(serverTab.id),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
                  child: Row(
                    children: [
                      Expanded(child: Divider(height: 1, color: palette.border)),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 7),
                        child: Text('THIS APP', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, letterSpacing: 0.8, color: palette.muted)),
                      ),
                      Expanded(child: Divider(height: 1, color: palette.border)),
                    ],
                  ),
                ),
                buildTab(
                  id: 'app',
                  label: 'vTorrent',
                  subtitle: 'Appearance, confirmations, refresh',
                  icon: Icons.swap_vert_rounded,
                  dirty: appDirty > 0,
                  trailing: 'Local',
                  onTap: () => _selectTab('app'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Text(
              tab == 'app'
                  ? 'App settings stay on this Mac and apply after saving.'
                  : 'Only changed fields are sent to qBittorrent when you save.',
              style: TextStyle(fontSize: 11, color: palette.muted, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFieldTile(BuildContext context, PrefField field) {
    return _PrefFieldTile(
      key: ValueKey('${field.key}-$_formVersion'),
      field: field,
      original: _original[field.key],
      value: _values[field.key],
      errorText: _errors[field.key],
      dirty: _isDirty(field),
      enabled: !_saving,
      onChanged: (value) {
        setState(() {
          _values[field.key] = value;
          _errors.remove(field.key);
        });
      },
      onBrowse: _dirKeys.contains(field.key)
          ? () async {
              final picked = await showRemoteDirectoryDialog(context, initialPath: _values[field.key]?.toString() ?? '');
              if (picked != null && mounted) {
                setState(() {
                  _values[field.key] = picked;
                  _errors.remove(field.key);
                });
                _formVersion++;
              }
            }
          : null,
    );
  }
}

class TabSpec {
  const TabSpec(this.id, this.label, this.subtitle, this.icon);
  final String id;
  final String label;
  final String subtitle;
  final IconData icon;
}

class _InfoNote extends StatelessWidget {
  const _InfoNote({required this.icon, required this.text, this.color, this.action});
  final IconData icon;
  final String text;
  final Color? color;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final c = color ?? context.colors.primary;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.07), borderRadius: BorderRadius.circular(10), border: Border.all(color: c.withValues(alpha: 0.22))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, size: 16, color: c)),
          const SizedBox(width: 9),
          Expanded(child: Text(text, style: TextStyle(fontSize: 12, height: 1.45, color: context.colors.onSurface.withValues(alpha: 0.9)))),
          if (action != null) ...[const SizedBox(width: 8), action!],
        ],
      ),
    );
  }
}

class _PrefFieldTile extends StatefulWidget {
  const _PrefFieldTile({
    super.key,
    required this.field,
    required this.original,
    required this.value,
    required this.onChanged,
    required this.dirty,
    required this.enabled,
    this.errorText,
    this.onBrowse,
  });

  final PrefField field;
  final dynamic original;
  final dynamic value;
  final ValueChanged<dynamic> onChanged;
  final bool dirty;
  final bool enabled;
  final String? errorText;
  final VoidCallback? onBrowse;

  @override
  State<_PrefFieldTile> createState() => _PrefFieldTileState();
}

class _PrefFieldTileState extends State<_PrefFieldTile> {
  late final TextEditingController _controller;
  bool _obscure = true;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: (widget.value ?? '').toString());
  }

  @override
  void didUpdateWidget(covariant _PrefFieldTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value && _controller.text != (widget.value ?? '').toString()) {
      _controller.text = (widget.value ?? '').toString();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final field = widget.field;
    Widget control;
    if (field.kind == PrefKind.boolean) {
      control = Align(
        alignment: Alignment.centerRight,
        child: Switch.adaptive(
          value: widget.value == true,
          onChanged: widget.enabled ? (v) => widget.onChanged(v) : null,
        ),
      );
    } else if (field.kind == PrefKind.select) {
      final selected = widget.value is int ? widget.value as int : int.tryParse(widget.value?.toString() ?? '');
      final options = <({int value, String label})>[for (final o in field.options) (value: o.value as int, label: o.label)];
      if (selected != null && !options.any((o) => o.value == selected)) {
        options.add((value: selected, label: 'Current value ($selected)'));
      }
      control = AppSelect<int>(
        value: selected,
        items: options,
        onChanged: widget.enabled ? (v) => widget.onChanged(v ?? selected ?? 0) : null,
      );
    } else if (field.kind == PrefKind.selectString) {
      final selected = widget.value?.toString();
      final options = <({String value, String label})>[for (final o in field.options) (value: o.value.toString(), label: o.label)];
      if (selected != null && !options.any((o) => o.value == selected)) {
        options.add((value: selected, label: 'Current value ($selected)'));
      }
      control = AppSelect<String>(
        value: selected,
        items: options,
        onChanged: widget.enabled ? (v) => widget.onChanged(v ?? selected ?? '') : null,
      );
    } else {
      final numeric = field.kind == PrefKind.integer || field.kind == PrefKind.number;
      final textField = TextField(
        controller: _controller,
        enabled: widget.enabled,
        obscureText: field.kind == PrefKind.secret && _obscure,
        autocorrect: false,
        style: TextStyle(fontSize: 12.5, fontFamily: field.kind == PrefKind.secret || field.key.contains('path') || field.key.contains('dir') ? 'Menlo' : null),
        keyboardType: numeric ? TextInputType.numberWithOptions(decimal: field.kind == PrefKind.number, signed: true) : TextInputType.text,
        inputFormatters: numeric ? [FilteringTextInputFormatter.allow(RegExp(field.kind == PrefKind.number ? r'[-0-9.]' : r'[-0-9]'))] : null,
        decoration: InputDecoration(
          hintText: field.kind == PrefKind.secret ? 'Unchanged (write-only)' : (widget.original == null ? 'Not set' : null),
          errorText: widget.errorText,
          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          suffixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          suffixIcon: field.kind == PrefKind.secret
              ? IconButton(
                  tooltip: _obscure ? 'Show value' : 'Hide value',
                  icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 16),
                  onPressed: () => setState(() => _obscure = !_obscure),
                )
              : null,
        ),
        onChanged: (v) {
          widget.onChanged(v);
          setState(() {});
        },
      );
      control = widget.onBrowse != null
          ? Row(
              children: [
                Expanded(child: textField),
                const SizedBox(width: 6),
                AppIconButton(icon: Icons.folder_open_rounded, tooltip: 'Browse server folders', onPressed: widget.enabled ? widget.onBrowse : null),
              ],
            )
          : textField;
    }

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
                Row(
                  children: [
                    Flexible(child: Text(field.label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                    if (widget.dirty) ...[
                      const SizedBox(width: 6),
                      Container(width: 6, height: 6, decoration: BoxDecoration(color: palette.warning, shape: BoxShape.circle)),
                    ],
                  ],
                ),
                if (field.description.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(field.description, style: TextStyle(fontSize: 11.5, color: palette.muted, height: 1.35))),
                if (field.kind == PrefKind.secret) Padding(padding: const EdgeInsets.only(top: 2), child: Text('Write-only · leave blank to keep the saved value', style: TextStyle(fontSize: 11, color: palette.muted.withValues(alpha: 0.85)))),
              ],
            ),
          ),
          const SizedBox(width: 18),
          SizedBox(width: 250, child: Padding(padding: const EdgeInsets.only(top: 1), child: control)),
        ],
      ),
    );
  }
}
