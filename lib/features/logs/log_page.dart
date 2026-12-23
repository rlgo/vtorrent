import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../state/app_providers.dart';
import '../../widgets/common.dart';

class LogPage extends ConsumerStatefulWidget {
  const LogPage({super.key});

  @override
  ConsumerState<LogPage> createState() => _LogPageState();
}

class _LogPageState extends ConsumerState<LogPage> {
  int _tab = 0;
  final _filter = TextEditingController();
  final _main = <int, Map<String, dynamic>>{};
  final _peers = <String, Map<String, dynamic>>{};
  int _lastMainId = -1;
  int _lastPeerKey = -1;
  int? _level; // null = all
  bool _loading = true;
  bool _fetching = false;
  String? _error;
  Timer? _timer;
  int _generation = 0;
  bool _autoRefresh = true;

  @override
  void initState() {
    super.initState();
    _reload();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (mounted && _autoRefresh) _poll();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _filter.dispose();
    super.dispose();
  }

  Set<int> get _levels {
    if (_level == null) return const {1, 2, 4, 8};
    return {_level!};
  }

  Future<void> _reload() async {
    _generation++;
    final gen = _generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    _main.clear();
    _peers.clear();
    _lastMainId = -1;
    _lastPeerKey = -1;
    try {
      final client = ref.read(clientProvider)!;
      final mainLogs = await client.mainLog(lastKnownId: -1, levels: _levels);
      final peerLogs = await client.peerLog(lastKnownId: -1);
      if (!mounted || gen != _generation) return;
      setState(() {
        for (final entry in mainLogs) {
          final id = (entry['id'] as num?)?.toInt() ?? 0;
          _main[id] = entry;
          if (id > _lastMainId) _lastMainId = id;
        }
        for (final entry in peerLogs) {
          final ts = (entry['timestamp'] as num?)?.toInt() ?? 0;
          final key = '$ts|${entry['ip']}|${entry['reason']}';
          _peers[key] = entry;
          if (ts > _lastPeerKey) _lastPeerKey = ts;
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _error = describeError(e);
      });
    }
  }

  Future<void> _poll() async {
    if (_fetching || _loading) return;
    final client = ref.read(clientProvider);
    if (client == null) return;
    final gen = _generation;
    _fetching = true;
    try {
      if (_tab == 0) {
        final entries = await client.mainLog(lastKnownId: _lastMainId, levels: _levels);
        if (!mounted || gen != _generation) return;
        if (entries.isNotEmpty) {
          setState(() {
            for (final entry in entries) {
              final id = (entry['id'] as num?)?.toInt() ?? 0;
              _main[id] = entry;
              if (id > _lastMainId) _lastMainId = id;
            }
          });
        }
      } else {
        final entries = await client.peerLog(lastKnownId: _lastPeerKey);
        if (!mounted || gen != _generation) return;
        if (entries.isNotEmpty) {
          setState(() {
            for (final entry in entries) {
              final ts = (entry['timestamp'] as num?)?.toInt() ?? 0;
              _peers['$ts|${entry['ip']}|${entry['reason']}'] = entry;
              if (ts > _lastPeerKey) _lastPeerKey = ts;
            }
          });
        }
      }
    } catch (_) {
      // Background log polling failures are silent; the connection banner
      // already reports transport issues.
    } finally {
      _fetching = false;
    }
  }

  Future<void> _switchTab(int index) async {
    if (_tab == index) return;
    setState(() => _tab = index);
    await _poll();
  }

  String _levelName(int type) => switch (type) {
        1 => 'NORMAL',
        2 => 'INFO',
        4 => 'WARNING',
        8 => 'CRITICAL',
        _ => 'LOG',
      };

  Color _levelColor(int type, AppPalette palette) => switch (type) {
        1 => palette.muted,
        2 => palette.download,
        4 => palette.warning,
        8 => palette.danger,
        _ => palette.muted,
      };

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final query = _filter.text.trim().toLowerCase();
    final mainEntries = _main.values.where((e) => (e['message'] ?? '').toString().toLowerCase().contains(query)).toList()
      ..sort((a, b) => ((b['id'] as num?) ?? 0).compareTo((a['id'] as num?) ?? 0));
    final peerEntries = _peers.values.where((e) => '${e['ip']} ${e['reason']}'.toLowerCase().contains(query)).toList()
      ..sort((a, b) => ((b['timestamp'] as num?) ?? 0).compareTo((a['timestamp'] as num?) ?? 0));
    if (mainEntries.length > 3000) mainEntries.removeRange(3000, mainEntries.length);
    if (peerEntries.length > 3000) peerEntries.removeRange(3000, peerEntries.length);

    return Column(
      children: [
        Container(
          height: 50,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: palette.border))),
          child: Row(
            children: [
              _Segment(
                options: const ['General', 'Blocked IPs'],
                index: _tab,
                onChanged: _switchTab,
              ),
              const SizedBox(width: 12),
              if (_tab == 0) ...[
                SizedBox(
                  width: 132,
                  child: AppSelect<int?>(
                    value: _level,
                    items: const [
                      (value: null, label: 'All levels'),
                      (value: 1, label: 'Normal'),
                      (value: 2, label: 'Info'),
                      (value: 4, label: 'Warning'),
                      (value: 8, label: 'Critical'),
                    ],
                    onChanged: (v) {
                      setState(() => _level = v);
                      _reload();
                    },
                  ),
                ),
                const SizedBox(width: 8),
              ],
              SizedBox(
                width: 230,
                height: 34,
                child: TextField(
                  controller: _filter,
                  onChanged: (_) => setState(() {}),
                  style: const TextStyle(fontSize: 12.5),
                  decoration: InputDecoration(
                    hintText: _tab == 0 ? 'Filter log messages…' : 'Filter IP or reason…',
                    prefixIcon: const Icon(Icons.search_rounded, size: 16),
                    prefixIconConstraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    suffixIcon: _filter.text.isEmpty ? null : AppIconButton(compact: true, icon: Icons.close_rounded, tooltip: 'Clear filter', onPressed: () => setState(_filter.clear)),
                  ),
                ),
              ),
              const Spacer(),
              Tooltip(
                message: _autoRefresh ? 'Auto-refresh is on' : 'Auto-refresh is paused',
                child: AppInkWell(
                  borderRadius: BorderRadius.circular(7),
                  onTap: () => setState(() => _autoRefresh = !_autoRefresh),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
                    child: Row(
                      children: [
                        Container(width: 7, height: 7, decoration: BoxDecoration(color: _autoRefresh ? palette.success : palette.muted, shape: BoxShape.circle)),
                        const SizedBox(width: 5),
                        Text(_autoRefresh ? 'Live' : 'Paused', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: _autoRefresh ? palette.success : palette.muted)),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              AppIconButton(compact: true, icon: Icons.copy_rounded, tooltip: 'Copy visible entries', onPressed: () {
                  final text = _tab == 0
                      ? mainEntries.map((e) => '${Fmt.dateTime((e['timestamp'] as num?)?.toInt())} [${_levelName((e['type'] as num?)?.toInt() ?? 1)}] ${e['message']}').join('\n')
                      : peerEntries.map((e) => '${Fmt.dateTime((e['timestamp'] as num?)?.toInt())} ${e['ip']} ${e['reason']}').join('\n');
                  copyToClipboard(context, text, message: 'Log copied to clipboard');
                }),
              AppIconButton(icon: Icons.refresh_rounded, tooltip: 'Reload log', onPressed: _loading ? null : _reload),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? const LoadingView(label: 'Loading log…')
              : _error != null
                  ? Center(child: Padding(padding: const EdgeInsets.all(24), child: InlineError(message: _error!, onRetry: _reload)))
                  : _tab == 0
                      ? _buildMainLog(context, mainEntries)
                      : _buildPeerLog(context, peerEntries),
        ),
        Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: palette.border)), color: palette.panel.withValues(alpha: context.isDark ? 0.55 : 0.8)),
          child: Row(
            children: [
              Text(
                '${_tab == 0 ? mainEntries.length : peerEntries.length} entr${(_tab == 0 ? mainEntries.length : peerEntries.length) == 1 ? 'y' : 'ies'} · newest first${query.isNotEmpty ? ' · filtered' : ''}',
                style: TextStyle(fontSize: 11.5, color: palette.muted),
              ),
              const Spacer(),
              Text('qBittorrent execution log', style: TextStyle(fontSize: 11.5, color: palette.muted)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMainLog(BuildContext context, List<Map<String, dynamic>> entries) {
    final palette = context.palette;
    if (entries.isEmpty) {
      return EmptyState(
        icon: Icons.receipt_long_outlined,
        title: _main.isEmpty ? 'No log messages' : 'No messages match the filter',
        message: _main.isEmpty ? 'qBittorrent has not reported any messages at the selected level.' : 'Try a different search term or log level.',
      );
    }
    return Container(
      color: context.isDark ? const Color(0xFF0B1119) : const Color(0xFFFBFCFE),
      child: Column(
        children: [
          Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(color: palette.panelAlt, border: Border(bottom: BorderSide(color: palette.border))),
            child: Row(
              children: [
                SizedBox(width: 138, child: Text('TIME', style: _headStyle(palette))),
                SizedBox(width: 76, child: Text('LEVEL', style: _headStyle(palette))),
                Expanded(child: Text('MESSAGE', style: _headStyle(palette))),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: entries.length,
              itemExtent: 30,
              itemBuilder: (context, i) {
                final e = entries[i];
                final type = (e['type'] as num?)?.toInt() ?? 1;
                final color = _levelColor(type, palette);
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: i.isOdd ? palette.rowAlternate.withValues(alpha: 0.4) : Colors.transparent,
                    border: Border(bottom: BorderSide(color: palette.border.withValues(alpha: 0.35))),
                  ),
                  child: Row(
                    children: [
                      SizedBox(width: 138, child: Text(Fmt.dateTime((e['timestamp'] as num?)?.toInt()), style: TextStyle(fontSize: 11.5, fontFamily: 'Menlo', color: palette.muted))),
                      SizedBox(
                        width: 76,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                            decoration: BoxDecoration(color: color.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(4)),
                            child: Text(_levelName(type), style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, letterSpacing: 0.3, color: color)),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Tooltip(
                          message: (e['message'] ?? '').toString(),
                          waitDuration: const Duration(milliseconds: 800),
                          child: Text((e['message'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontFamily: 'Menlo', color: context.colors.onSurface.withValues(alpha: 0.9))),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPeerLog(BuildContext context, List<Map<String, dynamic>> entries) {
    final palette = context.palette;
    if (entries.isEmpty) {
      return const EmptyState(
        icon: Icons.shield_outlined,
        title: 'No blocked peers',
        message: 'IPs blocked by qBittorrent’s IP filter or ban list appear here. Log only shows entries since the log was cleared.',
      );
    }
    return Container(
      color: context.isDark ? const Color(0xFF0B1119) : const Color(0xFFFBFCFE),
      child: Column(
        children: [
          Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(color: palette.panelAlt, border: Border(bottom: BorderSide(color: palette.border))),
            child: Row(
              children: [
                SizedBox(width: 138, child: Text('TIME', style: _headStyle(palette))),
                SizedBox(width: 150, child: Text('IP ADDRESS', style: _headStyle(palette))),
                Expanded(child: Text('REASON', style: _headStyle(palette))),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: entries.length,
              itemExtent: 32,
              itemBuilder: (context, i) {
                final e = entries[i];
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: i.isOdd ? palette.rowAlternate.withValues(alpha: 0.4) : Colors.transparent,
                    border: Border(bottom: BorderSide(color: palette.border.withValues(alpha: 0.35))),
                  ),
                  child: Row(
                    children: [
                      SizedBox(width: 138, child: Text(Fmt.dateTime((e['timestamp'] as num?)?.toInt()), style: TextStyle(fontSize: 11.5, fontFamily: 'Menlo', color: palette.muted))),
                      SizedBox(width: 150, child: Text((e['ip'] ?? '').toString(), style: const TextStyle(fontSize: 12, fontFamily: 'Menlo', fontWeight: FontWeight.w600))),
                      Expanded(child: Text((e['reason'] ?? 'Blocked').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: context.colors.onSurface.withValues(alpha: 0.9)))),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  TextStyle _headStyle(AppPalette palette) => TextStyle(fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.7, color: palette.muted);
}

class _Segment extends StatelessWidget {
  const _Segment({required this.options, required this.index, required this.onChanged});
  final List<String> options;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(color: palette.panelAlt, borderRadius: BorderRadius.circular(8), border: Border.all(color: palette.border)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(options.length, (i) {
          final selected = i == index;
          return AppInkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => onChanged(i),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5.5),
              decoration: BoxDecoration(color: selected ? palette.panel : Colors.transparent, borderRadius: BorderRadius.circular(6), boxShadow: selected ? [BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 3, offset: const Offset(0, 1))] : null),
              child: Text(options[i], style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: selected ? context.colors.onSurface : palette.muted)),
            ),
          );
        }),
      ),
    );
  }
}
