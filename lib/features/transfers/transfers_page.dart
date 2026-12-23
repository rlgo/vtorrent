import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/errors.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../data/local_store.dart';
import '../../models/torrent.dart';
import '../../state/app_providers.dart';
import '../../widgets/common.dart';
import '../../widgets/data_table.dart';
import 'add_torrent_dialog.dart';
import 'details_panel.dart';
import 'global_limits_dialog.dart';
import 'remote_directory_dialog.dart';
import 'torrent_action_dialogs.dart';
import 'torrent_table.dart';

typedef _ActionDef = ({String value, IconData icon, String label, bool enabled, bool danger, String? shortcut});

class TransfersPage extends ConsumerStatefulWidget {
  const TransfersPage({super.key});

  @override
  ConsumerState<TransfersPage> createState() => _TransfersPageState();
}

class _TransfersPageState extends ConsumerState<TransfersPage> {
  static const double _minDetailsFraction = 0.30;
  static const double _maxDetailsFraction = 0.80;
  static const double _defaultDetailsFraction = 0.50;
  static const double _minFilterFraction = 0.12;
  static const double _maxFilterFraction = 0.32;
  static const double _defaultFilterFraction = 0.14;
  static const double _collapsedFilterWidth = 36;

  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();

  String _status = 'all';
  String? _category;
  String? _tag;
  String? _tracker;
  bool _detailsOpen = false;
  bool _detailsCloseScheduled = false;
  bool _dragging = false;
  double? _dragDetailsFraction;
  double? _dragFilterFraction;
  final Set<String> _expandedFilterSections = {'status'};
  late String _sortField;
  late bool _sortAscending;
  late Map<String, double> _widths;
  String? _lastTapHash;
  DateTime? _lastTapTime;
  bool _lastTapHadDetailsForHash = false;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(settingsProvider);
    _sortField = settings.sortField;
    _sortAscending = settings.sortAscending;
    _widths = {...settings.columnWidths};
    HardwareKeyboard.instance.addHandler(_handleGlobalKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleGlobalKey);
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  /// Esc closes the details overlay, but never steals Esc from an open dialog
  /// or from another page that is currently visible.
  bool _handleGlobalKey(KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) return false;
    if (AppContextMenuRegistry.isOpen) {
      AppContextMenuRegistry.dismiss();
      return true;
    }
    if (!mounted || !_detailsOpen) return false;
    if (ModalRoute.of(context)?.isCurrent != true) return false;
    if (!(TickerMode.valuesOf(context).enabled)) return false;
    setState(() => _detailsOpen = false);
    return true;
  }

  double _effectiveDetailsFraction(AppSettings settings) {
    return (_dragDetailsFraction ?? settings.detailsWidthFraction).clamp(_minDetailsFraction, _maxDetailsFraction).toDouble();
  }

  void _onDetailsDragUpdate(double deltaPx, double pageWidth) {
    if (pageWidth <= 0) return;
    final current = (_dragDetailsFraction ?? ref.read(settingsProvider).detailsWidthFraction).clamp(_minDetailsFraction, _maxDetailsFraction).toDouble();
    // Dragging the handle left (negative delta) makes the drawer wider.
    final next = (current - deltaPx / pageWidth).clamp(_minDetailsFraction, _maxDetailsFraction).toDouble();
    setState(() => _dragDetailsFraction = next);
  }

  void _onDetailsDragEnd() {
    final value = _dragDetailsFraction;
    if (value == null) return;
    ref.read(settingsProvider.notifier).patch((s) => s.copyWith(detailsWidthFraction: value));
    setState(() => _dragDetailsFraction = null);
  }

  void _resetDetailsFraction() {
    ref.read(settingsProvider.notifier).patch((s) => s.copyWith(detailsWidthFraction: _defaultDetailsFraction));
    setState(() => _dragDetailsFraction = null);
  }

  // ---------------------------------------------------------------------------
  // Filter sidebar: collapse, sections and percentage-based resizing
  // ---------------------------------------------------------------------------

  double _effectiveFilterFraction(AppSettings settings) {
    return (_dragFilterFraction ?? settings.filterSidebarFraction).clamp(_minFilterFraction, _maxFilterFraction).toDouble();
  }

  void _onFilterDragUpdate(double deltaPx, double pageWidth) {
    if (pageWidth <= 0) return;
    final current = (_dragFilterFraction ?? ref.read(settingsProvider).filterSidebarFraction).clamp(_minFilterFraction, _maxFilterFraction).toDouble();
    final next = (current + deltaPx / pageWidth).clamp(_minFilterFraction, _maxFilterFraction).toDouble();
    setState(() => _dragFilterFraction = next);
  }

  void _onFilterDragEnd() {
    final value = _dragFilterFraction;
    if (value == null) return;
    ref.read(settingsProvider.notifier).patch((s) => s.copyWith(filterSidebarFraction: value));
    setState(() => _dragFilterFraction = null);
  }

  void _resetFilterFraction() {
    ref.read(settingsProvider.notifier).patch((s) => s.copyWith(filterSidebarFraction: _defaultFilterFraction));
    setState(() => _dragFilterFraction = null);
  }

  void _toggleFilterSidebar() {
    final collapsed = ref.read(settingsProvider).filterSidebarCollapsed;
    ref.read(settingsProvider.notifier).patch((s) => s.copyWith(filterSidebarCollapsed: !collapsed));
  }

  void _toggleFilterSection(String id) {
    setState(() {
      if (!_expandedFilterSections.remove(id)) _expandedFilterSections.add(id);
    });
  }

  int get _activeFilterCount =>
      (_status != 'all' ? 1 : 0) +
      (_category != null ? 1 : 0) +
      (_tag != null ? 1 : 0) +
      (_tracker != null ? 1 : 0) +
      (_searchController.text.trim().isNotEmpty ? 1 : 0);

  bool get _hasActiveFilter => _status != 'all' || _category != null || _tag != null || _tracker != null || _searchController.text.trim().isNotEmpty;

  void _clearFilters() {
    setState(() {
      _status = 'all';
      _category = null;
      _tag = null;
      _tracker = null;
      _searchController.clear();
    });
  }

  // ---------------------------------------------------------------------------
  // Filtering, sorting and counts
  // ---------------------------------------------------------------------------

  bool _matchesSearch(Torrent t, String query) {
    if (query.isEmpty) return true;
    final haystack = '${t.name}\n${t.category}\n${t.tags.join(' ')}\n${t.tracker}\n${t.savePath}'.toLowerCase();
    return haystack.contains(query);
  }

  bool _matchesCategory(Torrent t) {
    final selected = _category;
    if (selected == null) return true;
    return t.category == selected || t.category.startsWith('$selected/');
  }

  bool _matchesTag(Torrent t) {
    if (_tag == null) return true;
    return t.tags.contains(_tag);
  }

  bool _matchesTracker(Torrent t) {
    if (_tracker == null) return true;
    return Fmt.hostFromUrl(t.tracker) == _tracker;
  }

  int _compare(Torrent a, Torrent b) {
    final c = switch (_sortField) {
      'name' => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      'size' => a.totalSize.compareTo(b.totalSize),
      'progress' => a.progress.compareTo(b.progress),
      'state' => a.stateLabel.toLowerCase().compareTo(b.stateLabel.toLowerCase()),
      'num_seeds' => a.numSeeds.compareTo(b.numSeeds),
      'num_leechers' => a.numLeechers.compareTo(b.numLeechers),
      'dlspeed' => a.dlspeed.compareTo(b.dlspeed),
      'upspeed' => a.upspeed.compareTo(b.upspeed),
      'eta' => (a.isCompleted ? 0 : a.eta).compareTo(b.isCompleted ? 0 : b.eta),
      'ratio' => a.ratio.compareTo(b.ratio),
      'category' => a.category.toLowerCase().compareTo(b.category.toLowerCase()),
      'tags' => a.tags.join(',').toLowerCase().compareTo(b.tags.join(',').toLowerCase()),
      'added_on' => a.addedOn.compareTo(b.addedOn),
      'completed_on' => a.completionOn.compareTo(b.completionOn),
      'tracker' => Fmt.hostFromUrl(a.tracker).toLowerCase().compareTo(Fmt.hostFromUrl(b.tracker).toLowerCase()),
      'save_path' => a.savePath.toLowerCase().compareTo(b.savePath.toLowerCase()),
      _ => a.addedOn.compareTo(b.addedOn),
    };
    return _sortAscending ? c : -c;
  }

  void _onSort(String field) {
    setState(() {
      if (_sortField == field) {
        _sortAscending = !_sortAscending;
      } else {
        _sortField = field;
        _sortAscending = true;
      }
    });
    ref.read(settingsProvider.notifier).patch((s) => s.copyWith(sortField: _sortField, sortAscending: _sortAscending));
  }

  List<TorrentColumnSpec> _orderedSpecs(AppSettings settings) {
    final order = resolveColumnOrder(kTorrentColumns.map((c) => c.id).toList(), settings.columnOrder['transfers']);
    final byId = {for (final spec in kTorrentColumns) spec.id: spec};
    return [for (final id in order) if (byId[id] != null) byId[id]!];
  }

  void _onColumnResize(String id, double newWidth) {
    setState(() => _widths[id] = newWidth);
  }

  void _persistWidths() {
    ref.read(settingsProvider.notifier).patch((s) => s.copyWith(columnWidths: {..._widths}));
  }

  void _onReorder(String fromId, String targetId, bool insertAfter) {
    final settings = ref.read(settingsProvider);
    final order = resolveColumnOrder(kTorrentColumns.map((c) => c.id).toList(), settings.columnOrder['transfers']);
    final next = [...order]..remove(fromId);
    final targetIndex = next.indexOf(targetId);
    if (targetIndex < 0) return;
    next.insert(insertAfter ? targetIndex + 1 : targetIndex, fromId);
    if (next.join('|') == order.join('|')) return;
    ref.read(settingsProvider.notifier).patch((s) => s.copyWith(columnOrder: {...s.columnOrder, 'transfers': next}));
  }

  // ---------------------------------------------------------------------------
  // Selection
  // ---------------------------------------------------------------------------

  void _onRowTap(String hash, {required bool toggle, required bool range, required List<Torrent> visible}) {
    final notifier = ref.read(sessionProvider.notifier);
    if (!toggle && !range) {
      // Single click selects immediately; a second plain click on the same row
      // within 350 ms counts as a double click. Using a built-in double-tap
      // recognizer would delay every selection by the double-tap timeout.
      final now = DateTime.now();
      if (_lastTapHash == hash && _lastTapTime != null && now.difference(_lastTapTime!) < const Duration(milliseconds: 350)) {
        final hadDetailsForHash = _lastTapHadDetailsForHash;
        _lastTapHash = null;
        _lastTapTime = null;
        _lastTapHadDetailsForHash = false;
        _onRowDoubleTap(hash, closeDetails: hadDetailsForHash);
        return;
      }
      // Capture whether the drawer was already showing this torrent *before*
      // the first click changes the focused torrent, so double-clicking a
      // different row switches to it instead of closing the drawer.
      final session = ref.read(sessionProvider);
      _lastTapHash = hash;
      _lastTapTime = now;
      _lastTapHadDetailsForHash = _detailsOpen && session.focusedHash == hash;
    } else {
      _lastTapHash = null;
      _lastTapTime = null;
      _lastTapHadDetailsForHash = false;
    }
    final ordered = visible.map((t) => t.hash).toList(growable: false);
    if (range) {
      notifier.extendSelectionTo(hash, ordered);
    } else if (toggle) {
      notifier.toggleSelected(hash);
    } else {
      notifier.selectOnly(hash);
    }
  }

  void _onNavigate(int delta, {required bool extend, required List<Torrent> visible}) {
    _lastTapHash = null;
    _lastTapTime = null;
    _lastTapHadDetailsForHash = false;
    ref.read(sessionProvider.notifier).navigateSelection(delta, visible.map((t) => t.hash).toList(growable: false), extend: extend);
  }

  void _onSelectAllVisible(List<Torrent> visible) {
    _lastTapHash = null;
    _lastTapTime = null;
    _lastTapHadDetailsForHash = false;
    ref.read(sessionProvider.notifier).selectAll(visible.map((t) => t.hash).toList(growable: false));
  }

  void _onRowDoubleTap(String hash, {bool closeDetails = false}) {
    final session = ref.read(sessionProvider);
    final torrent = session.sync.torrents[hash];
    if (torrent == null) return;
    final action = ref.read(settingsProvider).doubleClickAction;
    if (action == 'details') {
      if (closeDetails) {
        setState(() => _detailsOpen = false);
        return;
      }
      ref.read(sessionProvider.notifier).selectOnly(hash);
      setState(() => _detailsOpen = true);
    } else if (action == 'toggle') {
      _handleAction(torrent.isStopped ? 'start' : 'stop', [hash]);
    }
  }

  void _toggleDetails(List<Torrent> visible) {
    final session = ref.read(sessionProvider);
    // Only treat the drawer as open when a focused torrent is actually being
    // shown. If the focused torrent disappeared, the first click opens the
    // drawer for an available torrent instead of silently doing nothing.
    final drawerVisible = _detailsOpen && session.focusedTorrent != null;
    if (drawerVisible) {
      setState(() => _detailsOpen = false);
      return;
    }
    final hash = session.focusedHash ?? session.selected.firstOrNull ?? visible.firstOrNull?.hash;
    if (hash == null) return;
    if (session.focusedHash == null || session.focusedTorrent == null) {
      if (session.selected.isEmpty) {
        ref.read(sessionProvider.notifier).selectOnly(hash);
      } else if (session.focusedHash == null) {
        ref.read(sessionProvider.notifier).focus(hash);
      }
    }
    setState(() => _detailsOpen = true);
  }

  // ---------------------------------------------------------------------------
  // Add torrent + drag & drop
  // ---------------------------------------------------------------------------

  Future<void> _openAddDialog({List<PickedTorrentFile> files = const [], String? links}) async {
    final result = await showAddTorrentDialog(context, initialFiles: files, initialLinks: links);
    if (result == null || !mounted) return;
    final parts = <String>[];
    if (result.added > 0) parts.add('added ${result.added}');
    if (result.pending > 0) parts.add('${result.pending} pending metadata');
    if (result.failed > 0) parts.add('${result.failed} failed');
    final message = parts.isEmpty ? 'Torrent submitted' : 'Torrents: ${parts.join(' · ')}';
    showAppSnack(context, message, error: result.added == 0 && result.pending == 0);
  }

  Future<void> _handleDrop(DropDoneDetails details) async {
    setState(() => _dragging = false);
    final files = await readTorrentPaths(details.files.map((f) => f.path));
    if (!mounted) return;
    if (files.isEmpty) {
      showAppSnack(context, 'Drop .torrent files onto the transfer list to add them.', error: true);
      return;
    }
    await _openAddDialog(files: files);
  }

  // ---------------------------------------------------------------------------
  // Actions
  // ---------------------------------------------------------------------------

  Future<void> _execute(Future<void> Function() action, {String? success}) async {
    try {
      await action();
      if (mounted && success != null) showAppSnack(context, success);
    } catch (e) {
      if (mounted) showAppSnack(context, describeError(e), error: true);
    }
  }

  Future<void> _exportTorrent(Torrent torrent) async {
    final safe = torrent.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    final location = await getSaveLocation(
      suggestedName: '${safe.isEmpty ? torrent.hash : safe}.torrent',
      acceptedTypeGroups: const [XTypeGroup(label: 'Torrent files', extensions: ['torrent'])],
    );
    if (location == null || !mounted) return;
    await _execute(() async {
      final client = ref.read(sessionProvider).client!;
      final bytes = await client.exportTorrent(torrent.hash);
      await File(location.path).writeAsBytes(bytes, flush: true);
    }, success: 'Saved ${p.basename(location.path)}');
  }

  Future<void> _handleAction(String action, List<String> hashes) async {
    final session = ref.read(sessionProvider);
    final notifier = ref.read(sessionProvider.notifier);
    final settings = ref.read(settingsProvider);
    final client = session.client;
    if (client == null) return;
    final torrents = hashes.map((h) => session.sync.torrents[h]).whereType<Torrent>().toList();
    final first = torrents.firstOrNull;
    final count = torrents.length;
    final noun = count == 1 ? 'torrent' : '$count torrents';

    switch (action) {
      case 'manageCategories':
        await showCategoryManagerDialog(context);
        return;
      case 'manageTags':
        await showTagsManagerDialog(context);
        return;
      case 'details':
        final hash = hashes.firstOrNull;
        if (hash == null) return;
        if (!session.selected.contains(hash)) {
          notifier.selectOnly(hash);
        } else {
          notifier.focus(hash);
        }
        setState(() => _detailsOpen = true);
        return;
    }

    if (first == null) return;

    switch (action) {
      case 'start':
        await _execute(() => notifier.mutate((c) => c.startTorrents(hashes)), success: 'Started $noun');
      case 'stop':
        await _execute(() => notifier.mutate((c) => c.stopTorrents(hashes)), success: 'Stopped $noun');
      case 'force':
        final value = !first.forceStart;
        await _execute(() => notifier.mutate((c) => c.setForceStart(hashes, value)), success: value ? 'Force start enabled for $noun' : 'Force start disabled for $noun');
      case 'delete':
        var deleteFiles = false;
        if (settings.confirmDelete) {
          final choice = await showDeleteTorrentsDialog(context, count: count, totalSize: torrents.fold<int>(0, (sum, t) => sum + t.totalSize));
          if (choice == null || !mounted) return;
          deleteFiles = choice.deleteFiles;
        }
        // Without the confirmation dialog, files are never deleted implicitly.
        await _execute(
          () => notifier.mutate((c) => c.deleteTorrents(hashes, deleteFiles: deleteFiles)),
          success: deleteFiles ? 'Removed $noun and deleted files' : 'Removed $noun',
        );
      case 'recheck':
        if (settings.confirmRecheck) {
          final ok = await showConfirmDialog(
            context,
            title: 'Recheck $noun?',
            message: 'qBittorrent will verify all downloaded data on disk. Large torrents can take a long time and temporarily use more disk I/O.',
            confirmLabel: 'Recheck',
          );
          if (!ok || !mounted) return;
        }
        await _execute(() => notifier.mutate((c) => c.recheckTorrents(hashes)), success: 'Recheck queued for $noun');
      case 'reannounce':
        await _execute(() => notifier.mutate((c) => c.reannounceTorrents(hashes)), success: 'Reannounce requested for $noun');
      case 'prioUp':
        await _execute(() => notifier.mutate((c) => c.increasePriority(hashes)), success: 'Priority increased');
      case 'prioDown':
        await _execute(() => notifier.mutate((c) => c.decreasePriority(hashes)), success: 'Priority decreased');
      case 'prioTop':
        await _execute(() => notifier.mutate((c) => c.topPriority(hashes)), success: 'Moved to top of queue');
      case 'prioBottom':
        await _execute(() => notifier.mutate((c) => c.bottomPriority(hashes)), success: 'Moved to bottom of queue');
      case 'autoTmm':
        final value = !first.autoTmm;
        await _execute(() => notifier.mutate((c) => c.setAutoManagement(hashes, value)), success: value ? 'Automatic management enabled for $noun' : 'Automatic management disabled for $noun');
      case 'seq':
        await _execute(() => notifier.mutate((c) => c.toggleSequentialDownload(hashes)), success: 'Sequential download toggled for $noun');
      case 'flp':
        await _execute(() => notifier.mutate((c) => c.toggleFirstLastPiecePriority(hashes)), success: 'First/last piece priority toggled for $noun');
      case 'super':
        final value = !first.superSeeding;
        await _execute(() => notifier.mutate((c) => c.setSuperSeeding(hashes, value)), success: value ? 'Super seeding enabled for $noun' : 'Super seeding disabled for $noun');
      case 'location':
        final picked = await showSetLocationDialog(context, initialPath: first.savePath, count: count);
        if (picked == null || !mounted) return;
        await _execute(() => notifier.mutate((c) => c.setLocation(hashes, picked)), success: 'Location updated for $noun');
      case 'rename':
        final name = await showTextPrompt(
          context,
          title: 'Rename torrent',
          label: 'Torrent name',
          initial: first.name,
          helper: 'This changes the display name inside qBittorrent. Files on disk are not renamed.',
          validator: (value) => value.isEmpty ? 'Enter a name.' : null,
        );
        if (name == null || name == first.name || !mounted) return;
        await _execute(() => notifier.mutate((c) => c.renameTorrent(first.hash, name)), success: 'Torrent renamed');
      case 'category':
        final same = torrents.every((t) => t.category == first.category);
        final choice = await showSetCategoryDialog(context, initial: same ? first.category : null);
        if (choice == null || !mounted) return;
        await _execute(() => notifier.mutate((c) => c.setCategory(hashes, choice.category)), success: 'Category updated for $noun');
      case 'tags':
        final result = await showSetTagsDialog(context, allTags: session.sync.tags, initialTags: first.tags.toSet());
        if (result == null || !mounted) return;
        final allTags = session.sync.tags;
        await _execute(() async {
          await notifier.mutate((c) async {
            final newTags = result.where((t) => !allTags.contains(t)).toList();
            if (newTags.isNotEmpty) await c.createTags(newTags);
            for (final hash in hashes) {
              final t = session.sync.torrents[hash];
              if (t == null) continue;
              final current = t.tags.toSet();
              final toAdd = result.difference(current).toList();
              final toRemove = current.difference(result).toList();
              if (toAdd.isNotEmpty) await c.addTags([hash], toAdd);
              if (toRemove.isNotEmpty) await c.removeTags([hash], toRemove);
            }
          });
        }, success: 'Tags updated for $noun');
      case 'limits':
        final result = await showTorrentLimitsDialog(context, currentDown: first.dlLimit, currentUp: first.upLimit, count: count);
        if (result == null || !mounted) return;
        await _execute(
          () => notifier.mutate((c) async {
            await c.setTorrentDownloadLimit(hashes, result.downloadBytes);
            await c.setTorrentUploadLimit(hashes, result.uploadBytes);
          }),
          success: 'Speed limits updated for $noun',
        );
      case 'shareLimits':
        final caps = session.capabilities!;
        final result = await showShareLimitsDialog(
          context,
          first: first,
          supportsAction: caps.supportsShareLimitAction,
          supportsMode: caps.supportsShareLimitMode,
          count: count,
        );
        if (result == null || !mounted) return;
        await _execute(
          () => notifier.mutate((c) => c.setShareLimits(
                hashes,
                ratioLimit: result.ratioLimit,
                seedingTimeLimit: result.seedingTimeLimit,
                inactiveSeedingTimeLimit: result.inactiveSeedingTimeLimit,
                shareLimitAction: result.action,
                shareLimitsMode: result.mode,
                supportsAction: caps.supportsShareLimitAction,
                supportsMode: caps.supportsShareLimitMode,
              )),
          success: 'Share limits updated for $noun',
        );
      case 'comment':
        final comment = await showTextPrompt(
          context,
          title: 'Set comment',
          label: 'Comment',
          initial: first.comment,
          maxLines: 4,
          helper: 'An empty comment clears it. Comments are stored in the torrent metadata.',
          validator: (_) => null,
          confirmLabel: 'Save comment',
        );
        if (comment == null || !mounted) return;
        await _execute(() => notifier.mutate((c) => c.setComment(hashes, comment)), success: 'Comment updated');
      case 'copyMagnet':
        final links = torrents.map((t) => t.magnetUri).join('\n');
        copyToClipboard(context, links, message: count == 1 ? 'Magnet link copied' : '${count} magnet links copied');
      case 'export':
        await _exportTorrent(first);
      case 'globalLimits':
        await showGlobalLimitsDialog(context);
      case 'copyName':
        copyToClipboard(context, torrents.map((t) => t.name).join('\n'), message: 'Name copied');
      case 'copyPath':
        copyToClipboard(context, first.savePath, message: 'Save path copied');
      case 'browseLocation':
        await showRemoteDirectoryDialog(context, initialPath: first.savePath, title: 'Torrent folder on server');
    }
  }

  // ---------------------------------------------------------------------------
  // Menus
  // ---------------------------------------------------------------------------

  List<_ActionDef?> _actionDefs(List<String> hashes, {bool showOpen = true}) {
    final session = ref.read(sessionProvider);
    final torrents = hashes.map((h) => session.sync.torrents[h]).whereType<Torrent>().toList();
    final first = torrents.firstOrNull;
    final hasSelection = first != null;
    final single = torrents.length == 1;
    final caps = session.capabilities;
    return [
      if (showOpen) ...[
        (value: 'details', icon: Icons.info_outline_rounded, label: 'Details', enabled: hasSelection, danger: false, shortcut: 'Double-click'),
        null,
      ],
      (value: 'start', icon: Icons.play_arrow_rounded, label: 'Start', enabled: hasSelection, danger: false, shortcut: null),
      (value: 'stop', icon: Icons.stop_rounded, label: 'Stop', enabled: hasSelection, danger: false, shortcut: null),
      (value: 'force', icon: Icons.bolt_rounded, label: hasSelection && first.forceStart ? 'Disable force start' : 'Force start', enabled: hasSelection, danger: false, shortcut: null),
      null,
      (value: 'location', icon: Icons.drive_file_move_outline, label: 'Set location…', enabled: hasSelection, danger: false, shortcut: null),
      (value: 'rename', icon: Icons.drive_file_rename_outline_rounded, label: 'Rename…', enabled: single, danger: false, shortcut: null),
      (value: 'category', icon: Icons.folder_outlined, label: 'Category…', enabled: hasSelection, danger: false, shortcut: null),
      (value: 'tags', icon: Icons.sell_outlined, label: 'Tags…', enabled: hasSelection, danger: false, shortcut: null),
      (value: 'limits', icon: Icons.speed_rounded, label: 'Speed limits…', enabled: hasSelection, danger: false, shortcut: null),
      (value: 'shareLimits', icon: Icons.timelapse_rounded, label: 'Share limits…', enabled: hasSelection, danger: false, shortcut: null),
      if (caps?.supportsComment ?? false) (value: 'comment', icon: Icons.comment_outlined, label: 'Set comment…', enabled: single, danger: false, shortcut: null),
      null,
      (value: 'prioTop', icon: Icons.vertical_align_top_rounded, label: 'Move to top', enabled: hasSelection, danger: false, shortcut: null),
      (value: 'prioUp', icon: Icons.arrow_upward_rounded, label: 'Increase priority', enabled: hasSelection, danger: false, shortcut: null),
      (value: 'prioDown', icon: Icons.arrow_downward_rounded, label: 'Decrease priority', enabled: hasSelection, danger: false, shortcut: null),
      (value: 'prioBottom', icon: Icons.vertical_align_bottom_rounded, label: 'Move to bottom', enabled: hasSelection, danger: false, shortcut: null),
      null,
      (value: 'autoTmm', icon: Icons.auto_awesome_motion_outlined, label: hasSelection && first.autoTmm ? 'Disable automatic management' : 'Enable automatic management', enabled: hasSelection, danger: false, shortcut: null),
      (value: 'seq', icon: Icons.format_list_numbered_rounded, label: hasSelection && first.seqDl ? 'Disable sequential download' : 'Enable sequential download', enabled: hasSelection, danger: false, shortcut: null),
      (value: 'flp', icon: Icons.first_page_rounded, label: hasSelection && first.firstLastPiecePrio ? 'Disable first/last piece priority' : 'Enable first/last piece priority', enabled: hasSelection, danger: false, shortcut: null),
      (value: 'super', icon: Icons.rocket_launch_outlined, label: hasSelection && first.superSeeding ? 'Disable super seeding' : 'Enable super seeding', enabled: hasSelection, danger: false, shortcut: null),
      null,
      (value: 'recheck', icon: Icons.fact_check_outlined, label: 'Force recheck', enabled: hasSelection, danger: false, shortcut: null),
      (value: 'reannounce', icon: Icons.cell_tower_rounded, label: 'Force reannounce', enabled: hasSelection, danger: false, shortcut: null),
      null,
      (value: 'copyMagnet', icon: Icons.link_rounded, label: 'Copy magnet link${torrents.length > 1 ? 's' : ''}', enabled: hasSelection, danger: false, shortcut: null),
      (value: 'copyName', icon: Icons.copy_rounded, label: 'Copy name', enabled: hasSelection, danger: false, shortcut: null),
      (value: 'copyPath', icon: Icons.folder_copy_outlined, label: 'Copy save path', enabled: single, danger: false, shortcut: null),
      (value: 'export', icon: Icons.file_download_outlined, label: 'Export .torrent…', enabled: single, danger: false, shortcut: null),
      null,
      (value: 'manageCategories', icon: Icons.folder_special_outlined, label: 'Manage categories…', enabled: true, danger: false, shortcut: null),
      (value: 'manageTags', icon: Icons.sell_outlined, label: 'Manage tags…', enabled: true, danger: false, shortcut: null),
      null,
      (value: 'delete', icon: Icons.delete_outline_rounded, label: 'Remove…', enabled: hasSelection, danger: true, shortcut: null),
    ];
  }

  List<PopupMenuEntry<String>> _buildActionMenu(List<String> hashes, {bool showOpen = true}) {
    return [
      for (final def in _actionDefs(hashes, showOpen: showOpen))
        if (def == null)
          const PopupMenuDivider(height: 9)
        else
          MenuAction(
            value: def.value,
            icon: def.icon,
            label: def.label,
            enabled: def.enabled,
            danger: def.danger,
            shortcut: def.shortcut,
          ),
    ];
  }

  List<AppContextMenuEntry> _buildRowContextMenu(List<String> hashes) {
    final target = List<String>.unmodifiable(hashes);
    return [
      for (final def in _actionDefs(target))
        if (def == null)
          const AppContextMenuDivider()
        else
          AppContextMenuItem(
            label: def.label,
            icon: def.icon,
            enabled: def.enabled,
            danger: def.danger,
            shortcut: def.shortcut,
            onSelected: def.enabled
                ? () {
                    _handleAction(def.value, target);
                  }
                : null,
          ),
    ];
  }

  List<AppContextMenuEntry> _rowContextMenu(String hash) {
    final session = ref.read(sessionProvider);
    if (session.sync.torrents[hash] == null) return const [];
    final notifier = ref.read(sessionProvider.notifier);
    if (!session.selected.contains(hash)) {
      notifier.selectOnly(hash);
    } else {
      notifier.focus(hash);
    }
    final hashes = ref.read(sessionProvider).selected.toList();
    return _buildRowContextMenu(hashes.isEmpty ? [hash] : hashes);
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final session = ref.watch(sessionProvider);
    final settings = ref.watch(settingsProvider);
    final allTorrents = session.sync.torrents.values.toList(growable: false);
    final query = _searchController.text.trim().toLowerCase();
    final searchBase = query.isEmpty ? allTorrents : allTorrents.where((t) => _matchesSearch(t, query)).toList(growable: false);

    // Counts for the filter sidebar are computed from the search result only,
    // so each dimension stays independently selectable.
    final statusCounts = <String, int>{
      'all': searchBase.length,
      'downloading': 0,
      'seeding': 0,
      'completed': 0,
      'stopped': 0,
      'active': 0,
      'inactive': 0,
      'running': 0,
      'stalled': 0,
      'errored': 0,
    };
    final categoryCounts = <String, int>{};
    final tagCounts = <String, int>{};
    final trackerCounts = <String, int>{};
    for (final t in searchBase) {
      for (final key in statusCounts.keys) {
        if (key != 'all' && t.matchesStatus(key)) statusCounts[key] = statusCounts[key]! + 1;
      }
      if (t.category.isNotEmpty) {
        final parts = t.category.split('/');
        var prefix = '';
        for (final part in parts) {
          prefix = prefix.isEmpty ? part : '$prefix/$part';
          categoryCounts[prefix] = (categoryCounts[prefix] ?? 0) + 1;
        }
      }
      for (final tag in t.tags) {
        tagCounts[tag] = (tagCounts[tag] ?? 0) + 1;
      }
      final host = Fmt.hostFromUrl(t.tracker);
      if (host.isNotEmpty) trackerCounts[host] = (trackerCounts[host] ?? 0) + 1;
    }
    for (final t in allTorrents) {
      if (t.category.isNotEmpty) {
        for (final name in session.sync.categories.keys) {
          if ((t.category == name || t.category.startsWith('$name/')) && !categoryCounts.containsKey(name)) {
            categoryCounts[name] = 0;
          }
        }
      }
    }
    for (final name in session.sync.categories.keys) {
      if (!categoryCounts.containsKey(name)) {
        final count = searchBase.where((t) => t.category == name || t.category.startsWith('$name/')).length;
        if (count > 0 || !settings.hideZeroFilters) categoryCounts[name] = count;
      }
    }

    final filtered = searchBase.where((t) => t.matchesStatus(_status) && _matchesCategory(t) && _matchesTag(t) && _matchesTracker(t)).toList();
    filtered.sort(_compare);
    final visible = filtered;

    final focused = session.focusedTorrent;
    final showDetails = _detailsOpen && focused != null;
    final detailsFraction = _effectiveDetailsFraction(settings);

    // If the focused torrent was removed (or its hash vanished after a sync),
    // the overlay is gone; clear the flag so the toolbar state and toggle logic
    // stay in sync with what is actually visible.
    if (_detailsOpen && focused == null && !_detailsCloseScheduled) {
      _detailsCloseScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _detailsCloseScheduled = false;
        if (mounted && _detailsOpen && ref.read(sessionProvider).focusedTorrent == null) {
          setState(() => _detailsOpen = false);
        }
      });
    }

    final content = Column(
      children: [
        _buildToolbar(context, ref.watch(sessionProvider.select((s) => s.selected)).length, allTorrents, visible, session, settings),
        Divider(height: 1, color: palette.border),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final pageWidth = constraints.maxWidth;
              final drawerWidth = pageWidth * detailsFraction;
              final filterCollapsed = settings.filterSidebarCollapsed;
              final filterWidth = filterCollapsed ? _collapsedFilterWidth : pageWidth * _effectiveFilterFraction(settings);
              return Stack(
                children: [
                  // The transfer table always keeps the full page width. The
                  // details drawer floats above it on the right rather than
                  // compressing columns.
                  Positioned.fill(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          key: const ValueKey('filter-sidebar'),
                          width: filterWidth,
                          child: _buildSidebar(
                            context,
                            searchBase.length,
                            statusCounts,
                            categoryCounts,
                            tagCounts,
                            trackerCounts,
                            settings,
                            collapsed: filterCollapsed,
                            pageWidth: pageWidth,
                          ),
                        ),
                        Expanded(
                          child: Column(
                            children: [
                              Expanded(child: _buildTableArea(context, allTorrents, visible, session, settings)),
                              _buildFooter(context, visible.length, allTorrents.length, session, visible),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (showDetails)
                    Positioned(
                      top: 0,
                      bottom: 0,
                      right: 0,
                      width: drawerWidth,
                      child: SizedBox(
                        key: const ValueKey('details-overlay'),
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: TorrentDetailsPanel(
                                torrent: focused,
                                onClose: () => setState(() => _detailsOpen = false),
                                onExport: _exportTorrent,
                              ),
                            ),
                            Positioned(
                              left: 0,
                              top: 0,
                              bottom: 0,
                              width: 10,
                              child: _DetailsResizeHandle(
                                key: const ValueKey('details-resize-handle'),
                                onDragUpdate: (delta) => _onDetailsDragUpdate(delta, pageWidth),
                                onDragEnd: _onDetailsDragEnd,
                                onReset: _resetDetailsFraction,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );

    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: _handleDrop,
      child: Stack(
        children: [
          Positioned.fill(child: content),
          if (_dragging)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  margin: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: palette.panel.withValues(alpha: 0.94),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: context.colors.primary, width: 2),
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.file_download_outlined, size: 42, color: context.colors.primary),
                        const SizedBox(height: 10),
                        Text('Drop .torrent files to add them', style: context.texts.titleMedium?.copyWith(fontSize: 17)),
                        const SizedBox(height: 4),
                        Text('They will be uploaded to the qBittorrent server.', style: TextStyle(fontSize: 12.5, color: palette.muted)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildToolbar(BuildContext context, int selectedCount, List<Torrent> all, List<Torrent> visible, SessionState session, AppSettings settings) {
    final palette = context.palette;
    final colors = context.colors;
    final hasSelection = selectedCount > 0;
    final detailsVisible = _detailsOpen && session.focusedTorrent != null;
    final selectedVisible = session.selectedTorrents;
    final anyStopped = selectedVisible.any((t) => t.isStopped);
    final anyRunning = selectedVisible.any((t) => !t.isStopped);
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          ToolbarButton(
            key: const ValueKey('toolbar-add'),
            label: 'Add torrent',
            icon: Icons.add_rounded,
            variant: ToolbarButtonVariant.primary,
            onPressed: () => _openAddDialog(),
          ),
          const SizedBox(width: 10),
          ToolbarButton(
            key: const ValueKey('toolbar-start'),
            label: 'Start',
            icon: Icons.play_arrow_rounded,
            onPressed: hasSelection && anyStopped ? () => _handleAction('start', session.selected.toList()) : null,
            tooltip: 'Start selected torrents',
          ),
          const SizedBox(width: 2),
          ToolbarButton(
            key: const ValueKey('toolbar-stop'),
            label: 'Stop',
            icon: Icons.stop_rounded,
            onPressed: hasSelection && anyRunning ? () => _handleAction('stop', session.selected.toList()) : null,
            tooltip: 'Stop selected torrents',
          ),
          const SizedBox(width: 2),
          ToolbarButton(
            key: const ValueKey('toolbar-remove'),
            label: 'Remove',
            icon: Icons.delete_outline_rounded,
            onPressed: hasSelection ? () => _handleAction('delete', session.selected.toList()) : null,
            tooltip: 'Remove selected torrents',
          ),
          const ToolbarSeparator(),
          ToolbarButton(
            key: const ValueKey('toolbar-details'),
            label: 'Details',
            icon: Icons.view_sidebar_outlined,
            variant: detailsVisible ? ToolbarButtonVariant.active : ToolbarButtonVariant.ghost,
            onPressed: visible.isEmpty && session.focusedHash == null ? null : () => _toggleDetails(visible),
            tooltip: 'Show or hide the details panel (double-click a torrent)',
          ),
          const Spacer(),
          Stack(
            clipBehavior: Clip.none,
            children: [
              AppIconButton(
                key: const ValueKey('toolbar-filters-toggle'),
                icon: Icons.filter_alt_outlined,
                tooltip: settings.filterSidebarCollapsed ? 'Show filters' : 'Hide filters',
                onPressed: _toggleFilterSidebar,
              ),
              if (_activeFilterCount > 0)
                Positioned(
                  right: 4,
                  top: 4,
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: colors.primary,
                      shape: BoxShape.circle,
                      border: Border.all(color: palette.panel, width: 1.5),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 228,
            height: 34,
            child: TextField(
              controller: _searchController,
              focusNode: _searchFocus,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(fontSize: 12.5),
              decoration: InputDecoration(
                hintText: 'Search torrents…',
                prefixIcon: const Icon(Icons.search_rounded, size: 17),
                prefixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                suffixIcon: _searchController.text.isEmpty
                    ? null
                    : AppIconButton(compact: true, icon: Icons.close_rounded, tooltip: 'Clear search', onPressed: () => setState(_searchController.clear)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              ),
            ),
          ),
          const SizedBox(width: 6),
          AppMenuButton(
            tooltip: 'Choose columns',
            onSelected: (value) {
              if (!value.startsWith('col:')) return;
              final id = value.substring(4);
              final next = {...ref.read(settingsProvider).hiddenColumns};
              if (!next.remove(id)) next.add(id);
              ref.read(settingsProvider.notifier).patch((s) => s.copyWith(hiddenColumns: next));
            },
            itemBuilder: (_) {
              final currentSettings = ref.read(settingsProvider);
              final hidden = currentSettings.hiddenColumns;
              return [
                for (final col in _orderedSpecs(currentSettings).where((c) => c.optional))
                  CheckedPopupMenuItem<String>(
                    value: 'col:${col.id}',
                    checked: !hidden.contains(col.id),
                    height: 34,
                    child: Text(col.label, style: const TextStyle(fontSize: 13)),
                  ),
              ];
            },
            child: SizedBox(
              key: const ValueKey('toolbar-columns'),
              width: 34,
              height: 34,
              child: Center(child: Icon(Icons.view_column_outlined, size: 18, color: context.isDark ? const Color(0xFFB8C5D8) : const Color(0xFF46556B))),
            ),
          ),
          const SizedBox(width: 2),
          AppMenuButton(
            tooltip: 'More actions',
            onSelected: (value) => _handleAction(value, session.selected.toList()),
            itemBuilder: (_) => _buildActionMenu(session.selected.toList(), showOpen: true),
            child: SizedBox(
              key: const ValueKey('toolbar-more'),
              width: 34,
              height: 34,
              child: Center(child: Icon(Icons.more_horiz_rounded, size: 19, color: context.isDark ? const Color(0xFFB8C5D8) : const Color(0xFF46556B))),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSidebar(
    BuildContext context,
    int baseCount,
    Map<String, int> statusCounts,
    Map<String, int> categoryCounts,
    Map<String, int> tagCounts,
    Map<String, int> trackerCounts,
    AppSettings settings, {
    required bool collapsed,
    required double pageWidth,
  }) {
    if (collapsed) return _buildCollapsedFilterStrip(context);

    final palette = context.palette;
    final statuses = <({String key, String label, IconData icon})>[
      (key: 'all', label: 'All', icon: Icons.layers_outlined),
      (key: 'downloading', label: 'Downloading', icon: Icons.south_rounded),
      (key: 'seeding', label: 'Seeding', icon: Icons.north_rounded),
      (key: 'completed', label: 'Completed', icon: Icons.check_circle_outline_rounded),
      (key: 'stopped', label: 'Stopped', icon: Icons.pause_circle_outline_rounded),
      (key: 'active', label: 'Active', icon: Icons.bolt_rounded),
      (key: 'inactive', label: 'Inactive', icon: Icons.hourglass_empty_rounded),
      (key: 'running', label: 'Running', icon: Icons.play_circle_outline_rounded),
      (key: 'stalled', label: 'Stalled', icon: Icons.hourglass_bottom_rounded),
      (key: 'errored', label: 'Errored', icon: Icons.error_outline_rounded),
    ];
    final categoryNames = categoryCounts.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final visibleCategories = categoryNames.where((c) => !settings.hideZeroFilters || (categoryCounts[c] ?? 0) > 0).toList();
    final tagNames = tagCounts.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final visibleTags = tagNames.where((t) => !settings.hideZeroFilters || (tagCounts[t] ?? 0) > 0).toList();
    final trackerNames = trackerCounts.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final visibleTrackers = trackerNames.where((t) => !settings.hideZeroFilters || (trackerCounts[t] ?? 0) > 0).toList();

    final statusExpanded = _expandedFilterSections.contains('status');
    final categoriesExpanded = _expandedFilterSections.contains('categories');
    final tagsExpanded = _expandedFilterSections.contains('tags');
    final trackersExpanded = _expandedFilterSections.contains('trackers');
    final statusLabel = _status == 'all' ? null : statuses.firstWhere((s) => s.key == _status, orElse: () => statuses.first).label;

    final content = Container(
      decoration: BoxDecoration(
        color: palette.panel.withValues(alpha: context.isDark ? 0.5 : 0.72),
        border: Border(right: BorderSide(color: palette.border)),
      ),
      child: Column(
        children: [
          // Fixed-height header with reserved Clear and collapse slots: showing
          // or hiding Clear never changes the header height, so the filter
          // list below never jumps.
          SizedBox(
            key: const ValueKey('sidebar-filter-header'),
            height: 34,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text('FILTERS', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 0.9, color: palette.muted)),
                  ),
                  SizedBox(
                    width: 82,
                    height: 24,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: _hasActiveFilter
                          ? AppInkWell(
                              key: const ValueKey('sidebar-clear-filters'),
                              onTap: _clearFilters,
                              borderRadius: BorderRadius.circular(6),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.filter_alt_off_outlined, size: 12, color: context.colors.primary),
                                    const SizedBox(width: 3),
                                    Text('Clear', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: context.colors.primary)),
                                  ],
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                  const SizedBox(width: 2),
                  AppIconButton(
                    key: const ValueKey('collapse-filters-button'),
                    icon: Icons.chevron_left_rounded,
                    tooltip: 'Collapse filters',
                    compact: true,
                    onPressed: _toggleFilterSidebar,
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(7, 2, 9, 12),
              children: [
                _FilterSectionHeader(
                  key: const ValueKey('filter-section-status'),
                  label: 'Statuses',
                  expanded: statusExpanded,
                  onToggle: () => _toggleFilterSection('status'),
                  count: statuses.length,
                  active: _status != 'all',
                  activeLabel: statusLabel,
                ),
                if (statusExpanded)
                  for (final s in statuses)
                    _FilterRow(
                      key: ValueKey('filter-status-${s.key}'),
                      icon: s.icon,
                      label: s.label,
                      count: statusCounts[s.key] ?? 0,
                      selected: _status == s.key,
                      onTap: () => setState(() => _status = s.key),
                    ),
                _FilterSectionHeader(
                  key: const ValueKey('filter-section-categories'),
                  label: 'Categories',
                  expanded: categoriesExpanded,
                  onToggle: () => _toggleFilterSection('categories'),
                  count: visibleCategories.length,
                  active: _category != null,
                  activeLabel: _category,
                  onAdd: () => showCategoryManagerDialog(context),
                  addTooltip: 'Manage categories',
                ),
                if (categoriesExpanded) ...[
                  if (visibleCategories.isEmpty)
                    _FilterEmpty(settings.hideZeroFilters && categoryCounts.isNotEmpty ? 'No matching categories' : 'No categories')
                  else
                    for (final name in visibleCategories)
                      _FilterRow(
                        key: ValueKey('filter-category-$name'),
                        icon: name.contains('/') ? Icons.subdirectory_arrow_right_rounded : Icons.folder_outlined,
                        label: name.split('/').last,
                        tooltip: name,
                        count: categoryCounts[name] ?? 0,
                        indent: (name.split('/').length - 1) * 12.0,
                        selected: _category == name,
                        onTap: () => setState(() => _category = _category == name ? null : name),
                      ),
                ],
                _FilterSectionHeader(
                  key: const ValueKey('filter-section-tags'),
                  label: 'Tags',
                  expanded: tagsExpanded,
                  onToggle: () => _toggleFilterSection('tags'),
                  count: visibleTags.length,
                  active: _tag != null,
                  activeLabel: _tag,
                  onAdd: () => showTagsManagerDialog(context),
                  addTooltip: 'Manage tags',
                ),
                if (tagsExpanded) ...[
                  if (visibleTags.isEmpty)
                    _FilterEmpty(settings.hideZeroFilters && tagCounts.isNotEmpty ? 'No matching tags' : 'No tags')
                  else
                    for (final tag in visibleTags)
                      _FilterRow(
                        key: ValueKey('filter-tag-$tag'),
                        icon: Icons.sell_outlined,
                        label: tag,
                        count: tagCounts[tag] ?? 0,
                        selected: _tag == tag,
                        onTap: () => setState(() => _tag = _tag == tag ? null : tag),
                      ),
                ],
                _FilterSectionHeader(
                  key: const ValueKey('filter-section-trackers'),
                  label: 'Trackers',
                  expanded: trackersExpanded,
                  onToggle: () => _toggleFilterSection('trackers'),
                  count: visibleTrackers.length,
                  active: _tracker != null,
                  activeLabel: _tracker,
                ),
                if (trackersExpanded) ...[
                  if (visibleTrackers.isEmpty)
                    _FilterEmpty(settings.hideZeroFilters && trackerCounts.isNotEmpty ? 'No matching trackers' : 'No trackers')
                  else
                    for (final tracker in visibleTrackers)
                      _FilterRow(
                        key: ValueKey('filter-tracker-$tracker'),
                        icon: Icons.public_rounded,
                        label: tracker,
                        tooltip: tracker,
                        count: trackerCounts[tracker] ?? 0,
                        selected: _tracker == tracker,
                        onTap: () => setState(() => _tracker = _tracker == tracker ? null : tracker),
                      ),
                ],
                if (baseCount == 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 12, left: 6),
                    child: Text('Filters update as torrents are added.', style: TextStyle(fontSize: 11, color: palette.muted, height: 1.35)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );

    return Stack(
      children: [
        Positioned.fill(child: content),
        Positioned(
          right: 0,
          top: 0,
          bottom: 0,
          width: 8,
          child: _FilterResizeHandle(
            key: const ValueKey('filter-resize-handle'),
            onDragUpdate: (delta) => _onFilterDragUpdate(delta, pageWidth),
            onDragEnd: _onFilterDragEnd,
            onReset: _resetFilterFraction,
          ),
        ),
      ],
    );
  }

  Widget _buildCollapsedFilterStrip(BuildContext context) {
    final palette = context.palette;
    final colors = context.colors;
    final activeCount = _activeFilterCount;
    return Container(
      key: const ValueKey('filter-sidebar-collapsed'),
      decoration: BoxDecoration(
        color: palette.panel.withValues(alpha: context.isDark ? 0.5 : 0.72),
        border: Border(right: BorderSide(color: palette.border)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 2),
          Tooltip(
            message: 'Show filters',
            child: AppInkWell(
              key: const ValueKey('expand-filters-button'),
              onTap: _toggleFilterSidebar,
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 30,
                height: 30,
                child: Icon(Icons.chevron_right_rounded, size: 20, color: palette.muted),
              ),
            ),
          ),
          const SizedBox(height: 2),
          Tooltip(
            message: activeCount > 0 ? 'Filters active ($activeCount) · click to show' : 'Show filters',
            child: AppInkWell(
              key: const ValueKey('filter-strip-icon'),
              onTap: _toggleFilterSidebar,
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 30,
                height: 30,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    Icon(Icons.filter_alt_outlined, size: 18, color: activeCount > 0 ? colors.primary : palette.muted),
                    if (activeCount > 0)
                      Positioned(
                        top: 0,
                        right: 0,
                        child: Container(
                          constraints: const BoxConstraints(minWidth: 14, minHeight: 14),
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: colors.primary, shape: BoxShape.circle),
                          child: Text('$activeCount', style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w700, height: 1, color: colors.onPrimary)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTableArea(BuildContext context, List<Torrent> all, List<Torrent> visible, SessionState session, AppSettings settings) {
    if (all.isEmpty) {
      return EmptyState(
        icon: Icons.cloud_download_outlined,
        title: 'No torrents yet',
        message: 'Paste a magnet link, add a torrent URL, or drop a .torrent file here. qBittorrent will download it on the server.',
        action: AppButton(label: 'Add your first torrent', icon: Icons.add_rounded, variant: AppButtonVariant.primary, onPressed: () => _openAddDialog()),
      );
    }
    if (visible.isEmpty) {
      return EmptyState(
        icon: Icons.filter_alt_off_outlined,
        title: 'No torrents match these filters',
        message: 'Try clearing the search or choosing a different status, category, tag or tracker.',
        action: AppButton(label: 'Clear filters', icon: Icons.restart_alt_rounded, onPressed: _clearFilters),
      );
    }
    final ordered = _orderedSpecs(settings).where((c) => !settings.hiddenColumns.contains(c.id)).toList();
    final columns = buildTorrentTableColumns(ordered);
    return AppDataTable<Torrent>(
      key: const ValueKey('transfers-table'),
      tableId: 'transfers',
      rows: visible,
      columns: columns,
      rowKey: (t) => t.hash,
      selectedKeys: session.selected,
      focusedKey: session.focusedHash,
      sortId: _sortField,
      sortAscending: _sortAscending,
      onSort: _onSort,
      widths: _widths,
      alternateRows: settings.useAltRowColors,
      rowHeight: settings.compactRows ? 36 : 42,
      onRowTap: (hash, {required toggle, required range}) => _onRowTap(hash, toggle: toggle, range: range, visible: visible),
      onNavigate: (delta, {required extend}) => _onNavigate(delta, extend: extend, visible: visible),
      onSelectAll: () => _onSelectAllVisible(visible),
      rowContextMenuBuilder: _rowContextMenu,
      onColumnResize: _onColumnResize,
      onColumnResizeEnd: _persistWidths,
      onReorder: _onReorder,
    );
  }

  Widget _buildFooter(BuildContext context, int shown, int total, SessionState session, List<Torrent> visible) {
    final palette = context.palette;
    final selected = session.selected.length;
    final caps = session.capabilities;
    final last = session.lastSync;
    return Container(
      key: const ValueKey('transfers-footer'),
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: palette.border)), color: palette.panel.withValues(alpha: context.isDark ? 0.55 : 0.8)),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$shown of $total torrent${total == 1 ? '' : 's'}${selected > 0 ? '  ·  $selected selected' : ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: palette.muted),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              [
                if (caps != null) 'qBittorrent ${caps.appVersion} · Web API ${caps.webApiVersion}',
                if (last != null) 'Synced ${Fmt.time(last.millisecondsSinceEpoch / 1000)}',
              ].join('  ·  '),
              key: const ValueKey('footer-sync-stats'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 11.5, color: palette.muted),
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailsResizeHandle extends StatefulWidget {
  const _DetailsResizeHandle({super.key, required this.onDragUpdate, required this.onDragEnd, required this.onReset});

  final ValueChanged<double> onDragUpdate;
  final VoidCallback onDragEnd;
  final VoidCallback onReset;

  @override
  State<_DetailsResizeHandle> createState() => _DetailsResizeHandleState();
}

class _DetailsResizeHandleState extends State<_DetailsResizeHandle> {
  bool _hover = false;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final active = _hover || _dragging;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => setState(() => _dragging = true),
        onHorizontalDragUpdate: (details) => widget.onDragUpdate(details.delta.dx),
        onHorizontalDragEnd: (_) {
          setState(() => _dragging = false);
          widget.onDragEnd();
        },
        onHorizontalDragCancel: () {
          setState(() => _dragging = false);
          widget.onDragEnd();
        },
        onDoubleTap: widget.onReset,
        child: Tooltip(
          message: 'Drag to resize details (30%–80%). Double-click to reset to 50%.',
          waitDuration: const Duration(milliseconds: 700),
          child: Align(
            alignment: Alignment.centerLeft,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 110),
              width: active ? 3 : 1,
              height: active ? 64 : 40,
              decoration: BoxDecoration(
                color: active ? context.colors.primary : palette.border,
                borderRadius: const BorderRadius.horizontal(right: Radius.circular(3)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FilterRow extends StatefulWidget {
  const _FilterRow({
    super.key,
    required this.icon,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
    this.indent = 0,
    this.tooltip,
  });

  final IconData icon;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;
  final double indent;
  final String? tooltip;

  @override
  State<_FilterRow> createState() => _FilterRowState();
}

class _FilterRowState extends State<_FilterRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colors = context.colors;
    final fg = widget.selected ? colors.primary : (context.isDark ? const Color(0xFFB3C0D3) : const Color(0xFF46556B));
    final row = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: 27,
          margin: const EdgeInsets.symmetric(vertical: 1),
          padding: EdgeInsets.only(left: 7 + widget.indent, right: 6),
          decoration: BoxDecoration(
            color: widget.selected ? colors.primary.withValues(alpha: context.isDark ? 0.16 : 0.11) : (_hover ? palette.hover : Colors.transparent),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: [
              Icon(widget.icon, size: 14, color: fg),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w500, color: widget.selected ? colors.primary : colors.onSurface.withValues(alpha: 0.92)),
                ),
              ),
              const SizedBox(width: 4),
              Text('${widget.count}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: widget.selected ? colors.primary : palette.muted)),
            ],
          ),
        ),
      ),
    );
    return widget.tooltip == null ? row : Tooltip(message: widget.tooltip!, waitDuration: const Duration(milliseconds: 700), child: row);
  }
}

class _FilterSectionHeader extends StatefulWidget {
  const _FilterSectionHeader({
    super.key,
    required this.label,
    required this.expanded,
    required this.onToggle,
    required this.count,
    this.active = false,
    this.activeLabel,
    this.onAdd,
    this.addTooltip,
  });
  final String label;
  final bool expanded;
  final VoidCallback onToggle;
  final int count;
  final bool active;
  final String? activeLabel;
  final VoidCallback? onAdd;
  final String? addTooltip;

  @override
  State<_FilterSectionHeader> createState() => _FilterSectionHeaderState();
}

class _FilterSectionHeaderState extends State<_FilterSectionHeader> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 2),
      child: SizedBox(
        height: 26,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onToggle,
            child: Container(
              decoration: BoxDecoration(
                color: _hover ? palette.hover : Colors.transparent,
                borderRadius: BorderRadius.circular(6),
              ),
              padding: const EdgeInsets.only(left: 4, right: 1),
              child: Row(
                children: [
                  Icon(
                    widget.expanded ? Icons.expand_more_rounded : Icons.chevron_right_rounded,
                    size: 16,
                    color: palette.muted,
                  ),
                  const SizedBox(width: 2),
                  Expanded(
                    child: Text(
                      widget.label.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.85, color: palette.muted),
                    ),
                  ),
                  if (widget.active)
                    Container(
                      width: 6,
                      height: 6,
                      margin: const EdgeInsets.only(left: 2, right: 3),
                      decoration: BoxDecoration(color: colors.primary, shape: BoxShape.circle),
                    ),
                  if (!widget.expanded && widget.active && widget.activeLabel != null)
                    Flexible(
                      child: Text(
                        widget.activeLabel!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: colors.primary),
                      ),
                    )
                  else
                    Text(
                      '${widget.count}',
                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: widget.active ? colors.primary : palette.muted),
                    ),
                  if (widget.onAdd != null) ...[
                    const SizedBox(width: 2),
                    AppIconButton(compact: true, icon: Icons.tune_rounded, tooltip: widget.addTooltip ?? 'Manage', onPressed: widget.onAdd),
                  ] else
                    const SizedBox(width: 4),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FilterResizeHandle extends StatefulWidget {
  const _FilterResizeHandle({super.key, required this.onDragUpdate, required this.onDragEnd, required this.onReset});

  final ValueChanged<double> onDragUpdate;
  final VoidCallback onDragEnd;
  final VoidCallback onReset;

  @override
  State<_FilterResizeHandle> createState() => _FilterResizeHandleState();
}

class _FilterResizeHandleState extends State<_FilterResizeHandle> {
  bool _hover = false;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final active = _hover || _dragging;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => setState(() => _dragging = true),
        onHorizontalDragUpdate: (details) => widget.onDragUpdate(details.delta.dx),
        onHorizontalDragEnd: (_) {
          setState(() => _dragging = false);
          widget.onDragEnd();
        },
        onHorizontalDragCancel: () {
          setState(() => _dragging = false);
          widget.onDragEnd();
        },
        onDoubleTap: widget.onReset,
        child: Tooltip(
          message: 'Drag to resize filters (12%–32%). Double-click to reset to 14%.',
          waitDuration: const Duration(milliseconds: 700),
          child: Align(
            alignment: Alignment.centerRight,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 110),
              width: active ? 3 : 1,
              height: active ? 64 : 40,
              decoration: BoxDecoration(
                color: active ? context.colors.primary : Colors.transparent,
                borderRadius: const BorderRadius.horizontal(left: Radius.circular(3)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FilterEmpty extends StatelessWidget {
  const _FilterEmpty(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(10, 3, 8, 4),
        child: Text(text, style: TextStyle(fontSize: 11.5, color: context.palette.muted.withValues(alpha: 0.8))),
      );
}
