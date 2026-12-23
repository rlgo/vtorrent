import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/errors.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../state/app_providers.dart';
import '../../widgets/common.dart';

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final _pattern = TextEditingController();
  final _filter = TextEditingController();
  final _minSeeds = TextEditingController();
  final _maxSeeds = TextEditingController();
  final _minSize = TextEditingController();
  final _maxSize = TextEditingController();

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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final c in [_pattern, _filter, _minSeeds, _maxSeeds, _minSize, _maxSize]) {
      c.dispose();
    }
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
          _activeJobId = (running.isNotEmpty ? running.first : jobs.first)['id'] as int?;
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
        if (stillRunning || prevRunning) await _fetchResults(active, silent: true);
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
      if (a[i]['id'] != b[i]['id'] || a[i]['status'] != b[i]['status'] || a[i]['total'] != b[i]['total']) return false;
    }
    return true;
  }

  Future<void> _fetchResults(int id, {bool silent = false}) async {
    final client = ref.read(clientProvider);
    if (client == null) return;
    try {
      final data = await client.searchResults(id, limit: 500, offset: 0);
      if (!mounted) return;
      final results = (data['results'] as List?)?.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() ?? const <Map<String, dynamic>>[];
      setState(() {
        _results[id] = results;
        _totals[id] = (data['total'] as num?)?.toInt() ?? results.length;
      });
    } catch (e) {
      if (!silent && mounted) showAppSnack(context, describeError(e), error: true);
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
      final id = await client.searchStart(pattern: pattern, plugins: _pluginSelection, category: _category);
      final jobs = await client.searchStatus();
      if (!mounted) return;
      setState(() {
        _jobs = jobs;
        _activeJobId = id;
        _results[id] = [];
        _totals[id] = 0;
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
      showAppSnack(context, 'This result has no download link. Open its details page instead.', error: true);
      return;
    }
    try {
      await ref.read(clientProvider)!.searchDownloadTorrent(pluginName: plugin, torrentUrl: url);
      ref.read(sessionProvider.notifier).requestSync();
      if (mounted) showAppSnack(context, 'Sent to qBittorrent: ${(result['fileName'] ?? 'torrent').toString()}');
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

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final activeJob = _jobs.where((j) => (j['id'] as int?) == _activeJobId).firstOrNull;
    final pluginItems = <({String value, String label})>[
      (value: 'enabled', label: 'All enabled plugins'),
      (value: 'all', label: 'All plugins'),
      ..._plugins.where((p) => p['enabled'] == true).map((p) => (value: (p['name'] ?? '').toString(), label: (p['fullName'] ?? p['name'] ?? '').toString())),
    ];
    if (!pluginItems.any((e) => e.value == _pluginSelection)) _pluginSelection = 'enabled';
    final categories = <({String value, String label})>[
      (value: 'all', label: 'All categories'),
      for (final c in const [('anime', 'Anime'), ('books', 'Books'), ('games', 'Games'), ('movies', 'Movies'), ('music', 'Music'), ('software', 'Software'), ('tv', 'TV shows')]) (value: c.$1, label: c.$2),
    ];

    final Widget body;
    if (_loading) {
      body = const LoadingView(label: 'Loading search jobs and plugins…');
    } else if (_error != null && _plugins.isEmpty && _jobs.isEmpty) {
      body = Center(child: Padding(padding: const EdgeInsets.all(24), child: InlineError(message: _error!, onRetry: _bootstrap)));
    } else if (_plugins.isEmpty) {
      body = EmptyState(
        icon: Icons.extension_outlined,
        title: 'No search plugins installed',
        message: 'qBittorrent search plugins let the server query torrent sites. Install one or more plugins, then search from here. Python must be available to qBittorrent for search to work.',
        action: AppButton(label: 'Manage plugins', icon: Icons.extension_outlined, variant: AppButtonVariant.primary, onPressed: _openPluginManager),
      );
    } else if (_activeJobId == null || activeJob == null) {
      body = EmptyState(
        icon: Icons.manage_search_rounded,
        title: 'Search torrents across your plugins',
        message: 'Enter a name above, choose which plugins to query and start a search. Results can be sent straight to qBittorrent.',
        action: _plugins.any((p) => p['enabled'] == true)
            ? null
            : AppButton(label: 'Enable a search plugin', icon: Icons.extension_outlined, variant: AppButtonVariant.primary, onPressed: _openPluginManager),
      );
    } else {
      body = _buildResults(context, activeJob);
    }

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          decoration: BoxDecoration(color: palette.panel.withValues(alpha: context.isDark ? 0.5 : 0.82), border: Border(bottom: BorderSide(color: palette.border))),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 36,
                  child: TextField(
                    controller: _pattern,
                    onSubmitted: (_) => _startSearch(),
                    style: const TextStyle(fontSize: 13),
                    decoration: const InputDecoration(hintText: 'Search for a torrent…', prefixIcon: Icon(Icons.search_rounded, size: 18), contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(width: 190, child: AppSelect<String>(value: _pluginSelection, items: pluginItems, onChanged: _starting ? null : (v) => setState(() => _pluginSelection = v ?? 'enabled'))),
              const SizedBox(width: 8),
              SizedBox(width: 150, child: AppSelect<String>(value: _category, items: categories, onChanged: _starting ? null : (v) => setState(() => _category = v ?? 'all'))),
              const SizedBox(width: 8),
              AppButton(label: 'Search', icon: Icons.travel_explore_rounded, variant: AppButtonVariant.primary, busy: _starting, onPressed: _starting ? null : _startSearch),
              const SizedBox(width: 4),
              AppIconButton(icon: Icons.extension_outlined, tooltip: 'Manage search plugins', onPressed: _openPluginManager),
            ],
          ),
        ),
        if (_jobs.isNotEmpty)
          Container(
            height: 42,
            decoration: BoxDecoration(color: palette.panelAlt.withValues(alpha: 0.4), border: Border(bottom: BorderSide(color: palette.border))),
            child: Row(
              children: [
                Expanded(
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    children: _jobs.map((job) {
                      final id = job['id'] as int;
                      final active = id == _activeJobId;
                      final running = job['status'] == 'Running';
                      final pattern = (job['pattern'] ?? 'Search #$id').toString();
                      final total = (job['total'] as num?)?.toInt() ?? 0;
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: AppInkWell(
                          borderRadius: BorderRadius.circular(7),
                          onTap: () {
                            setState(() => _activeJobId = id);
                            _fetchResults(id);
                          },
                          child: Container(
                            padding: const EdgeInsets.fromLTRB(9, 4, 4, 4),
                            decoration: BoxDecoration(
                              color: active ? context.colors.primary.withValues(alpha: 0.14) : Colors.transparent,
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(color: active ? context.colors.primary.withValues(alpha: 0.4) : palette.border),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (running) SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 1.6, color: context.colors.primary)) else Icon(Icons.check_circle_outline_rounded, size: 13, color: palette.muted),
                                const SizedBox(width: 6),
                                ConstrainedBox(constraints: const BoxConstraints(maxWidth: 170), child: Text(pattern, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: active ? context.colors.primary : context.colors.onSurface))),
                                const SizedBox(width: 5),
                                Text('$total', style: TextStyle(fontSize: 10.5, color: palette.muted)),
                                const SizedBox(width: 2),
                                AppIconButton(compact: true, icon: Icons.close_rounded, tooltip: 'Close search', onPressed: () => _deleteJob(id)),
                              ],
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),
        Expanded(child: body),
        Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: palette.border)), color: palette.panel.withValues(alpha: context.isDark ? 0.55 : 0.8)),
          child: Row(
            children: [
              Text('${_plugins.where((p) => p['enabled'] == true).length} of ${_plugins.length} plugins enabled', style: TextStyle(fontSize: 11.5, color: palette.muted)),
              const Spacer(),
              Text('Search runs on the qBittorrent server via installed plugins', style: TextStyle(fontSize: 11.5, color: palette.muted)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildResults(BuildContext context, Map<String, dynamic> job) {
    final palette = context.palette;
    final id = job['id'] as int;
    final running = job['status'] == 'Running';
    final raw = _results[id] ?? const <Map<String, dynamic>>[];
    final total = _totals[id] ?? (job['total'] as num?)?.toInt() ?? raw.length;
    final query = _filter.text.trim().toLowerCase();
    final minSeeds = int.tryParse(_minSeeds.text.trim());
    final maxSeeds = int.tryParse(_maxSeeds.text.trim());
    final minSize = double.tryParse(_minSize.text.trim());
    final maxSize = double.tryParse(_maxSize.text.trim());
    final results = raw.where((r) {
      final name = (r['fileName'] ?? '').toString().toLowerCase();
      if (query.isNotEmpty && !name.contains(query)) return false;
      final seeds = (r['nbSeeders'] as num?)?.toInt() ?? 0;
      if (minSeeds != null && seeds < minSeeds) return false;
      if (maxSeeds != null && seeds > maxSeeds) return false;
      final size = ((r['fileSize'] as num?)?.toDouble() ?? -1) / (1024 * 1024);
      if (minSize != null && size < minSize) return false;
      if (maxSize != null && size > maxSize) return false;
      return true;
    }).toList();

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(color: palette.panelAlt.withValues(alpha: 0.3), border: Border(bottom: BorderSide(color: palette.border))),
          child: Row(
            children: [
              if (running)
                Expanded(
                  child: Row(
                    children: [
                      SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.8, color: context.colors.primary)),
                      const SizedBox(width: 8),
                      Text('Searching… $total result${total == 1 ? '' : 's'} so far', style: TextStyle(fontSize: 12, color: palette.muted)),
                      const SizedBox(width: 8),
                      AppButton(label: 'Stop', icon: Icons.stop_rounded, dense: true, variant: AppButtonVariant.ghost, onPressed: () => _stopJob(id)),
                    ],
                  ),
                )
              else
                Expanded(child: Text('${raw.length} loaded · $total reported by plugins · showing ${results.length} after filters${raw.length >= 500 ? ' (first 500 fetched)' : ''}', style: TextStyle(fontSize: 12, color: palette.muted))),
              _MiniFilter(controller: _filter, hint: 'Filter results', width: 160, onChanged: () => setState(() {})),
              const SizedBox(width: 6),
              _MiniFilter(controller: _minSeeds, hint: 'Min seeds', width: 74, onChanged: () => setState(() {}), numeric: true, tooltip: 'Minimum seeders'),
              const SizedBox(width: 6),
              _MiniFilter(controller: _maxSeeds, hint: 'Max seeds', width: 76, onChanged: () => setState(() {}), numeric: true, tooltip: 'Maximum seeders'),
              const SizedBox(width: 6),
              _MiniFilter(controller: _minSize, hint: 'Min MiB', width: 72, onChanged: () => setState(() {}), numeric: true, tooltip: 'Minimum size in MiB'),
              const SizedBox(width: 6),
              _MiniFilter(controller: _maxSize, hint: 'Max MiB', width: 72, onChanged: () => setState(() {}), numeric: true, tooltip: 'Maximum size in MiB'),
              const SizedBox(width: 4),
              AppIconButton(compact: true, icon: Icons.restart_alt_rounded, tooltip: 'Clear result filters', onPressed: () {
                setState(() {
                  _filter.clear();
                  _minSeeds.clear();
                  _maxSeeds.clear();
                  _minSize.clear();
                  _maxSize.clear();
                });
              }),
            ],
          ),
        ),
        Expanded(
          child: raw.isEmpty
              ? (running
                  ? EmptyState(icon: Icons.hourglass_bottom_rounded, title: 'Waiting for results', message: '“${job['pattern'] ?? 'Search'}” is running across the selected plugins. Results will appear here as sites respond.')
                  : EmptyState(icon: Icons.search_off_rounded, title: 'No results', message: 'The search finished without returning results. Try a different spelling, another category or more plugins.'))
              : results.isEmpty
                  ? const EmptyState(icon: Icons.filter_alt_off_outlined, title: 'No results match the filters', message: 'Relax the name, seed count or size filters to see more results.')
                  : Column(
                      children: [
                        Container(
                          height: 32,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          decoration: BoxDecoration(color: palette.panelAlt, border: Border(bottom: BorderSide(color: palette.border))),
                          child: Row(
                            children: [
                              const SizedBox(width: 34, child: Text('#', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Colors.grey))),
                              Expanded(child: _Head('NAME', palette)),
                              SizedBox(width: 86, child: _Head('SIZE', palette, right: true)),
                              SizedBox(width: 56, child: _Head('SEEDS', palette, right: true)),
                              SizedBox(width: 58, child: _Head('LEECH', palette, right: true)),
                              SizedBox(width: 112, child: _Head('ENGINE', palette)),
                              SizedBox(width: 86, child: _Head('ACTION', palette, right: true)),
                            ],
                          ),
                        ),
                        Expanded(
                          child: ListView.builder(
                            itemCount: results.length,
                            itemExtent: 38,
                            itemBuilder: (context, i) => _ResultRow(
                              index: i + 1,
                              result: results[i],
                              onAdd: () => _addResult(results[i]),
                              onOpen: () => _openUrl((results[i]['descrLink'] ?? results[i]['siteUrl'] ?? '').toString()),
                              onCopyUrl: () => copyToClipboard(context, (results[i]['fileUrl'] ?? '').toString(), message: 'Torrent URL copied'),
                              onCopyName: () => copyToClipboard(context, (results[i]['fileName'] ?? '').toString(), message: 'Name copied'),
                            ),
                          ),
                        ),
                      ],
                    ),
        ),
      ],
    );
  }

  Future<void> _openPluginManager() async {
    await showDialog<void>(context: context, builder: (_) => _PluginManagerDialog());
    if (!mounted) return;
    await _reloadPlugins();
    try {
      final jobs = await ref.read(clientProvider)?.searchStatus();
      if (jobs != null && mounted) setState(() => _jobs = jobs);
    } catch (_) {}
  }
}

class _Head extends StatelessWidget {
  const _Head(this.text, this.palette, {this.right = false});
  final String text;
  final AppPalette palette;
  final bool right;

  @override
  Widget build(BuildContext context) => Align(
        alignment: right ? Alignment.centerRight : Alignment.centerLeft,
        child: Text(text, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 0.6, color: palette.muted)),
      );
}

class _MiniFilter extends StatelessWidget {
  const _MiniFilter({required this.controller, required this.hint, required this.width, required this.onChanged, this.numeric = false, this.tooltip});
  final TextEditingController controller;
  final String hint;
  final double width;
  final VoidCallback onChanged;
  final bool numeric;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final field = SizedBox(
      width: width,
      height: 30,
      child: TextField(
        controller: controller,
        keyboardType: numeric ? TextInputType.number : TextInputType.text,
        inputFormatters: numeric ? [FilteringTextInputFormatter.digitsOnly] : null,
        onChanged: (_) => onChanged(),
        style: const TextStyle(fontSize: 12),
        decoration: InputDecoration(hintText: hint, contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6)),
      ),
    );
    return tooltip == null ? field : Tooltip(message: tooltip!, child: field);
  }
}

class _ResultRow extends StatefulWidget {
  const _ResultRow({required this.index, required this.result, required this.onAdd, required this.onOpen, required this.onCopyUrl, required this.onCopyName});
  final int index;
  final Map<String, dynamic> result;
  final VoidCallback onAdd;
  final VoidCallback onOpen;
  final VoidCallback onCopyUrl;
  final VoidCallback onCopyName;

  @override
  State<_ResultRow> createState() => _ResultRowState();
}

class _ResultRowState extends State<_ResultRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final r = widget.result;
    final name = (r['fileName'] ?? 'Unnamed').toString();
    final size = (r['fileSize'] as num?)?.toInt() ?? -1;
    final seeds = (r['nbSeeders'] as num?)?.toInt() ?? 0;
    final leech = (r['nbLeechers'] as num?)?.toInt() ?? 0;
    final engine = (r['engineFullName'] ?? r['engineName'] ?? '').toString();
    final hasUrl = (r['fileUrl'] ?? '').toString().isNotEmpty;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTap: widget.onOpen,
        onSecondaryTapDown: (details) async {
          final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
          final local = overlay.globalToLocal(details.globalPosition);
          final action = await showMenu<String>(
            context: context,
            position: RelativeRect.fromRect(Rect.fromLTWH(local.dx, local.dy, 0, 0), Offset.zero & overlay.size),
            items: [
              MenuAction(value: 'add', icon: Icons.download_rounded, label: 'Send to qBittorrent', enabled: hasUrl),
              MenuAction(value: 'copyUrl', icon: Icons.link_rounded, label: 'Copy torrent URL', enabled: hasUrl),
              MenuAction(value: 'copyName', icon: Icons.copy_rounded, label: 'Copy name'),
              MenuAction(value: 'open', icon: Icons.open_in_new_rounded, label: 'Open details page', enabled: (r['descrLink'] ?? r['siteUrl'] ?? '').toString().isNotEmpty),
            ],
          );
          if (action == 'add') widget.onAdd();
          if (action == 'copyUrl') widget.onCopyUrl();
          if (action == 'copyName') widget.onCopyName();
          if (action == 'open') widget.onOpen();
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: _hover ? palette.hover : Colors.transparent,
            border: Border(bottom: BorderSide(color: palette.border.withValues(alpha: 0.45))),
          ),
          child: Row(
            children: [
              SizedBox(width: 34, child: Text('${widget.index}', style: TextStyle(fontSize: 11, color: palette.muted))),
              Expanded(
                child: Tooltip(
                  message: '$name\nDouble-click to open the details page',
                  waitDuration: const Duration(milliseconds: 800),
                  child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: context.colors.onSurface)),
                ),
              ),
              SizedBox(width: 86, child: Align(alignment: Alignment.centerRight, child: Text(size > 0 ? Fmt.bytes(size) : '—', style: TextStyle(fontSize: 12, color: palette.muted)))),
              SizedBox(width: 56, child: Align(alignment: Alignment.centerRight, child: Text('$seeds', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: seeds > 0 ? palette.success : palette.muted)))),
              SizedBox(width: 58, child: Align(alignment: Alignment.centerRight, child: Text('$leech', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: leech > 0 ? palette.download : palette.muted)))),
              SizedBox(width: 112, child: Padding(padding: const EdgeInsets.only(left: 8), child: Text(engine, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: palette.muted)))),
              SizedBox(
                width: 86,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    AppIconButton(compact: true, icon: Icons.download_rounded, tooltip: 'Send to qBittorrent', color: context.colors.primary, onPressed: hasUrl ? widget.onAdd : null),
                    AppIconButton(compact: true, icon: Icons.open_in_new_rounded, tooltip: 'Open details page', onPressed: (r['descrLink'] ?? r['siteUrl'] ?? '').toString().isNotEmpty ? widget.onOpen : null),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PluginManagerDialog extends ConsumerStatefulWidget {
  @override
  ConsumerState<_PluginManagerDialog> createState() => _PluginManagerDialogState();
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
    final sources = _source.text.split(RegExp(r'[\r\n|]+')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (sources.isEmpty) {
      setState(() => _error = 'Enter one or more plugin URLs (or paths on the server), separated by new lines.');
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
    final ok = await showConfirmDialog(context, title: 'Uninstall plugin?', message: '“$full” will be removed from the qBittorrent server. Searches using it will stop working.', confirmLabel: 'Uninstall', destructive: true);
    if (!ok || !mounted) return;
    await _run(() => ref.read(clientProvider)!.searchUninstallPlugin([name]), success: 'Plugin uninstalled');
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AppDialog(
      title: 'Search plugins',
      subtitle: 'Plugins run on the qBittorrent server and query torrent sites. Install from the official qBittorrent search plugins repository or a URL you trust.',
      icon: Icons.extension_outlined,
      width: 700,
      actions: [
        AppButton(label: 'Close', onPressed: () => Navigator.of(context).pop()),
        AppButton(label: 'Update all plugins', icon: Icons.system_update_alt_rounded, variant: AppButtonVariant.primary, onPressed: _busy ? null : () => _run(() async => ref.read(clientProvider)!.searchUpdatePlugins(), success: 'Plugin update started')),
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
                    decoration: const InputDecoration(labelText: 'Install plugin from URL or server path', hintText: 'https://raw.githubusercontent.com/qbittorrent/search-plugins/master/nova3/engines/…py', prefixIcon: Icon(Icons.link_rounded, size: 17)),
                  ),
                ),
                const SizedBox(width: 8),
                AppButton(label: 'Install', icon: Icons.add_rounded, onPressed: _busy ? null : _install),
              ],
            ),
            if (_error != null) ...[const SizedBox(height: 8), InlineError(message: _error!)],
            const SizedBox(height: 12),
            Expanded(
              child: _loading
                  ? const LoadingView(label: 'Loading plugins…')
                  : _plugins.isEmpty
                      ? EmptyState(icon: Icons.extension_off_outlined, title: 'No plugins installed', message: 'Install plugins above. You can find the official collection at github.com/qbittorrent/search-plugins.', action: AppButton(label: 'Open official engines folder', icon: Icons.open_in_new_rounded, onPressed: () => launchUrl(Uri.parse('https://github.com/qbittorrent/search-plugins/tree/master/nova3/engines'), mode: LaunchMode.externalApplication)))
                      : ListView.separated(
                          itemCount: _plugins.length,
                          separatorBuilder: (_, _) => Divider(height: 1, color: palette.border.withValues(alpha: 0.5)),
                          itemBuilder: (context, i) {
                            final p = _plugins[i];
                            final name = (p['name'] ?? '').toString();
                            final enabled = p['enabled'] == true;
                            final categories = (p['supportedCategories'] as List?)?.length ?? 0;
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Row(
                                children: [
                                  Container(width: 32, height: 32, decoration: BoxDecoration(color: context.colors.primary.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)), child: Icon(Icons.extension_rounded, size: 16, color: context.colors.primary)),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(children: [
                                          Flexible(child: Text((p['fullName'] ?? name).toString(), overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                                          const SizedBox(width: 6),
                                          Pill('v${p['version'] ?? '?'}', dense: true),
                                        ]),
                                        const SizedBox(height: 1),
                                        Text('${(p['url'] ?? '').toString()}  ·  $categories categories', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: palette.muted)),
                                      ],
                                    ),
                                  ),
                                  Switch.adaptive(value: enabled, onChanged: _busy ? null : (v) => _run(() => ref.read(clientProvider)!.searchEnablePlugin([name], v))),
                                  AppIconButton(compact: true, icon: Icons.delete_outline_rounded, tooltip: 'Uninstall plugin', color: palette.danger, onPressed: _busy ? null : () => _uninstall(p)),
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
