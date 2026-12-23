import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/errors.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../data/qbt_client.dart';
import '../../models/torrent.dart';
import '../../state/app_providers.dart';
import '../../widgets/common.dart';
import '../../widgets/data_table.dart';
import 'torrent_table.dart';

class TorrentDetailsPanel extends ConsumerStatefulWidget {
  const TorrentDetailsPanel({super.key, required this.torrent, required this.onClose, required this.onExport});
  final Torrent torrent;
  final VoidCallback onClose;
  final Future<void> Function(Torrent torrent) onExport;

  @override
  ConsumerState<TorrentDetailsPanel> createState() => _TorrentDetailsPanelState();
}

class _TorrentDetailsPanelState extends ConsumerState<TorrentDetailsPanel> {
  static const _tabs = ['General', 'Files', 'Trackers', 'Peers', 'Web seeds'];
  static const _trackerColumnOrder = ['status', 'url', 'message', 'tier', 'seeds', 'peers', 'leeches', 'downloaded'];
  static const _peerColumnOrder = ['country', 'address', 'port', 'connection', 'flags', 'client', 'progress', 'dl', 'up', 'downloaded', 'uploaded', 'relevance', 'files'];
  int _tab = 0;

  Map<String, dynamic>? _props;
  List<Map<String, dynamic>> _files = const [];
  List<Map<String, dynamic>> _trackers = const [];
  List<Map<String, dynamic>> _peers = const [];
  List<String> _webSeeds = const [];
  List<int> _pieceStates = const [];
  bool _loading = true;
  String? _error;
  Timer? _peerTimer;
  bool _busy = false;
  final _trackersInput = TextEditingController();
  final _webSeedsInput = TextEditingController();
  String _trackerSort = 'tier';
  bool _trackerSortAscending = true;
  String _peerSort = 'dl';
  bool _peerSortAscending = false;
  TableSelection _trackerSelection = TableSelection.empty;
  TableSelection _peerSelection = TableSelection.empty;
  Map<String, double> _trackerWidths = {};
  Map<String, double> _peerWidths = {};

  String get _hash => widget.torrent.hash;
  QbtClient? get _client => ref.read(clientProvider);

  @override
  void initState() {
    super.initState();
    final savedWidths = ref.read(settingsProvider).detailColumnWidths;
    _trackerWidths = {...?savedWidths['trackers']};
    _peerWidths = {...?savedWidths['peers']};
    _loadAll();
    _peerTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (mounted && _tab == 3) _loadPeers();
    });
  }

  @override
  void didUpdateWidget(covariant TorrentDetailsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.torrent.hash != widget.torrent.hash) {
      _trackersInput.clear();
      _webSeedsInput.clear();
      _trackerSelection = TableSelection.empty;
      _peerSelection = TableSelection.empty;
      _loadAll();
    }
  }

  String _trackerKey(Map<String, dynamic> tr) => (tr['url'] ?? '').toString();
  int _trackerTier(Map<String, dynamic> tr) => (tr['tier'] as num?)?.toInt() ?? -1;
  bool _trackerDownloadable(Map<String, dynamic> tr) => _trackerTier(tr) >= 0 && !_trackerKey(tr).startsWith('**');
  String _peerKey(Map<String, dynamic> peer) {
    final key = (peer['_key'] ?? '').toString();
    if (key.isNotEmpty) return key;
    final ip = (peer['ip'] ?? '').toString();
    final port = (peer['port'] as num?)?.toInt() ?? 0;
    if (ip.isNotEmpty) return port > 0 ? '$ip:$port' : ip;
    final i2p = (peer['i2p_dest'] ?? '').toString();
    return i2p.isNotEmpty ? 'i2p:$i2p' : '';
  }

  @override
  void dispose() {
    _peerTimer?.cancel();
    _trackersInput.dispose();
    _webSeedsInput.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    final client = _client;
    if (client == null) return;
    final hash = _hash;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait<dynamic>([
        client.torrentProperties(hash).catchError((_) => <String, dynamic>{}),
        client.torrentFiles(hash).catchError((_) => <Map<String, dynamic>>[]),
        client.torrentTrackers(hash).catchError((_) => <Map<String, dynamic>>[]),
        client.torrentWebSeeds(hash).catchError((_) => <String>[]),
        client.torrentPeers(hash).catchError((_) => <String, dynamic>{}),
        client.pieceStates(hash).catchError((_) => <int>[]),
      ]);
      if (!mounted || hash != _hash) return;
      setState(() {
        _props = results[0] as Map<String, dynamic>;
        _files = results[1] as List<Map<String, dynamic>>;
        _trackers = results[2] as List<Map<String, dynamic>>;
        _webSeeds = results[3] as List<String>;
        final peerData = results[4] as Map<String, dynamic>;
        _peers = _peersFrom(peerData);
        _pieceStates = results[5] as List<int>;
        _trackerSelection = _trackerSelection.prune(_trackers.map(_trackerKey));
        _peerSelection = _peerSelection.prune(_peers.map(_peerKey));
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = describeError(e);
      });
    }
  }

  List<Map<String, dynamic>> _peersFrom(Map<String, dynamic> data) {
    final peers = data['peers'];
    if (peers is! Map) return const [];
    final result = <Map<String, dynamic>>[];
    peers.forEach((key, value) {
      if (value is Map) {
        final map = Map<String, dynamic>.from(value);
        map['_key'] = key.toString();
        result.add(map);
      }
    });
    result.sort((a, b) => ((b['dl_speed'] as num?) ?? 0).compareTo((a['dl_speed'] as num?) ?? 0));
    return result;
  }

  Future<void> _loadPeers() async {
    final client = _client;
    if (client == null) return;
    final hash = _hash;
    try {
      final data = await client.torrentPeers(hash);
      if (!mounted || hash != _hash || _tab != 3) return;
      setState(() {
        _peers = _peersFrom(data);
        _peerSelection = _peerSelection.prune(_peers.map(_peerKey));
      });
    } catch (_) {
      // Keep the last known peer list when a background refresh fails.
    }
  }

  Future<void> _reloadFiles() async {
    final client = _client;
    if (client == null) return;
    try {
      final files = await client.torrentFiles(_hash);
      final props = await client.torrentProperties(_hash);
      if (!mounted) return;
      setState(() {
        _files = files;
        _props = props;
      });
    } catch (e) {
      if (mounted) showAppSnack(context, describeError(e), error: true);
    }
  }

  Future<void> _reloadTrackers() async {
    final client = _client;
    if (client == null) return;
    try {
      final trackers = await client.torrentTrackers(_hash);
      final seeds = await client.torrentWebSeeds(_hash);
      if (!mounted) return;
      setState(() {
        _trackers = trackers;
        _webSeeds = seeds;
        _trackerSelection = _trackerSelection.prune(_trackers.map(_trackerKey));
      });
    } catch (e) {
      if (mounted) showAppSnack(context, describeError(e), error: true);
    }
  }

  Future<void> _run(Future<void> Function() action, {String? success}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (success != null && mounted) showAppSnack(context, success);
    } catch (e) {
      if (mounted) showAppSnack(context, describeError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final t = widget.torrent;
    final statusColor = torrentStatusColor(t, palette);
    return Container(
      key: const ValueKey('details-panel'),
      decoration: BoxDecoration(
        color: palette.panel,
        border: Border(left: BorderSide(color: palette.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 6, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Tooltip(
                        message: t.name,
                        child: Text(t.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, height: 1.25)),
                      ),
                    ),
                    const SizedBox(width: 4),
                    AppIconButton(icon: t.isStopped ? Icons.play_arrow_rounded : Icons.stop_rounded, tooltip: t.isStopped ? 'Start torrent' : 'Stop torrent', onPressed: _busy
                          ? null
                          : () => _run(() async {
                                final client = _client!;
                                if (t.isStopped) {
                                  await client.startTorrents([t.hash]);
                                } else {
                                  await client.stopTorrents([t.hash]);
                                }
                                ref.read(sessionProvider.notifier).requestSync();
                              })),
                    AppIconButton(icon: Icons.copy_rounded, tooltip: 'Copy magnet link', onPressed: () => copyToClipboard(context, t.magnetUri, message: 'Magnet link copied')),
                    AppIconButton(icon: Icons.file_download_outlined, tooltip: 'Export .torrent file', onPressed: () => widget.onExport(t)),
                    AppIconButton(icon: Icons.refresh_rounded, tooltip: 'Reload details', onPressed: _loading ? null : _loadAll),
                    AppIconButton(icon: Icons.close_rounded, tooltip: 'Close details', onPressed: widget.onClose),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(torrentStatusIcon(t), size: 14, color: statusColor),
                    const SizedBox(width: 5),
                    Expanded(child: Text(t.stateLabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: statusColor))),
                    const SizedBox(width: 8),
                    Flexible(child: Text('${Fmt.bytes(t.downloaded)} / ${Fmt.bytes(t.totalSize)}', maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: TextStyle(fontSize: 11.5, color: palette.muted))),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(value: t.progress, minHeight: 6, color: statusColor, backgroundColor: context.colors.onSurface.withValues(alpha: 0.08)),
                ),
                const SizedBox(height: 7),
                Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 2,
                        children: [
                          _MiniStat(icon: Icons.south_rounded, color: palette.download, text: Fmt.speed(t.dlspeed)),
                          _MiniStat(icon: Icons.north_rounded, color: palette.success, text: Fmt.speed(t.upspeed)),
                          _MiniStat(icon: Icons.people_outline_rounded, color: palette.muted, text: '${t.numSeeds} / ${t.numLeechers}'),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(Fmt.percent(t.progress), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: statusColor)),
                  ],
                ),
              ],
            ),
          ),
          Container(
            height: 36,
            decoration: BoxDecoration(border: Border(top: BorderSide(color: palette.border), bottom: BorderSide(color: palette.border))),
            child: Row(
              children: List.generate(_tabs.length, (i) {
                final active = _tab == i;
                return Expanded(
                  child: AppInkWell(
                    key: ValueKey('details-tab-${_tabs[i].toLowerCase().replaceAll(' ', '-')}'),
                    onTap: () {
                      setState(() => _tab = i);
                      if (i == 3) _loadPeers();
                    },
                    child: Container(
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        border: Border(bottom: BorderSide(color: active ? context.colors.primary : Colors.transparent, width: 2)),
                        color: active ? context.colors.primary.withValues(alpha: 0.06) : Colors.transparent,
                      ),
                      child: Text(
                        _tabs[i],
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: active ? context.colors.primary : palette.muted),
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
          Expanded(
            child: _loading
                ? const LoadingView(label: 'Loading details…')
                : _error != null
                    ? Padding(padding: const EdgeInsets.all(14), child: InlineError(message: _error!, onRetry: _loadAll))
                    : _buildTab(context, t),
          ),
        ],
      ),
    );
  }

  Widget _buildTab(BuildContext context, Torrent t) {
    switch (_tab) {
      case 0:
        return _generalTab(context, t);
      case 1:
        return _filesTab(context, t);
      case 2:
        return _trackersTab(context, t);
      case 3:
        return _peersTab(context, t);
      case 4:
        return _webSeedsTab(context, t);
      default:
        return const SizedBox.shrink();
    }
  }

  int _piecesHave(Map<String, dynamic> props) {
    final value = props['pieces_have'];
    if (value is num) return value.toInt();
    return _pieceStates.where((state) => state == 2).length;
  }

  Widget _generalTab(BuildContext context, Torrent t) {
    final palette = context.palette;
    final props = _props ?? const {};
    int propInt(String key, int fallback) {
      final v = props[key];
      return v is num ? v.toInt() : fallback;
    }

    final downloaded = t.downloaded > 0 ? t.downloaded : propInt('total_downloaded', 0);
    final uploaded = t.uploaded > 0 ? t.uploaded : propInt('total_uploaded', 0);
    final rows = <(String, String, String?)>[
      ('Status', t.stateLabel, t.errorDetail.isNotEmpty ? t.errorDetail : null),
      ('Progress', '${Fmt.percent(t.progress, decimals: 2)} · ${Fmt.bytes(t.amountLeft)} left', null),
      ('Size', Fmt.bytes(t.totalSize), null),
      ('Downloaded', Fmt.bytes(downloaded), 'Average ↓ ${Fmt.speed(propInt('dl_speed_avg', 0))}'),
      ('Uploaded', Fmt.bytes(uploaded), 'Average ↑ ${Fmt.speed(propInt('up_speed_avg', 0))}'),
      ('Ratio', Fmt.ratio(t.ratio), null),
      ('Seeds', '${t.numSeeds} connected · ${t.numComplete} in swarm', null),
      ('Peers', '${t.numLeechers} connected · ${t.numIncomplete} in swarm', null),
      ('Download speed', Fmt.speed(t.dlspeed), null),
      ('Upload speed', Fmt.speed(t.upspeed), null),
      ('ETA', t.isCompleted ? '—' : Fmt.eta(t.eta), null),
      ('Availability', Fmt.ratio(propInt('availability', 0) == 0 ? t.availability : _doubleProp(props, 'availability')), null),
      ('Added on', Fmt.dateTime(t.addedOn), null),
      ('Completed on', t.completionOn > 0 ? Fmt.dateTime(t.completionOn) : '—', null),
      ('Time active', Fmt.duration(t.timeActive), null),
      ('Seeding time', Fmt.duration(t.seedingTime), null),
      ('Save path', t.savePath, null),
      ('Category', t.category.isEmpty ? '—' : t.category, null),
      ('Tags', t.tags.isEmpty ? '—' : t.tags.join(', '), null),
      ('Info hash v1', t.infohashV1.isEmpty ? '—' : t.infohashV1, null),
      ('Info hash v2', t.infohashV2.isEmpty ? '—' : t.infohashV2, null),
      (
        'Pieces',
        propInt('pieces_num', 0) > 0
            ? '${propInt('pieces_num', 0)} × ${Fmt.bytes(propInt('pieces_size', 0))} (have ${_piecesHave(props)})'
            : '—',
        null
      ),
      ('Private', propInt('is_private', 0) == 1 ? 'Yes' : 'No', null),
      ('Created by', (props['created_by'] ?? '').toString().isEmpty ? '—' : props['created_by'].toString(), null),
      ('Comment', t.comment.isEmpty ? '—' : t.comment, null),
      ('Tracker', t.tracker.isEmpty ? '—' : t.tracker, null),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final twoColumn = constraints.maxWidth >= 600;
        final rowWidgets = [
          for (final row in rows)
            () {
              final isInfoHash = row.$1 == 'Info hash v1' || row.$1 == 'Info hash v2';
              final hasHash = isInfoHash && row.$2 != '—';
              return _DetailRow(
                label: row.$1,
                value: row.$2,
                helper: row.$3,
                labelWidth: twoColumn ? 112 : 104,
                selectable: row.$1 == 'Save path' || row.$1 == 'Comment',
                onTap: hasHash ? () => copyToClipboard(context, row.$2, message: 'Info hash copied') : null,
                tooltip: hasHash ? 'Click to copy info hash' : null,
                valueKey: row.$1 == 'Info hash v1'
                    ? const ValueKey('infohash-v1')
                    : (row.$1 == 'Info hash v2' ? const ValueKey('infohash-v2') : null),
              );
            }(),
        ];
        final split = (rowWidgets.length + 1) ~/ 2;
        return ListView(
          padding: EdgeInsets.fromLTRB(twoColumn ? 20 : 16, 12, twoColumn ? 20 : 16, 20),
          children: [
            if (_pieceStates.isNotEmpty) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text('Piece map', style: context.texts.titleSmall?.copyWith(fontSize: 12.5)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 2,
                      children: [
                        _LegendDot(color: palette.success, label: 'Done'),
                        _LegendDot(color: palette.download, label: 'Downloading'),
                        _LegendDot(color: context.colors.onSurface.withValues(alpha: 0.14), label: 'Missing'),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: SizedBox(height: 16, width: double.infinity, child: CustomPaint(painter: _PieceMapPainter(_pieceStates, palette.success, palette.download, context.colors.onSurface.withValues(alpha: 0.14)))),
              ),
              const SizedBox(height: 14),
            ],
            if (twoColumn)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rowWidgets.sublist(0, split))),
                  const SizedBox(width: 28),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rowWidgets.sublist(split))),
                ],
              )
            else
              ...rowWidgets,
          ],
        );
      },
    );
  }

  double _doubleProp(Map<String, dynamic> props, String key) {
    final v = props[key];
    return v is num ? v.toDouble() : 0;
  }

  Widget _filesTab(BuildContext context, Torrent t) {
    final palette = context.palette;
    final canDownloadFiles = ref.watch(sessionProvider.select((s) => s.capabilities?.supportsDownloadFile ?? false));
    if (_files.isEmpty) {
      return EmptyState(icon: Icons.description_outlined, title: 'No file metadata yet', message: 'File contents appear once qBittorrent has downloaded the torrent metadata.');
    }
    final totalSize = _files.fold<int>(0, (sum, f) => sum + ((f['size'] as num?)?.toInt() ?? 0));
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 9, 8, 6),
          child: Row(
            children: [
              Expanded(child: Text('${_files.length} file${_files.length == 1 ? '' : 's'} · ${Fmt.bytes(totalSize)}', style: TextStyle(fontSize: 11.5, color: palette.muted))),
              AppIconButton(compact: true, icon: Icons.refresh_rounded, tooltip: 'Reload files', onPressed: _reloadFiles),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.only(bottom: 12),
            itemCount: _files.length,
            separatorBuilder: (_, _) => Divider(height: 1, color: palette.border.withValues(alpha: 0.5)),
            itemBuilder: (context, i) {
              final f = _files[i];
              final index = (f['index'] as num?)?.toInt() ?? i;
              final name = (f['name'] ?? '').toString();
              final size = (f['size'] as num?)?.toInt() ?? 0;
              final progress = ((f['progress'] as num?) ?? 0).toDouble().clamp(0.0, 1.0);
              final priority = (f['priority'] as num?)?.toInt() ?? 1;
              final isDone = progress >= 1.0;
              return Padding(
                padding: const EdgeInsets.fromLTRB(12, 7, 6, 7),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        SizedBox(
                          width: 108,
                          child: AppSelect<int>(
                            value: priority,
                            items: const [
                              (value: 0, label: 'Skip'),
                              (value: 1, label: 'Normal'),
                              (value: 6, label: 'High'),
                              (value: 7, label: 'Maximum'),
                            ],
                            onChanged: _busy
                                ? null
                                : (v) async {
                                    if (v == null || v == priority) return;
                                    await _run(() async {
                                      await _client!.setFilePriority(t.hash, [index], v);
                                      await _reloadFiles();
                                    });
                                  },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Tooltip(
                            message: name,
                            child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, height: 1.25, fontWeight: priority == 0 ? FontWeight.w400 : FontWeight.w500, color: priority == 0 ? palette.muted : context.colors.onSurface)),
                          ),
                        ),
                        if (isDone && canDownloadFiles)
                          AppIconButton(compact: true, icon: Icons.download_rounded, tooltip: 'Download completed file to this Mac', onPressed: () => _downloadCompletedFile(name)),
                        AppIconButton(compact: true, icon: Icons.drive_file_rename_outline_rounded, tooltip: 'Rename file', onPressed: () => _renameFile(name)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: LinearProgressIndicator(value: progress, minHeight: 3, color: priority == 0 ? palette.muted : palette.success, backgroundColor: context.colors.onSurface.withValues(alpha: 0.07)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text('${Fmt.percent(progress, decimals: 0)} · ${Fmt.bytes(size)}', style: TextStyle(fontSize: 10.5, color: palette.muted)),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _renameFile(String oldPath) async {
    final base = p.posix.basename(oldPath.replaceAll('\\', '/'));
    final newName = await showTextPrompt(
      context,
      title: 'Rename file',
      label: 'New file name',
      initial: base,
      helper: 'The file is renamed on the qBittorrent server. Keep the extension intact.',
      validator: (value) {
        if (value.isEmpty) return 'Enter a file name.';
        if (value.contains('/') || value.contains('\\')) return 'Enter only the file name, not a path.';
        return null;
      },
    );
    if (newName == null || newName == base) return;
    final normalized = oldPath.replaceAll('\\', '/');
    final dir = normalized.contains('/') ? normalized.substring(0, normalized.lastIndexOf('/')) : '';
    final newPath = dir.isEmpty ? newName : '$dir/$newName';
    await _run(() async {
      await _client!.renameFile(_hash, oldPath, newPath);
      await _reloadFiles();
    }, success: 'File renamed');
  }

  Future<void> _downloadCompletedFile(String remoteName) async {
    final normalized = remoteName.replaceAll('\\', '/');
    final base = p.posix.basename(normalized);
    final location = await getSaveLocation(suggestedName: base);
    if (location == null) return;
    await _run(() async {
      final bytes = await _client!.downloadTorrentFile(_hash, remoteName);
      await File(location.path).writeAsBytes(bytes, flush: true);
    }, success: 'Saved $base');
  }

  Future<void> _addTrackers() async {
    final urls = _trackersInput.text.split(RegExp(r'[\r\n]+')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (urls.isEmpty) return;
    await _run(() async {
      await _client!.addTrackers(_hash, urls);
      _trackersInput.clear();
      await _reloadTrackers();
    }, success: 'Tracker${urls.length == 1 ? '' : 's'} added');
  }

  void _onTrackerSort(String id) {
    setState(() {
      if (_trackerSort == id) {
        _trackerSortAscending = !_trackerSortAscending;
      } else {
        _trackerSort = id;
        _trackerSortAscending = true;
      }
    });
  }

  void _onPeerSort(String id) {
    setState(() {
      if (_peerSort == id) {
        _peerSortAscending = !_peerSortAscending;
      } else {
        _peerSort = id;
        _peerSortAscending = true;
      }
    });
  }

  List<AppContextMenuEntry> _trackerContextMenu(String key) {
    final tracker = _trackers.where((tr) => _trackerKey(tr) == key).firstOrNull;
    if (tracker == null || !_trackerDownloadable(tracker)) return const [];
    var selection = _trackerSelection;
    if (!selection.selected.contains(key)) selection = selection.selectOnly(key);
    final selected = _trackers.where((tr) => selection.selected.contains(_trackerKey(tr))).toList();
    final removable = selected.where(_trackerDownloadable).toList();
    final url = _trackerKey(tracker);
    final tier = _trackerTier(tracker);
    setState(() => _trackerSelection = selection);
    return [
      AppContextMenuItem(
        label: 'Edit tracker…',
        icon: Icons.edit_outlined,
        enabled: removable.length == 1,
        onSelected: removable.length == 1 ? () => _editTracker(url, tier) : null,
      ),
      AppContextMenuItem(
        label: 'Copy tracker URL',
        icon: Icons.copy_rounded,
        onSelected: () => copyToClipboard(context, url, message: 'Tracker URL copied'),
      ),
      const AppContextMenuDivider(),
      AppContextMenuItem(
        label: removable.length > 1 ? 'Remove ${removable.length} trackers…' : 'Remove tracker…',
        icon: Icons.delete_outline_rounded,
        danger: true,
        enabled: removable.isNotEmpty,
        onSelected: removable.isNotEmpty ? () => _removeTrackers(removable.map(_trackerKey).toList()) : null,
      ),
    ];
  }

  List<AppContextMenuEntry> _peerContextMenu(String key) {
    final peer = _peers.where((item) => _peerKey(item) == key).firstOrNull;
    if (peer == null) return const [];
    var selection = _peerSelection;
    if (!selection.selected.contains(key)) selection = selection.selectOnly(key);
    final selectedKeys = _peers.map(_peerKey).where(selection.selected.contains).where((k) => k.isNotEmpty).toList();
    setState(() => _peerSelection = selection);
    final canCopy = key.isNotEmpty && key != '—';
    return [
      AppContextMenuItem(
        label: 'Copy address',
        icon: Icons.copy_rounded,
        enabled: canCopy,
        onSelected: canCopy ? () => copyToClipboard(context, key, message: 'Peer address copied') : null,
      ),
      const AppContextMenuDivider(),
      AppContextMenuItem(
        label: selectedKeys.length > 1 ? 'Ban ${selectedKeys.length} selected peers…' : 'Ban peer…',
        icon: Icons.block_rounded,
        danger: true,
        enabled: selectedKeys.isNotEmpty,
        onSelected: selectedKeys.isNotEmpty ? () => _banPeers(selectedKeys) : null,
      ),
    ];
  }

  List<AppTableColumn<Map<String, dynamic>>> _trackerColumns(
    BuildContext context, {
    required bool showMessage,
    required bool showDownloaded,
  }) {
    final palette = context.palette;
    final colors = context.colors;

    int intOf(Map<String, dynamic> tr, String key) => (tr[key] as num?)?.toInt() ?? 0;

    return [
      AppTableColumn<Map<String, dynamic>>(
        id: 'status',
        label: 'Status',
        width: 118,
        sortValue: (tr) => _trackerStatusLabel(intOf(tr, 'status')),
        cell: (context, tr) {
          final status = intOf(tr, 'status');
          final color = _trackerColor(status, palette);
          final label = _trackerStatusLabel(status);
          final msg = (tr['msg'] ?? '').toString();
          final row = Row(
            children: [
              Icon(_trackerIcon(status), size: 14, color: color),
              const SizedBox(width: 6),
              Flexible(
                child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w400, color: color)),
              ),
            ],
          );
          return msg.isEmpty ? row : Tooltip(message: msg, child: row);
        },
      ),
      AppTableColumn<Map<String, dynamic>>(
        id: 'url',
        label: 'Tracker',
        flex: 1,
        minWidth: 210,
        sortValue: (tr) => _trackerKey(tr).toLowerCase(),
        cell: (context, tr) {
          final url = _trackerKey(tr);
          final canUse = _trackerDownloadable(tr);
          return Tooltip(
            message: url,
            waitDuration: const Duration(milliseconds: 600),
            child: Text(
              url,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: canUse ? 'Menlo' : null,
                fontSize: 11.5,
                fontWeight: FontWeight.w400,
                color: canUse ? colors.onSurface : palette.muted,
              ),
            ),
          );
        },
      ),
      if (showMessage)
        AppTableColumn<Map<String, dynamic>>(
          id: 'message',
          label: 'Message',
          flex: 1,
          minWidth: 170,
          sortValue: (tr) => (tr['msg'] ?? '').toString().toLowerCase(),
          cell: (context, tr) {
            final msg = (tr['msg'] ?? '').toString();
            final status = intOf(tr, 'status');
            return Tooltip(
              message: msg.isEmpty ? 'No tracker message' : msg,
              waitDuration: const Duration(milliseconds: 600),
              child: Text(
                msg.isEmpty ? '—' : msg,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: status == 2 ? palette.muted : palette.warning),
              ),
            );
          },
        ),
      AppTableColumn<Map<String, dynamic>>(
        id: 'tier',
        label: 'Tier',
        width: 50,
        numeric: true,
        sortValue: (tr) => _trackerDownloadable(tr) ? _trackerTier(tr) : 999,
        cell: (context, tr) {
          final tier = _trackerTier(tr);
          return Text(tier >= 0 ? '$tier' : '—', maxLines: 1, style: TextStyle(fontSize: 11.5, color: palette.muted));
        },
      ),
      AppTableColumn<Map<String, dynamic>>(
        id: 'seeds',
        label: 'Seeds',
        width: 58,
        numeric: true,
        sortValue: (tr) => _trackerDownloadable(tr) ? intOf(tr, 'num_seeds') : -1,
        cell: (context, tr) {
          final canUse = _trackerDownloadable(tr);
          final value = intOf(tr, 'num_seeds');
          return Text(canUse ? '$value' : '—', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w400, color: canUse && value > 0 ? colors.onSurface : palette.muted));
        },
      ),
      AppTableColumn<Map<String, dynamic>>(
        id: 'peers',
        label: 'Peers',
        width: 58,
        numeric: true,
        sortValue: (tr) => _trackerDownloadable(tr) ? intOf(tr, 'num_peers') : -1,
        cell: (context, tr) {
          final canUse = _trackerDownloadable(tr);
          final value = intOf(tr, 'num_peers');
          return Text(canUse ? '$value' : '—', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w400, color: canUse && value > 0 ? colors.onSurface : palette.muted));
        },
      ),
      AppTableColumn<Map<String, dynamic>>(
        id: 'leeches',
        label: 'Leeches',
        width: 66,
        numeric: true,
        sortValue: (tr) => _trackerDownloadable(tr) ? intOf(tr, 'num_leeches') : -1,
        cell: (context, tr) {
          final canUse = _trackerDownloadable(tr);
          final value = intOf(tr, 'num_leeches');
          return Text(canUse ? '$value' : '—', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w400, color: canUse && value > 0 ? colors.onSurface : palette.muted));
        },
      ),
      if (showDownloaded)
        AppTableColumn<Map<String, dynamic>>(
          id: 'downloaded',
          label: 'Downloaded',
          width: 84,
          numeric: true,
          sortValue: (tr) => _trackerDownloadable(tr) ? intOf(tr, 'num_downloaded') : -1,
          cell: (context, tr) {
            final canUse = _trackerDownloadable(tr);
            final value = intOf(tr, 'num_downloaded');
            return Text(canUse ? '$value' : '—', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w400, color: canUse && value > 0 ? colors.onSurface : palette.muted));
          },
        ),
    ];
  }

  int _specialTrackerRank(Map<String, dynamic> tr) {
    final url = _trackerKey(tr).toLowerCase();
    if (url.contains('[dht]')) return 0;
    if (url.contains('[pex]')) return 1;
    if (url.contains('[lsd]')) return 2;
    return 3;
  }

  /// DHT, PeX and LSD are pinned above normal trackers in that fixed order.
  /// Only normal trackers participate in the selected sort column/direction.
  List<Map<String, dynamic>> _orderedTrackers(List<AppTableColumn<Map<String, dynamic>>> columns) {
    final specials = _trackers.where((tr) => !_trackerDownloadable(tr)).toList()
      ..sort((a, b) {
        final rank = _specialTrackerRank(a).compareTo(_specialTrackerRank(b));
        if (rank != 0) return rank;
        return _trackerKey(a).toLowerCase().compareTo(_trackerKey(b).toLowerCase());
      });
    final normal = _trackers.where(_trackerDownloadable).toList();
    sortAppTableItems(normal, columns, _trackerSort, _trackerSortAscending);
    return [...specials, ...normal];
  }

  void _onDetailReorder(String tableId, List<String> defaults, String fromId, String targetId, bool insertAfter) {
    final settings = ref.read(settingsProvider);
    final order = resolveColumnOrder(defaults, settings.columnOrder[tableId]);
    final next = [...order]..remove(fromId);
    final targetIndex = next.indexOf(targetId);
    if (targetIndex < 0) return;
    next.insert(insertAfter ? targetIndex + 1 : targetIndex, fromId);
    if (next.join('|') == order.join('|')) return;
    ref.read(settingsProvider.notifier).patch((s) => s.copyWith(columnOrder: {...s.columnOrder, tableId: next}));
  }

  void _onTrackerResize(String id, double width) => setState(() => _trackerWidths[id] = width);
  void _onPeerResize(String id, double width) => setState(() => _peerWidths[id] = width);

  void _persistTrackerWidths() {
    final widths = {..._trackerWidths};
    ref.read(settingsProvider.notifier).patch((s) => s.copyWith(detailColumnWidths: {...s.detailColumnWidths, 'trackers': widths}));
  }

  void _persistPeerWidths() {
    final widths = {..._peerWidths};
    ref.read(settingsProvider.notifier).patch((s) => s.copyWith(detailColumnWidths: {...s.detailColumnWidths, 'peers': widths}));
  }

  Widget _trackersTab(BuildContext context, Torrent t) {
    final settings = ref.watch(settingsProvider);
    final alternateRows = settings.useAltRowColors;
    if (_trackers.isEmpty) {
      return const EmptyState(icon: Icons.cell_tower_rounded, title: 'No trackers reported', message: 'qBittorrent has not reported any trackers for this torrent yet.');
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _trackersInput,
                  minLines: 1,
                  maxLines: 3,
                  style: const TextStyle(fontFamily: 'Menlo', fontSize: 11.5),
                  decoration: const InputDecoration(hintText: 'Add tracker URLs (one per line)', contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9)),
                ),
              ),
              const SizedBox(width: 8),
              AppButton(label: 'Add', onPressed: _busy ? null : _addTrackers),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final visibleColumns = _trackerColumns(context, showMessage: width >= 880, showDownloaded: width >= 1060);
              final byId = {for (final c in visibleColumns) c.id: c};
              final order = resolveColumnOrder(
                _trackerColumnOrder.where(byId.containsKey).toList(),
                settings.columnOrder['trackers']?.where(byId.containsKey).toList(),
              );
              final columns = [for (final id in order) byId[id]!];
              final rows = _orderedTrackers(columns);
              final keys = rows.map(_trackerKey).toList(growable: false);
              return AppDataTable<Map<String, dynamic>>(
                key: const ValueKey('trackers-table'),
                tableId: 'trackers',
                rows: rows,
                columns: columns,
                rowKey: _trackerKey,
                selectedKeys: _trackerSelection.selected,
                focusedKey: _trackerSelection.focusedKey,
                sortId: _trackerSort,
                sortAscending: _trackerSortAscending,
                onSort: _onTrackerSort,
                widths: _trackerWidths,
                alternateRows: alternateRows,
                onRowTap: (key, {required toggle, required range}) {
                  setState(() {
                    _trackerSelection = range
                        ? _trackerSelection.extendTo(key, keys)
                        : (toggle ? _trackerSelection.toggle(key) : _trackerSelection.selectOnly(key));
                  });
                },
                onNavigate: (delta, {required extend}) {
                  setState(() => _trackerSelection = _trackerSelection.navigate(keys, delta, extend: extend));
                },
                onSelectAll: () => setState(() => _trackerSelection = _trackerSelection.selectAll(keys)),
                rowContextMenuBuilder: _trackerContextMenu,
                onColumnResize: _onTrackerResize,
                onColumnResizeEnd: _persistTrackerWidths,
                onReorder: (fromId, targetId, after) => _onDetailReorder('trackers', _trackerColumnOrder, fromId, targetId, after),
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _editTracker(String url, int tier) async {
    final newUrl = await showTextPrompt(
      context,
      title: 'Edit tracker',
      label: 'Tracker URL',
      initial: url,
      validator: (value) => Uri.tryParse(value)?.hasScheme == true ? null : 'Enter a tracker URL including scheme (udp://, http:// or https://).',
    );
    if (newUrl == null || newUrl == url) return;
    final caps = ref.read(sessionProvider).capabilities;
    await _run(() async {
      await _client!.editTracker(_hash, url, newUrl, tier: tier, supportsTier: caps?.supportsTrackerTier ?? false);
      await _reloadTrackers();
    }, success: 'Tracker updated');
  }

  Future<void> _removeTrackers(List<String> urls) async {
    if (urls.isEmpty) return;
    final ok = await showConfirmDialog(
      context,
      title: urls.length == 1 ? 'Remove tracker?' : 'Remove ${urls.length} trackers?',
      message: urls.length == 1
          ? 'New announces for this torrent will no longer use:\n\n${urls.first}'
          : 'New announces for this torrent will no longer use these ${urls.length} trackers.',
      confirmLabel: urls.length == 1 ? 'Remove tracker' : 'Remove trackers',
      destructive: true,
    );
    if (!ok) return;
    await _run(() async {
      await _client!.removeTrackers(_hash, urls);
      await _reloadTrackers();
    }, success: urls.length == 1 ? 'Tracker removed' : '${urls.length} trackers removed');
  }

  String _trackerStatusLabel(int status) => switch (status) {
        0 => 'Disabled',
        1 => 'Not contacted',
        2 => 'Working',
        3 => 'Updating',
        4 => 'Not working',
        5 => 'Tracker error',
        6 => 'Unreachable',
        _ => 'Unknown',
      };

  IconData _trackerIcon(int status) => switch (status) {
        2 => Icons.check_circle_rounded,
        3 => Icons.sync_rounded,
        4 || 5 || 6 => Icons.error_rounded,
        0 => Icons.pause_circle_outline_rounded,
        _ => Icons.schedule_rounded,
      };

  Color _trackerColor(int status, AppPalette palette) => switch (status) {
        2 => palette.success,
        3 => palette.download,
        4 || 5 || 6 => palette.danger,
        _ => palette.muted,
      };

  String _countryFlag(String code) {
    if (code.length != 2) return '';
    final upper = code.toUpperCase();
    final a = upper.codeUnitAt(0);
    final b = upper.codeUnitAt(1);
    if (a < 65 || a > 90 || b < 65 || b > 90) return '';
    return String.fromCharCodes([0x1F1E6 + a - 65, 0x1F1E6 + b - 65]);
  }

  Color _peerFlagColor(String flags, AppPalette palette) {
    final lower = flags.toLowerCase();
    if (lower.contains('u')) return palette.success;
    if (lower.contains('d')) return palette.download;
    if (lower.contains('k')) return palette.warning;
    return palette.muted;
  }

  String _peerConnection(Map<String, dynamic> peer) {
    final connection = (peer['connection'] ?? '').toString();
    return connection.isNotEmpty ? connection : (peer['connection_type'] ?? '').toString();
  }

  List<AppTableColumn<Map<String, dynamic>>> _peerColumns(BuildContext context) {
    final palette = context.palette;
    final colors = context.colors;

    int intOf(Map<String, dynamic> peer, String key) => (peer[key] as num?)?.toInt() ?? 0;
    String strOf(Map<String, dynamic> peer, String key) => (peer[key] ?? '').toString();
    Widget mutedDash() => Text('—', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: palette.muted));

    return [
      AppTableColumn<Map<String, dynamic>>(
        id: 'country',
        label: 'Country',
        width: 92,
        sortValue: (peer) {
          final name = strOf(peer, 'country');
          final code = strOf(peer, 'country_code');
          return (name.isNotEmpty ? name : code).toLowerCase();
        },
        cell: (context, peer) {
          final name = strOf(peer, 'country');
          final code = strOf(peer, 'country_code').toUpperCase();
          if (name.isEmpty && code.isEmpty) return mutedDash();
          final flag = _countryFlag(code);
          final label = code.isNotEmpty ? [if (flag.isNotEmpty) flag, code].join(' ') : name;
          final tooltip = [if (name.isNotEmpty) name, if (code.isNotEmpty) code].join(' · ');
          return Tooltip(
            message: tooltip,
            waitDuration: const Duration(milliseconds: 600),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: colors.onSurface.withValues(alpha: 0.9)),
            ),
          );
        },
      ),
      AppTableColumn<Map<String, dynamic>>(
        id: 'address',
        label: 'Address',
        width: 150,
        sortValue: (peer) => _peerKey(peer).toLowerCase(),
        cell: (context, peer) {
          final address = _peerKey(peer).isEmpty ? '—' : _peerKey(peer);
          final host = strOf(peer, 'host_name');
          final connection = _peerConnection(peer);
          final details = [
            if (host.isNotEmpty) host,
            if (connection.isNotEmpty) connection,
          ].join(' · ');
          final text = Text(address, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'Menlo', fontSize: 11.5, fontWeight: FontWeight.w400));
          return Tooltip(message: details.isEmpty ? address : '$address\n$details', waitDuration: const Duration(milliseconds: 600), child: text);
        },
      ),
      AppTableColumn<Map<String, dynamic>>(
        id: 'port',
        label: 'Port',
        width: 64,
        numeric: true,
        sortValue: (peer) => (peer['port'] as num?)?.toInt() ?? -1,
        cell: (context, peer) {
          final port = (peer['port'] as num?)?.toInt() ?? 0;
          if (port <= 0) return mutedDash();
          return Text('$port', maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: const TextStyle(fontFamily: 'Menlo', fontSize: 11.5, fontWeight: FontWeight.w400));
        },
      ),
      AppTableColumn<Map<String, dynamic>>(
        id: 'connection',
        label: 'Connection',
        width: 82,
        sortValue: (peer) => _peerConnection(peer).toLowerCase(),
        cell: (context, peer) {
          final connection = _peerConnection(peer);
          if (connection.isEmpty) return mutedDash();
          return Text(
            connection,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: colors.onSurface.withValues(alpha: 0.9)),
          );
        },
      ),
      AppTableColumn<Map<String, dynamic>>(
        id: 'flags',
        label: 'Flags',
        width: 84,
        horizontalPadding: 8,
        sortValue: (peer) => strOf(peer, 'flags_desc').isEmpty ? strOf(peer, 'flags').toLowerCase() : strOf(peer, 'flags_desc').toLowerCase(),
        cell: (context, peer) {
          final flags = strOf(peer, 'flags_desc').isEmpty ? strOf(peer, 'flags') : strOf(peer, 'flags_desc');
          if (flags.isEmpty) return mutedDash();
          return Tooltip(
            message: 'Peer flags: $flags',
            child: Pill(flags, dense: true, color: _peerFlagColor(flags, palette), fontWeight: FontWeight.w400),
          );
        },
      ),
      AppTableColumn<Map<String, dynamic>>(
        id: 'client',
        label: 'Client',
        flex: 1,
        minWidth: 140,
        sortValue: (peer) => strOf(peer, 'client').isEmpty ? 'unknown client' : strOf(peer, 'client').toLowerCase(),
        cell: (context, peer) {
          final client = strOf(peer, 'client');
          return Tooltip(
            message: client.isEmpty ? 'Unknown client' : client,
            waitDuration: const Duration(milliseconds: 600),
            child: Text(
              client.isEmpty ? 'Unknown client' : client,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: colors.onSurface.withValues(alpha: 0.9)),
            ),
          );
        },
      ),
      AppTableColumn<Map<String, dynamic>>(
        id: 'progress',
        label: 'Progress',
        width: 66,
        numeric: true,
        sortValue: (peer) => ((peer['progress'] as num?) ?? 0).toDouble(),
        cell: (context, peer) {
          final progress = ((peer['progress'] as num?) ?? 0).toDouble().clamp(0.0, 1.0);
          return Text(
            Fmt.percent(progress, decimals: 0),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: 11.5, color: progress >= 1 ? palette.success : palette.muted, fontWeight: FontWeight.w400),
          );
        },
      ),
      AppTableColumn<Map<String, dynamic>>(
        id: 'dl',
        label: 'Download',
        width: 82,
        numeric: true,
        sortValue: (peer) => intOf(peer, 'dl_speed'),
        cell: (context, peer) {
          final speed = intOf(peer, 'dl_speed');
          return Text(speed > 0 ? Fmt.speed(speed) : '—', maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w400, color: speed > 0 ? palette.download : palette.muted));
        },
      ),
      AppTableColumn<Map<String, dynamic>>(
        id: 'up',
        label: 'Upload',
        width: 82,
        numeric: true,
        sortValue: (peer) => intOf(peer, 'up_speed'),
        cell: (context, peer) {
          final speed = intOf(peer, 'up_speed');
          return Text(speed > 0 ? Fmt.speed(speed) : '—', maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w400, color: speed > 0 ? palette.success : palette.muted));
        },
      ),
      AppTableColumn<Map<String, dynamic>>(
        id: 'downloaded',
        label: 'Downloaded',
        width: 82,
        numeric: true,
        sortValue: (peer) => intOf(peer, 'downloaded'),
        cell: (context, peer) {
          final value = intOf(peer, 'downloaded');
          return Text(
            value > 0 ? Fmt.bytes(value) : '—',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: 11.5, color: value > 0 ? colors.onSurface : palette.muted),
          );
        },
      ),
      AppTableColumn<Map<String, dynamic>>(
        id: 'uploaded',
        label: 'Uploaded',
        width: 82,
        numeric: true,
        sortValue: (peer) => intOf(peer, 'uploaded'),
        cell: (context, peer) {
          final value = intOf(peer, 'uploaded');
          return Text(
            value > 0 ? Fmt.bytes(value) : '—',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: 11.5, color: value > 0 ? colors.onSurface : palette.muted),
          );
        },
      ),
      AppTableColumn<Map<String, dynamic>>(
        id: 'relevance',
        label: 'Relevance',
        width: 72,
        numeric: true,
        sortValue: (peer) => ((peer['relevance'] as num?) ?? -1).toDouble(),
        cell: (context, peer) {
          final relevance = (peer['relevance'] as num?)?.toDouble();
          return Text(
            relevance == null ? '—' : Fmt.percent(relevance.clamp(0.0, 1.0), decimals: 0),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: 11.5, color: palette.muted),
          );
        },
      ),
      AppTableColumn<Map<String, dynamic>>(
        id: 'files',
        label: 'Files',
        width: 56,
        numeric: true,
        sortValue: (peer) => (peer['files'] as num?)?.toInt() ?? -1,
        cell: (context, peer) {
          final files = (peer['files'] as num?)?.toInt();
          if (files == null) return mutedDash();
          return Text(
            '$files',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: 11.5, color: files > 0 ? colors.onSurface : palette.muted),
          );
        },
      ),
    ];
  }

  Widget _peersTab(BuildContext context, Torrent t) {
    final palette = context.palette;
    final settings = ref.watch(settingsProvider);
    final alternateRows = settings.useAltRowColors;
    if (_peers.isEmpty) {
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 8, 6),
            child: Row(
              children: [
                Expanded(child: Text('0 peers connected', style: TextStyle(fontSize: 11.5, color: palette.muted))),
                AppButton(label: 'Add peers…', dense: true, variant: AppButtonVariant.ghost, onPressed: _busy ? null : _addPeers),
                AppIconButton(compact: true, icon: Icons.refresh_rounded, tooltip: 'Refresh peers', onPressed: _loadPeers),
              ],
            ),
          ),
          const Expanded(
            child: EmptyState(icon: Icons.people_outline_rounded, title: 'No connected peers', message: 'Peers appear here while this torrent is exchanging data. The list refreshes every 2 seconds.'),
          ),
        ],
      );
    }
    final baseColumns = _peerColumns(context);
    final byId = {for (final c in baseColumns) c.id: c};
    final order = resolveColumnOrder(_peerColumnOrder, settings.columnOrder['peers']);
    final columns = [for (final id in order) if (byId[id] != null) byId[id]!];
    final rows = List<Map<String, dynamic>>.of(_peers);
    sortAppTableItems(rows, columns, _peerSort, _peerSortAscending);
    final keys = rows.map(_peerKey).toList(growable: false);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 8, 6),
          child: Row(
            children: [
              Expanded(child: Text('${_peers.length} peer${_peers.length == 1 ? '' : 's'} connected', style: TextStyle(fontSize: 11.5, color: palette.muted))),
              AppButton(label: 'Add peers…', dense: true, variant: AppButtonVariant.ghost, onPressed: _busy ? null : _addPeers),
              AppIconButton(compact: true, icon: Icons.refresh_rounded, tooltip: 'Refresh peers', onPressed: _loadPeers),
            ],
          ),
        ),
        Expanded(
          child: AppDataTable<Map<String, dynamic>>(
            key: const ValueKey('peers-table'),
            tableId: 'peers',
            rows: rows,
            columns: columns,
            rowKey: _peerKey,
            selectedKeys: _peerSelection.selected,
            focusedKey: _peerSelection.focusedKey,
            sortId: _peerSort,
            sortAscending: _peerSortAscending,
            onSort: _onPeerSort,
            widths: _peerWidths,
            alternateRows: alternateRows,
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
            onColumnResize: _onPeerResize,
            onColumnResizeEnd: _persistPeerWidths,
            onReorder: (fromId, targetId, after) => _onDetailReorder('peers', _peerColumnOrder, fromId, targetId, after),
          ),
        ),
      ],
    );
  }

  Future<void> _addPeers() async {
    final input = await showTextPrompt(
      context,
      title: 'Add peers',
      label: 'Peer addresses',
      hint: 'host:port, one per line',
      maxLines: 4,
      confirmLabel: 'Add peers',
      helper: 'Peers are added to this torrent for the current session.',
      validator: (value) => value.trim().isEmpty ? 'Enter at least one host:port address.' : null,
    );
    if (input == null) return;
    final peers = input.split(RegExp(r'[\r\n,]+')).map((e) => e.trim()).where((e) => e.contains(':')).toList();
    if (peers.isEmpty) {
      if (mounted) showAppSnack(context, 'No valid host:port entries found.', error: true);
      return;
    }
    await _run(() async {
      await _client!.addPeers([_hash], peers);
      await _loadPeers();
    }, success: 'Added ${peers.length} peer${peers.length == 1 ? '' : 's'}');
  }

  Future<void> _banPeers(List<String> peers) async {
    final targets = peers.where((p) => p.isNotEmpty && p != '—').toList();
    if (targets.isEmpty) return;
    final ok = await showConfirmDialog(
      context,
      title: targets.length == 1 ? 'Ban peer?' : 'Ban ${targets.length} peers?',
      message: targets.length == 1
          ? 'The server will block all connections from ${targets.first} until qBittorrent restarts.'
          : 'The server will block all connections from these ${targets.length} peers until qBittorrent restarts.',
      confirmLabel: targets.length == 1 ? 'Ban peer' : 'Ban peers',
      destructive: true,
    );
    if (!ok) return;
    await _run(() async {
      await _client!.banPeers(targets);
      await _loadPeers();
    }, success: targets.length == 1 ? '${targets.first} banned' : '${targets.length} peers banned');
  }

  Widget _webSeedsTab(BuildContext context, Torrent t) {
    final palette = context.palette;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _webSeedsInput,
                  minLines: 1,
                  maxLines: 3,
                  style: const TextStyle(fontFamily: 'Menlo', fontSize: 11.5),
                  decoration: const InputDecoration(hintText: 'Add web seed URLs (http:// or https://)', contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9)),
                ),
              ),
              const SizedBox(width: 6),
              AppButton(label: 'Add', onPressed: _busy ? null : _addWebSeeds),
            ],
          ),
        ),
        Expanded(
          child: _webSeeds.isEmpty
              ? EmptyState(icon: Icons.cloud_download_outlined, title: 'No web seeds', message: 'HTTP(S) sources that mirror this torrent’s data can be added here.')
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 12),
                  itemCount: _webSeeds.length,
                  separatorBuilder: (_, _) => Divider(height: 1, color: palette.border.withValues(alpha: 0.5)),
                  itemBuilder: (context, i) => Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
                    child: Row(
                      children: [
                        Icon(Icons.cloud_outlined, size: 15, color: palette.muted),
                        const SizedBox(width: 8),
                        Expanded(child: SelectableText(_webSeeds[i], style: const TextStyle(fontFamily: 'Menlo', fontSize: 11.5))),
                        AppIconButton(compact: true, icon: Icons.close_rounded, tooltip: 'Remove web seed', color: palette.danger, onPressed: _busy ? null : () => _removeWebSeed(_webSeeds[i])),
                      ],
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Future<void> _addWebSeeds() async {
    final urls = _webSeedsInput.text.split(RegExp(r'[\r\n]+')).map((e) => e.trim()).where((e) => e.startsWith('http://') || e.startsWith('https://')).toList();
    if (urls.isEmpty) {
      if (mounted) showAppSnack(context, 'Enter at least one http:// or https:// URL.', error: true);
      return;
    }
    await _run(() async {
      await _client!.addWebSeeds(_hash, urls);
      _webSeedsInput.clear();
      await _reloadTrackers();
    }, success: 'Web seed${urls.length == 1 ? '' : 's'} added');
  }

  Future<void> _removeWebSeed(String url) async {
    await _run(() async {
      await _client!.removeWebSeeds(_hash, [url]);
      await _reloadTrackers();
    }, success: 'Web seed removed');
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.icon, required this.color, required this.text});
  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 3),
        Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: context.palette.muted)),
      ],
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.label,
    required this.value,
    this.helper,
    this.selectable = false,
    this.labelWidth = 104,
    this.onTap,
    this.tooltip,
    this.valueKey,
  });
  final String label;
  final String value;
  final String? helper;
  final bool selectable;
  final double labelWidth;
  final VoidCallback? onTap;
  final String? tooltip;
  final Key? valueKey;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final style = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      height: 1.35,
      fontFamily: label == 'Info hash v1' || label == 'Info hash v2' ? 'Menlo' : null,
    );
    Widget valueWidget;
    if (onTap != null) {
      valueWidget = Tooltip(
        message: tooltip ?? 'Click to copy',
        waitDuration: const Duration(milliseconds: 600),
        child: AppInkWell(
          key: valueKey,
          onTap: onTap,
          borderRadius: BorderRadius.circular(4),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: Text(value, style: style)),
                const SizedBox(width: 4),
                Icon(Icons.copy_rounded, size: 12, color: palette.muted),
              ],
            ),
          ),
        ),
      );
    } else if (selectable) {
      valueWidget = SelectableText(value, style: style);
    } else {
      valueWidget = Text(value, style: style);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: labelWidth, child: Text(label, style: TextStyle(fontSize: 11.5, color: palette.muted, height: 1.35))),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                valueWidget,
                if (helper != null) Padding(padding: const EdgeInsets.only(top: 1), child: Text(helper!, style: TextStyle(fontSize: 10.5, color: palette.muted))),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});
  final Color color;
  final String label;
  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 7, height: 7, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
        const SizedBox(width: 3),
        Text(label, style: TextStyle(fontSize: 10, color: context.palette.muted)),
      ],
    );
  }
}

class _PieceMapPainter extends CustomPainter {
  _PieceMapPainter(this.states, this.done, this.downloading, this.missing);
  final List<int> states;
  final Color done;
  final Color downloading;
  final Color missing;

  @override
  void paint(Canvas canvas, Size size) {
    if (states.isEmpty) return;
    final widthPer = size.width / states.length;
    final paint = Paint();
    for (var i = 0; i < states.length; i++) {
      paint.color = switch (states[i]) {
        2 => done,
        1 => downloading,
        _ => missing,
      };
      final left = i * widthPer;
      final right = (i + 1) * widthPer;
      canvas.drawRect(Rect.fromLTRB(left, 0, right + 0.3, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _PieceMapPainter oldDelegate) => oldDelegate.states != states;
}
