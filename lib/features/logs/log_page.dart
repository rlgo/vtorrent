import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../data/local_store.dart';
import '../../state/app_providers.dart';
import '../../widgets/common.dart';
import '../../widgets/data_table.dart';

class LogPage extends ConsumerStatefulWidget {
  const LogPage({super.key});

  @override
  ConsumerState<LogPage> createState() => _LogPageState();
}

class _LogPageState extends ConsumerState<LogPage> {
  static const _mainOrder = ['time', 'level', 'message'];
  static const _peerOrder = ['time', 'ip', 'reason'];
  static const _maxEntries = 3000;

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

  TableSelection _mainSelection = TableSelection.empty;
  TableSelection _peerSelection = TableSelection.empty;
  String _mainSort = 'time';
  bool _mainSortAscending = false;
  String _peerSort = 'time';
  bool _peerSortAscending = false;
  Map<String, double> _mainWidths = {};
  Map<String, double> _peerWidths = {};

  @override
  void initState() {
    super.initState();
    final savedWidths = ref.read(settingsProvider).detailColumnWidths;
    _mainWidths = {...?savedWidths['log-main']};
    _peerWidths = {...?savedWidths['log-peers']};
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

  String _mainKey(Map<String, dynamic> entry) => '${(entry['id'] as num?)?.toInt() ?? 0}';

  String _peerKey(Map<String, dynamic> entry) {
    final ts = (entry['timestamp'] as num?)?.toInt() ?? 0;
    return '$ts|${entry['ip']}|${entry['reason']}';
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
    _mainSelection = TableSelection.empty;
    _peerSelection = TableSelection.empty;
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
          _peers['$ts|${entry['ip']}|${entry['reason']}'] = entry;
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
            _mainSelection = _mainSelection.prune(_main.keys.map((id) => '$id'));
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
            _peerSelection = _peerSelection.prune(_peers.keys);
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

  // ---------------------------------------------------------------------------
  // Sorting, sizing, ordering and selection for the two log tables
  // ---------------------------------------------------------------------------

  void _onMainSort(String id) {
    setState(() {
      if (_mainSort == id) {
        _mainSortAscending = !_mainSortAscending;
      } else {
        _mainSort = id;
        _mainSortAscending = id != 'time';
      }
    });
  }

  void _onPeerSort(String id) {
    setState(() {
      if (_peerSort == id) {
        _peerSortAscending = !_peerSortAscending;
      } else {
        _peerSort = id;
        _peerSortAscending = id != 'time';
      }
    });
  }

  void _onLogResize(String tableId, String id, double newWidth) {
    setState(() {
      if (tableId == 'log-main') {
        _mainWidths[id] = newWidth;
      } else {
        _peerWidths[id] = newWidth;
      }
    });
  }

  void _persistLogWidths(String tableId) {
    final widths = Map<String, double>.from(tableId == 'log-main' ? _mainWidths : _peerWidths);
    ref.read(settingsProvider.notifier).patch((s) {
      final next = {...s.detailColumnWidths};
      next[tableId] = widths;
      return s.copyWith(detailColumnWidths: next);
    });
  }

  void _onLogReorder(String tableId, List<String> defaults, String fromId, String targetId, bool insertAfter) {
    final current = resolveColumnOrder(defaults, ref.read(settingsProvider).columnOrder[tableId]);
    final ids = [...current]..remove(fromId);
    final index = ids.indexOf(targetId);
    if (index < 0) return;
    ids.insert(insertAfter ? index + 1 : index, fromId);
    ref.read(settingsProvider.notifier).patch((s) {
      final next = {...s.columnOrder};
      next[tableId] = ids;
      return s.copyWith(columnOrder: next);
    });
  }

  List<AppContextMenuEntry> _mainContextMenu(String key) {
    final entry = _main.values.where((e) => _mainKey(e) == key).firstOrNull;
    if (entry == null) return const [];
    setState(() => _mainSelection = _mainSelection.selectOnly(key));
    final ts = Fmt.dateTime((entry['timestamp'] as num?)?.toInt());
    final level = _levelName((entry['type'] as num?)?.toInt() ?? 1);
    final message = (entry['message'] ?? '').toString();
    return [
      AppContextMenuItem(
        label: 'Copy message',
        icon: Icons.copy_rounded,
        enabled: message.isNotEmpty,
        onSelected: message.isEmpty ? null : () => copyToClipboard(context, message, message: 'Log message copied'),
      ),
      AppContextMenuItem(
        label: 'Copy row',
        icon: Icons.content_copy_rounded,
        onSelected: () => copyToClipboard(context, '$ts [$level] $message', message: 'Log row copied'),
      ),
    ];
  }

  List<AppContextMenuEntry> _peerContextMenu(String key) {
    final entry = _peers.values.where((e) => _peerKey(e) == key).firstOrNull;
    if (entry == null) return const [];
    setState(() => _peerSelection = _peerSelection.selectOnly(key));
    final ts = Fmt.dateTime((entry['timestamp'] as num?)?.toInt());
    final ip = (entry['ip'] ?? '').toString();
    final reason = (entry['reason'] ?? 'Blocked').toString();
    return [
      AppContextMenuItem(
        label: 'Copy IP address',
        icon: Icons.copy_rounded,
        enabled: ip.isNotEmpty,
        onSelected: ip.isEmpty ? null : () => copyToClipboard(context, ip, message: 'IP address copied'),
      ),
      AppContextMenuItem(
        label: 'Copy row',
        icon: Icons.content_copy_rounded,
        onSelected: () => copyToClipboard(context, '$ts $ip $reason', message: 'Log row copied'),
      ),
    ];
  }

  List<AppTableColumn<Map<String, dynamic>>> _mainColumns(BuildContext context) {
    final palette = context.palette;
    final colors = context.colors;
    return [
      AppTableColumn<Map<String, dynamic>>(
        id: 'time',
        label: 'Time',
        width: 172,
        sortValue: (e) => (e['timestamp'] as num?)?.toInt() ?? 0,
        cell: (context, e) => Text(
          Fmt.dateTime((e['timestamp'] as num?)?.toInt()),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11.5, fontFamily: 'Menlo', fontWeight: FontWeight.w400, color: palette.muted),
        ),
      ),
      AppTableColumn<Map<String, dynamic>>(
        id: 'level',
        label: 'Level',
        width: 96,
        sortValue: (e) => (e['type'] as num?)?.toInt() ?? 0,
        cell: (context, e) {
          final type = (e['type'] as num?)?.toInt() ?? 1;
          final color = _levelColor(type, palette);
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
            decoration: BoxDecoration(color: color.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(4)),
            child: Text(
              _levelName(type),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w400, letterSpacing: 0.3, color: color),
            ),
          );
        },
      ),
      AppTableColumn<Map<String, dynamic>>(
        id: 'message',
        label: 'Message',
        flex: 1,
        minWidth: 240,
        sortValue: (e) => (e['message'] ?? '').toString().toLowerCase(),
        cell: (context, e) {
          final message = (e['message'] ?? '').toString();
          return Tooltip(
            message: message,
            waitDuration: const Duration(milliseconds: 800),
            child: Text(
              message,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, fontFamily: 'Menlo', fontWeight: FontWeight.w400, color: colors.onSurface.withValues(alpha: 0.9)),
            ),
          );
        },
      ),
    ];
  }

  List<AppTableColumn<Map<String, dynamic>>> _peerColumns(BuildContext context) {
    final colors = context.colors;
    return [
      AppTableColumn<Map<String, dynamic>>(
        id: 'time',
        label: 'Time',
        width: 172,
        sortValue: (e) => (e['timestamp'] as num?)?.toInt() ?? 0,
        cell: (context, e) {
          final palette = context.palette;
          return Text(
            Fmt.dateTime((e['timestamp'] as num?)?.toInt()),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, fontFamily: 'Menlo', fontWeight: FontWeight.w400, color: palette.muted),
          );
        },
      ),
      AppTableColumn<Map<String, dynamic>>(
        id: 'ip',
        label: 'IP Address',
        width: 164,
        sortValue: (e) => (e['ip'] ?? '').toString().toLowerCase(),
        cell: (context, e) => Text(
          (e['ip'] ?? '').toString(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, fontFamily: 'Menlo', fontWeight: FontWeight.w400, color: colors.onSurface),
        ),
      ),
      AppTableColumn<Map<String, dynamic>>(
        id: 'reason',
        label: 'Reason',
        flex: 1,
        minWidth: 220,
        sortValue: (e) => (e['reason'] ?? 'Blocked').toString().toLowerCase(),
        cell: (context, e) => Text(
          (e['reason'] ?? 'Blocked').toString(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: colors.onSurface.withValues(alpha: 0.9)),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final settings = ref.watch(settingsProvider);
    final query = _filter.text.trim().toLowerCase();
    final mainEntries = _main.values.where((e) => (e['message'] ?? '').toString().toLowerCase().contains(query)).toList();
    final mainColumns = _mainColumns(context);
    sortAppTableItems(mainEntries, mainColumns, _mainSort, _mainSortAscending);
    if (mainEntries.length > _maxEntries) mainEntries.removeRange(_maxEntries, mainEntries.length);

    final peerEntries = _peers.values.where((e) => '${e['ip']} ${e['reason']}'.toLowerCase().contains(query)).toList();
    final peerColumns = _peerColumns(context);
    sortAppTableItems(peerEntries, peerColumns, _peerSort, _peerSortAscending);
    if (peerEntries.length > _maxEntries) peerEntries.removeRange(_maxEntries, peerEntries.length);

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
                      ? _buildMainLog(context, mainEntries, mainColumns, settings)
                      : _buildPeerLog(context, peerEntries, peerColumns, settings),
        ),
        Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: palette.border)), color: palette.panel.withValues(alpha: context.isDark ? 0.55 : 0.8)),
          child: Row(
            children: [
              Text(
                '${_tab == 0 ? mainEntries.length : peerEntries.length} entr${(_tab == 0 ? mainEntries.length : peerEntries.length) == 1 ? 'y' : 'ies'} · ${_tab == 0 && _mainSort == 'time' || _tab == 1 && _peerSort == 'time' ? (_tab == 0 ? (_mainSortAscending ? 'oldest first' : 'newest first') : (_peerSortAscending ? 'oldest first' : 'newest first')) : 'sorted'}${query.isNotEmpty ? ' · filtered' : ''}',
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

  Widget _buildMainLog(BuildContext context, List<Map<String, dynamic>> entries, List<AppTableColumn<Map<String, dynamic>>> baseColumns, AppSettings settings) {
    if (entries.isEmpty) {
      return EmptyState(
        icon: Icons.receipt_long_outlined,
        title: _main.isEmpty ? 'No log messages' : 'No messages match the filter',
        message: _main.isEmpty ? 'qBittorrent has not reported any messages at the selected level.' : 'Try a different search term or log level.',
      );
    }
    final byId = {for (final c in baseColumns) c.id: c};
    final order = resolveColumnOrder(_mainOrder, settings.columnOrder['log-main']);
    final columns = [for (final id in order) if (byId[id] != null) byId[id]!];
    final keys = entries.map(_mainKey).toList(growable: false);
    return AppDataTable<Map<String, dynamic>>(
      key: const ValueKey('log-table'),
      tableId: 'log-main',
      rows: entries,
      columns: columns,
      rowKey: _mainKey,
      selectedKeys: _mainSelection.selected,
      focusedKey: _mainSelection.focusedKey,
      sortId: _mainSort,
      sortAscending: _mainSortAscending,
      onSort: _onMainSort,
      widths: _mainWidths,
      alternateRows: settings.useAltRowColors,
      rowHeight: 32,
      onRowTap: (key, {required toggle, required range}) {
        setState(() {
          _mainSelection = range
              ? _mainSelection.extendTo(key, keys)
              : (toggle ? _mainSelection.toggle(key) : _mainSelection.selectOnly(key));
        });
      },
      onNavigate: (delta, {required extend}) {
        setState(() => _mainSelection = _mainSelection.navigate(keys, delta, extend: extend));
      },
      onSelectAll: () => setState(() => _mainSelection = _mainSelection.selectAll(keys)),
      rowContextMenuBuilder: _mainContextMenu,
      onColumnResize: (id, width) => _onLogResize('log-main', id, width),
      onColumnResizeEnd: () => _persistLogWidths('log-main'),
      onReorder: (fromId, targetId, after) => _onLogReorder('log-main', _mainOrder, fromId, targetId, after),
    );
  }

  Widget _buildPeerLog(BuildContext context, List<Map<String, dynamic>> entries, List<AppTableColumn<Map<String, dynamic>>> baseColumns, AppSettings settings) {
    if (entries.isEmpty) {
      return const EmptyState(
        icon: Icons.shield_outlined,
        title: 'No blocked peers',
        message: 'IPs blocked by qBittorrent’s IP filter or ban list appear here. Log only shows entries since the log was cleared.',
      );
    }
    final byId = {for (final c in baseColumns) c.id: c};
    final order = resolveColumnOrder(_peerOrder, settings.columnOrder['log-peers']);
    final columns = [for (final id in order) if (byId[id] != null) byId[id]!];
    final keys = entries.map(_peerKey).toList(growable: false);
    return AppDataTable<Map<String, dynamic>>(
      key: const ValueKey('log-peers-table'),
      tableId: 'log-peers',
      rows: entries,
      columns: columns,
      rowKey: _peerKey,
      selectedKeys: _peerSelection.selected,
      focusedKey: _peerSelection.focusedKey,
      sortId: _peerSort,
      sortAscending: _peerSortAscending,
      onSort: _onPeerSort,
      widths: _peerWidths,
      alternateRows: settings.useAltRowColors,
      rowHeight: 32,
      onRowTap: (key, {required toggle, required range}) {
        setState(() {
          _peerSelection = range
              ? _peerSelection.extendTo(key, keys)
              : (toggle ? _peerSelection.toggle(key) : _peerSelection.selectOnly(key));
        });
      },
      onNavigate: (delta, {required extend}) {
        setState(() => _peerSelection = _peerSelection.navigate(keys, delta, extend: extend));
      },
      onSelectAll: () => setState(() => _peerSelection = _peerSelection.selectAll(keys)),
      rowContextMenuBuilder: _peerContextMenu,
      onColumnResize: (id, width) => _onLogResize('log-peers', id, width),
      onColumnResizeEnd: () => _persistLogWidths('log-peers'),
      onReorder: (fromId, targetId, after) => _onLogReorder('log-peers', _peerOrder, fromId, targetId, after),
    );
  }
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
