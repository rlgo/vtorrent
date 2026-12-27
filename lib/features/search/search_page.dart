import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/errors.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../state/app_providers.dart';
import '../../widgets/common.dart';
import '../../widgets/data_table.dart';
import '../../widgets/app_icons.dart';

typedef _SearchRow = ({String key, Map<String, dynamic> data});

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  static const _columnIds = [
    'name',
    'size',
    'seeds',
    'leech',
    'engine',
    'actions',
  ];

  final _pattern = TextEditingController();

  List<Map<String, dynamic>> _plugins = const [];
  List<Map<String, dynamic>> _jobs = const [];
  int? _activeJobId;
  final Map<int, List<Map<String, dynamic>>> _results = {};
  final Map<int, int> _totals = {};
  bool _loading = true;
  bool _starting = false;
  bool _fetching = false;
  String? _error;
  String _pluginSelection = 'enabled';
  String _category = 'all';
  Timer? _timer;
  TableSelection _selection = TableSelection.empty;
  String _sortId = 'seeds';
  bool _sortAscending = false;
  Map<String, double> _widths = {};

  @override
  void initState() {
    super.initState();
    _widths = {
      ...?ref.read(settingsProvider).detailColumnWidths['search-results'],
    };
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pattern.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    final client = ref.read(clientProvider);
    if (client == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait<dynamic>([
        client.searchPlugins(),
        client.searchStatus(),
      ]);
      if (!mounted) return;
      final plugins = results[0] as List<Map<String, dynamic>>;
      final jobs = results[1] as List<Map<String, dynamic>>;
      setState(() {
        _plugins = plugins;
        _jobs = jobs;
        _loading = false;
        if (jobs.isNotEmpty) {
          final running = jobs.where((j) => j['status'] == 'Running').toList();
          _activeJobId =
              (running.isNotEmpty ? running.first : jobs.first)['id'] as int?;
        }
      });
      if (_activeJobId != null) await _fetchResults(_activeJobId!);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = describeError(e);
      });
    }
  }

  Future<void> _reloadPlugins() async {
    final client = ref.read(clientProvider);
    if (client == null) return;
    try {
      final plugins = await client.searchPlugins();
      if (mounted) setState(() => _plugins = plugins);
    } catch (e) {
      if (mounted) showAppSnack(context, describeError(e), error: true);
    }
  }

  Future<void> _tick() async {
    if (!mounted || _fetching || _loading) return;
    final client = ref.read(clientProvider);
    if (client == null) return;
    final hasRunning = _jobs.any((j) => j['status'] == 'Running');
    if (!hasRunning && _activeJobId == null) return;
    _fetching = true;
    try {
      final statuses = await client.searchStatus();
      if (!mounted) return;
      final changed = !_sameJobs(statuses, _jobs);
      final prevRunning = hasRunning;
      if (changed) setState(() => _jobs = statuses);
      final stillRunning = statuses.any((j) => j['status'] == 'Running');
      final active = _activeJobId;
      if (active != null && statuses.any((j) => (j['id'] as int?) == active)) {
        if (stillRunning || prevRunning)
          await _fetchResults(active, silent: true);
      }
    } catch (_) {
      // Silent background failure; connection banner handles transport state.
    } finally {
      _fetching = false;
    }
  }

  bool _sameJobs(List<Map<String, dynamic>> a, List<Map<String, dynamic>> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i]['id'] != b[i]['id'] ||
          a[i]['status'] != b[i]['status'] ||
          a[i]['total'] != b[i]['total'])
        return false;
    }
    return true;
  }

  Future<void> _fetchResults(int id, {bool silent = false}) async {
    final client = ref.read(clientProvider);
    if (client == null) return;
    try {
      final data = await client.searchResults(id, limit: 500, offset: 0);
      if (!mounted) return;
      final results =
          (data['results'] as List?)
              ?.whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList() ??
          const <Map<String, dynamic>>[];
      setState(() {
        _results[id] = results;
        _totals[id] = (data['total'] as num?)?.toInt() ?? results.length;
        if (id == _activeJobId) {
          _selection = _selection.prune(_searchRows(results).map((r) => r.key));
        }
      });
    } catch (e) {
      if (!silent && mounted)
        showAppSnack(context, describeError(e), error: true);
    }
  }

  Future<void> _startSearch() async {
    final pattern = _pattern.text.trim();
    if (pattern.isEmpty) {
      showAppSnack(context, 'Enter something to search for.', error: true);
      return;
    }
    final client = ref.read(clientProvider);
    if (client == null) return;
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      final id = await client.searchStart(
        pattern: pattern,
        plugins: _pluginSelection,
        category: _category,
      );
      final jobs = await client.searchStatus();
      if (!mounted) return;
      setState(() {
        _jobs = jobs;
        _activeJobId = id;
        _results[id] = [];
        _totals[id] = 0;
        _selection = TableSelection.empty;
        _starting = false;
      });
      await _fetchResults(id);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _error = describeError(e);
      });
    }
  }

  Future<void> _stopJob(int id) async {
    try {
      await ref.read(clientProvider)!.searchStop(id);
      await _tick();
    } catch (e) {
      if (mounted) showAppSnack(context, describeError(e), error: true);
    }
  }

  Future<void> _deleteJob(int id) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Close search?',
      message: 'The search tab and its results will be removed from qBittorrent. Torrents you already sent to qBittorrent are not affected.',
      confirmLabel: 'Close search',
    );
    if (!ok || !mounted) return;
    try {
      await ref.read(clientProvider)!.searchDelete(id);
      final jobs = await ref.read(clientProvider)!.searchStatus();
      if (!mounted) return;
      setState(() {
        _jobs = jobs;
        _results.remove(id);
        _totals.remove(id);
        if (_activeJobId == id) {
          _activeJobId = jobs.isEmpty ? null : jobs.first['id'] as int?;
          _selection = TableSelection.empty;
          if (_activeJobId != null) _fetchResults(_activeJobId!);
        }
      });
    } catch (e) {
      if (mounted) showAppSnack(context, describeError(e), error: true);
    }
  }

  Future<void> _addResult(Map<String, dynamic> result) async {
    final url = (result['fileUrl'] ?? '').toString();
    final plugin = (result['engineName'] ?? '').toString();
    if (url.isEmpty) {
      showAppSnack(
        context,
        'This result has no download link. Open its details page instead.',
        error: true,
      );
      return;
    }
    try {
      await ref
          .read(clientProvider)!
          .searchDownloadTorrent(pluginName: plugin, torrentUrl: url);
      ref.read(sessionProvider.notifier).requestSync();
      if (mounted)
        showAppSnack(
          context,
          'Sent to qBittorrent: ${(result['fileName'] ?? 'torrent').toString()}',
        );
    } catch (e) {
      if (mounted) showAppSnack(context, describeError(e), error: true);
    }
  }

  Future<void> _openUrl(String? url) async {
    if (url == null || url.isEmpty) return;
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      if (mounted) showAppSnack(context, describeError(e), error: true);
    }
  }

  List<_SearchRow> _searchRows(List<Map<String, dynamic>> raw) {
    final rows = <_SearchRow>[];
    final seen = <String, int>{};
    for (final r in raw) {
      final base =
          '${r['engineName'] ?? ''}|${r['fileUrl'] ?? ''}|${r['fileName'] ?? ''}';
      final n = (seen[base] ?? 0) + 1;
      seen[base] = n;
      rows.add((key: n == 1 ? base : '$base#$n', data: r));
    }
    return rows;
  }

  String _detailsUrl(Map<String, dynamic> r) {
    final descr = (r['descrLink'] ?? '').toString();
    if (descr.isNotEmpty) return descr;
    return (r['siteUrl'] ?? '').toString();
  }

  void _onSort(String id) {
    setState(() {
      if (_sortId == id) {
        _sortAscending = !_sortAscending;
      } else {
        _sortId = id;
        _sortAscending = id != 'seeds' && id != 'size' && id != 'leech';
      }
    });
  }

  void _persistWidths() {
    final widths = Map<String, double>.from(_widths);
    ref.read(settingsProvider.notifier).patch((s) {
      final next = {...s.detailColumnWidths};
      next['search-results'] = widths;
      return s.copyWith(detailColumnWidths: next);
    });
  }

  void _onReorder(String fromId, String targetId, bool insertAfter) {
    final current = resolveColumnOrder(
      _columnIds,
      ref.read(settingsProvider).columnOrder['search-results'],
    );
    final ids = [...current]..remove(fromId);
    final index = ids.indexOf(targetId);
    if (index < 0) return;
    ids.insert(insertAfter ? index + 1 : index, fromId);
    ref.read(settingsProvider.notifier).patch((s) {
      final next = {...s.columnOrder};
      next['search-results'] = ids;
      return s.copyWith(columnOrder: next);
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final activeJob = _jobs
        .where((j) => (j['id'] as int?) == _activeJobId)
        .firstOrNull;
    final pluginItems = <({String value, String label})>[
      (value: 'enabled', label: 'All plugins'),
      ..._plugins
          .where((p) => p['enabled'] == true)
          .map(
            (p) => (
              value: (p['name'] ?? '').toString(),
              label: (p['fullName'] ?? p['name'] ?? '').toString(),
            ),
          ),
    ];
    if (!pluginItems.any((e) => e.value == _pluginSelection))
      _pluginSelection = 'enabled';
    final categories = <({String value, String label})>[
      (value: 'all', label: 'All categories'),
      for (final c in const [
        ('anime', 'Anime'),
        ('books', 'Books'),
        ('games', 'Games'),
        ('movies', 'Movies'),
        ('music', 'Music'),
        ('software', 'Software'),
        ('tv', 'TV shows'),
      ])
        (value: c.$1, label: c.$2),
    ];

    final Widget body;
    if (_loading) {
      body = const LoadingView(label: 'Loading search jobs and plugins…');
    } else if (_error != null && _plugins.isEmpty && _jobs.isEmpty) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: InlineError(message: _error!, onRetry: _bootstrap),
        ),
      );
    } else if (_plugins.isEmpty) {
      body = EmptyState(
        icon: AppIcons.extension,
        title: 'No search plugins installed',
        message: 'qBittorrent search plugins let the server query torrent sites. Install one or more plugins, then search from here. Python must be available to qBittorrent for search to work.',
        action: AppButton(
          label: 'Manage plugins',
          icon: AppIcons.extension,
          variant: AppButtonVariant.primary,
          onPressed: _openPluginManager,
        ),
      );
    } else if (_activeJobId == null || activeJob == null) {
      body = EmptyState(
        icon: AppIcons.manageSearch,
        title: 'Search torrents across your plugins',
        message: 'Enter a name above, choose which plugins to query and start a search. Results can be sent straight to qBittorrent.',
        action: _plugins.any((p) => p['enabled'] == true)
            ? null
            : AppButton(
                label: 'Enable a search plugin',
                icon: AppIcons.extension,
                variant: AppButtonVariant.primary,
                onPressed: _openPluginManager,
              ),
      );
    } else {
      body = _buildResults(context, activeJob);
    }

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          decoration: BoxDecoration(
            color: palette.panel.withValues(alpha: context.isDark ? 0.5 : 0.82),
            border: Border(bottom: BorderSide(color: palette.border)),
          ),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 36,
                  child: TextField(
                    controller: _pattern,
                    onSubmitted: (_) => _startSearch(),
                    style: const TextStyle(fontSize: 13),
                    decoration: const InputDecoration(
                      hintText: 'Search for a torrent…',
                      prefixIcon: Icon(AppIcons.search, size: 18),
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 9,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 190,
                child: AppSelect<String>(
                  value: _pluginSelection,
                  items: pluginItems,
                  onChanged: _starting
                      ? null
                      : (v) =>
                            setState(() => _pluginSelection = v ?? 'enabled'),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 150,
                child: AppSelect<String>(
                  value: _category,
                  items: categories,
                  onChanged: _starting
                      ? null
                      : (v) => setState(() => _category = v ?? 'all'),
                ),
              ),
              const SizedBox(width: 8),
              AppButton(
                label: 'Search',
                icon: AppIcons.travelExplore,
                variant: AppButtonVariant.primary,
                busy: _starting,
                onPressed: _starting ? null : _startSearch,
              ),
              if (activeJob != null) ...[
                const SizedBox(width: 4),
                if (activeJob['status'] == 'Running')
                  AppIconButton(
                    key: const ValueKey('search-stop'),
                    icon: AppIcons.stop,
                    tooltip: 'Stop search',
                    onPressed: () => _stopJob(activeJob['id'] as int),
                  ),
                AppIconButton(
                  key: const ValueKey('search-close'),
                  icon: AppIcons.close,
                  tooltip: 'Close search',
                  onPressed: () => _deleteJob(activeJob['id'] as int),
                ),
              ],
              const SizedBox(width: 4),
              AppIconButton(
                icon: AppIcons.extension,
                tooltip: 'Manage search plugins',
                onPressed: _openPluginManager,
              ),
            ],
          ),
        ),
        Expanded(child: body),
        Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: palette.border)),
            color: palette.panel.withValues(alpha: context.isDark ? 0.55 : 0.8),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  () {
                    final plugins =
                        '${_plugins.where((p) => p['enabled'] == true).length} of ${_plugins.length} plugins enabled';
                    if (activeJob == null) return plugins;
                    final id = activeJob['id'] as int;
                    final count = _results[id]?.length ?? 0;
                    final total =
                        _totals[id] ??
                        (activeJob['total'] as num?)?.toInt() ??
                        count;
                    if (activeJob['status'] == 'Running') {
                      return 'Searching… $count result${count == 1 ? '' : 's'} so far · $plugins';
                    }
                    return '$count loaded${total != count ? ' · $total reported' : ''} · $plugins';
                  }(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: palette.muted),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                'Search runs on the qBittorrent server via installed plugins',
                style: TextStyle(fontSize: 11.5, color: palette.muted),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildResults(BuildContext context, Map<String, dynamic> job) {
    final id = job['id'] as int;
    final running = job['status'] == 'Running';
    final raw = _results[id] ?? const <Map<String, dynamic>>[];
    final rows = _searchRows(raw);
    final columns = _buildColumns(context);
    final keys = rows.map((r) => r.key).toList(growable: false);
    final byKey = {for (final r in rows) r.key: r};
    final settings = ref.watch(settingsProvider);

    final empty = running
        ? EmptyState(
            icon: AppIcons.hourglassBottom,
            title: 'Waiting for results',
            message:
                '“${job['pattern'] ?? 'Search'}” is running across the selected plugins. Results will appear here as sites respond.',
          )
        : const EmptyState(
            icon: AppIcons.searchOff,
            title: 'No results',
            message: 'The search finished without returning results. Try a different spelling, another category or more plugins.',
          );

    void openResult(_SearchRow row) => _openUrl(_detailsUrl(row.data));

    return AppDataTable<_SearchRow>(
      key: const ValueKey('search-results-table'),
      tableId: 'search-results',
      rows: rows,
      columns: columns,
      rowKey: (r) => r.key,
      selectedKeys: _selection.selected,
      focusedKey: _selection.focusedKey,
      sortId: _sortId,
      sortAscending: _sortAscending,
      onSort: _onSort,
      widths: _widths,
      alternateRows: settings.useAltRowColors,
      rowHeight: settings.compactRows ? 34 : 38,
      empty: empty,
      onRowTap: (key, {required toggle, required range}) {
        setState(() {
          _selection = range
              ? _selection.extendTo(key, keys)
              : (toggle ? _selection.toggle(key) : _selection.selectOnly(key));
        });
      },
      onRowDoubleTap: (key) {
        final row = byKey[key];
        if (row != null) openResult(row);
      },
      onNavigate: (delta, {required extend}) {
        setState(
          () => _selection = _selection.navigate(keys, delta, extend: extend),
        );
      },
      onActivate: () {
        final key = _selection.focusedKey;
        final row = key == null ? null : byKey[key];
        if (row != null) openResult(row);
      },
      onSelectAll: () =>
          setState(() => _selection = _selection.selectAll(keys)),
      rowContextMenuBuilder: (key) {
        final row = byKey[key];
        if (row == null) return const [];
        final r = row.data;
        final hasUrl = (r['fileUrl'] ?? '').toString().isNotEmpty;
        final detailsUrl = _detailsUrl(r);
        return [
          AppContextMenuItem(
            label: 'Send to qBittorrent',
            icon: AppIcons.download,
            enabled: hasUrl,
            onSelected: () => _addResult(r),
          ),
          AppContextMenuItem(
            label: 'Copy torrent URL',
            icon: AppIcons.link,
            enabled: hasUrl,
            onSelected: () => copyToClipboard(
              context,
              (r['fileUrl'] ?? '').toString(),
              message: 'Torrent URL copied',
            ),
          ),
          AppContextMenuItem(
            label: 'Copy name',
            icon: AppIcons.copy,
            onSelected: () => copyToClipboard(
              context,
              (r['fileName'] ?? '').toString(),
              message: 'Name copied',
            ),
          ),
          AppContextMenuItem(
            label: 'Open details page',
            icon: AppIcons.openInNew,
            enabled: detailsUrl.isNotEmpty,
            onSelected: () => _openUrl(detailsUrl),
          ),
        ];
      },
      onColumnResize: (colId, width) => setState(() => _widths[colId] = width),
      onColumnResizeEnd: _persistWidths,
      onReorder: _onReorder,
    );
  }

  List<AppTableColumn<_SearchRow>> _buildColumns(BuildContext context) {
    final palette = context.palette;
    final muted = TextStyle(fontSize: 12, color: palette.muted);
    final byId = <String, AppTableColumn<_SearchRow>>{
      'name': AppTableColumn<_SearchRow>(
        id: 'name',
        label: 'Name',
        flex: 1,
        minWidth: 220,
        sortValue: (r) => (r.data['fileName'] ?? '').toString().toLowerCase(),
        cell: (context, r) {
          final name = (r.data['fileName'] ?? 'Unnamed').toString();
          return Tooltip(
            message: '$name\nDouble-click to open the details page',
            waitDuration: const Duration(milliseconds: 800),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: context.colors.onSurface,
                ),
              ),
            ),
          );
        },
      ),
      'size': AppTableColumn<_SearchRow>(
        id: 'size',
        label: 'Size',
        width: 90,
        numeric: true,
        sortValue: (r) => (r.data['fileSize'] as num?)?.toInt() ?? -1,
        cell: (context, r) {
          final size = (r.data['fileSize'] as num?)?.toInt() ?? -1;
          return Text(
            size > 0 ? Fmt.bytes(size) : '—',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: muted,
          );
        },
      ),
      'seeds': AppTableColumn<_SearchRow>(
        id: 'seeds',
        label: 'Seeds',
        width: 64,
        numeric: true,
        sortValue: (r) => (r.data['nbSeeders'] as num?)?.toInt() ?? 0,
        cell: (context, r) {
          final seeds = (r.data['nbSeeders'] as num?)?.toInt() ?? 0;
          return Text(
            '$seeds',
            maxLines: 1,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: seeds > 0 ? palette.success : palette.muted,
            ),
          );
        },
      ),
      'leech': AppTableColumn<_SearchRow>(
        id: 'leech',
        label: 'Leech',
        width: 64,
        numeric: true,
        sortValue: (r) => (r.data['nbLeechers'] as num?)?.toInt() ?? 0,
        cell: (context, r) {
          final leech = (r.data['nbLeechers'] as num?)?.toInt() ?? 0;
          return Text(
            '$leech',
            maxLines: 1,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: leech > 0 ? palette.download : palette.muted,
            ),
          );
        },
      ),
      'engine': AppTableColumn<_SearchRow>(
        id: 'engine',
        label: 'Engine',
        width: 130,
        sortValue: (r) =>
            ((r.data['engineFullName'] ?? r.data['engineName'] ?? '') as String)
                .toLowerCase(),
        cell: (context, r) => Text(
          (r.data['engineFullName'] ?? r.data['engineName'] ?? '').toString(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11.5, color: palette.muted),
        ),
      ),
      'actions': AppTableColumn<_SearchRow>(
        id: 'actions',
        label: '',
        width: 84,
        sortable: false,
        resizable: false,
        horizontalPadding: 4,
        tooltip: 'Actions',
        sortValue: (_) => 0,
        cell: (context, r) {
          final data = r.data;
          final hasUrl = (data['fileUrl'] ?? '').toString().isNotEmpty;
          final hasDetails = _detailsUrl(data).isNotEmpty;
          return Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              AppIconButton(
                compact: true,
                icon: AppIcons.download,
                tooltip: 'Send to qBittorrent',
                color: context.colors.primary,
                onPressed: hasUrl ? () => _addResult(data) : null,
              ),
              AppIconButton(
                compact: true,
                icon: AppIcons.openInNew,
                tooltip: 'Open details page',
                onPressed: hasDetails
                    ? () => _openUrl(_detailsUrl(data))
                    : null,
              ),
            ],
          );
        },
      ),
    };
    final order = resolveColumnOrder(
      _columnIds,
      ref.read(settingsProvider).columnOrder['search-results'],
    );
    return [
      for (final id in order)
        if (byId[id] != null) byId[id]!,
    ];
  }

  Future<void> _openPluginManager() async {
    await showDialog<void>(
      context: context,
      builder: (_) => _PluginManagerDialog(),
    );
    if (!mounted) return;
    await _reloadPlugins();
    try {
      final jobs = await ref.read(clientProvider)?.searchStatus();
      if (jobs != null && mounted) setState(() => _jobs = jobs);
    } catch (_) {}
  }
}

class _PluginManagerDialog extends ConsumerStatefulWidget {
  @override
  ConsumerState<_PluginManagerDialog> createState() =>
      _PluginManagerDialogState();
}

class _PluginManagerDialogState extends ConsumerState<_PluginManagerDialog> {
  List<Map<String, dynamic>> _plugins = const [];
  final _source = TextEditingController();
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _source.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final client = ref.read(clientProvider);
    if (client == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final plugins = await client.searchPlugins();
      if (mounted) {
        setState(() {
          _plugins = plugins;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = describeError(e);
        });
      }
    }
  }

  Future<void> _run(Future<void> Function() action, {String? success}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      await _load();
      if (mounted && success != null) showAppSnack(context, success);
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _install() async {
    final sources = _source.text
        .split(RegExp(r'[\r\n|]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (sources.isEmpty) {
      setState(
        () => _error = 'Enter one or more plugin URLs (or paths on the server), separated by new lines.',
      );
      return;
    }
    await _run(() async {
      await ref.read(clientProvider)!.searchInstallPlugin(sources.join('|'));
      _source.clear();
    }, success: 'Search plugin install requested');
  }

  Future<void> _uninstall(Map<String, dynamic> plugin) async {
    final name = (plugin['name'] ?? '').toString();
    final full = (plugin['fullName'] ?? name).toString();
    final ok = await showConfirmDialog(
      context,
      title: 'Uninstall plugin?',
      message:
          '“$full” will be removed from the qBittorrent server. Searches using it will stop working.',
      confirmLabel: 'Uninstall',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await _run(
      () => ref.read(clientProvider)!.searchUninstallPlugin([name]),
      success: 'Plugin uninstalled',
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AppDialog(
      title: 'Search plugins',
      subtitle: 'Plugins run on the qBittorrent server and query torrent sites. Install from the official qBittorrent search plugins repository or a URL you trust.',
      icon: AppIcons.extension,
      width: 700,
      actions: [
        AppButton(label: 'Close', onPressed: () => Navigator.of(context).pop()),
        AppButton(
          label: 'Update all plugins',
          icon: AppIcons.systemUpdateAlt,
          variant: AppButtonVariant.primary,
          onPressed: _busy
              ? null
              : () => _run(
                  () async => ref.read(clientProvider)!.searchUpdatePlugins(),
                  success: 'Plugin update started',
                ),
        ),
      ],
      child: SizedBox(
        height: 470,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _source,
                    decoration: const InputDecoration(
                      labelText: 'Install plugin from URL or server path',
                      hintText: 'https://raw.githubusercontent.com/qbittorrent/search-plugins/master/nova3/engines/…py',
                      prefixIcon: Icon(AppIcons.link, size: 17),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                AppButton(
                  label: 'Install',
                  icon: AppIcons.add,
                  onPressed: _busy ? null : _install,
                ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              InlineError(message: _error!),
            ],
            const SizedBox(height: 12),
            Expanded(
              child: _loading
                  ? const LoadingView(label: 'Loading plugins…')
                  : _plugins.isEmpty
                  ? EmptyState(
                      icon: AppIcons.extensionOff,
                      title: 'No plugins installed',
                      message: 'Install plugins above. You can find the official collection at github.com/qbittorrent/search-plugins.',
                      action: AppButton(
                        label: 'Open official engines folder',
                        icon: AppIcons.openInNew,
                        onPressed: () => launchUrl(
                          Uri.parse(
                            'https://github.com/qbittorrent/search-plugins/tree/master/nova3/engines',
                          ),
                          mode: LaunchMode.externalApplication,
                        ),
                      ),
                    )
                  : ListView.separated(
                      itemCount: _plugins.length,
                      separatorBuilder: (_, _) => Divider(
                        height: 1,
                        color: palette.border.withValues(alpha: 0.5),
                      ),
                      itemBuilder: (context, i) {
                        final p = _plugins[i];
                        final name = (p['name'] ?? '').toString();
                        final enabled = p['enabled'] == true;
                        final categories =
                            (p['supportedCategories'] as List?)?.length ?? 0;
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: [
                              Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  color: context.colors.primary.withValues(
                                    alpha: 0.1,
                                  ),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Icon(
                                  AppIcons.extension,
                                  size: 16,
                                  color: context.colors.primary,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            (p['fullName'] ?? name).toString(),
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Pill(
                                          'v${p['version'] ?? '?'}',
                                          dense: true,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 1),
                                    Text(
                                      '${(p['url'] ?? '').toString()}  ·  $categories categories',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: palette.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Switch.adaptive(
                                value: enabled,
                                onChanged: _busy
                                    ? null
                                    : (v) => _run(
                                        () => ref
                                            .read(clientProvider)!
                                            .searchEnablePlugin([name], v),
                                      ),
                              ),
                              AppIconButton(
                                compact: true,
                                icon: AppIcons.deleteOutline,
                                tooltip: 'Uninstall plugin',
                                color: palette.danger,
                                onPressed: _busy ? null : () => _uninstall(p),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
