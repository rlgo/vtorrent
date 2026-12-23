import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/errors.dart';
import '../../core/theme.dart';
import '../../state/app_providers.dart';
import '../../widgets/common.dart';
import '../transfers/remote_directory_dialog.dart';

class _RssNode {
  _RssNode({required this.name, required this.path, required this.isFolder, this.url = '', this.uid = '', this.children = const [], this.articles = const [], this.isLoading = false, this.hasError = false});

  final String name;
  final String path;
  final bool isFolder;
  final String url;
  final String uid;
  final List<_RssNode> children;
  final List<Map<String, dynamic>> articles;
  final bool isLoading;
  final bool hasError;

  int get unread => isFolder ? children.fold<int>(0, (s, c) => s + c.unread) : articles.where((a) => a['isRead'] != true).length;

  List<({_RssNode feed, Map<String, dynamic> article})> collectArticles() {
    if (!isFolder) return [for (final a in articles) (feed: this, article: a)];
    return [for (final c in children) ...c.collectArticles()];
  }

  List<_RssNode> collectFeeds() {
    if (!isFolder) return [this];
    return [for (final c in children) ...c.collectFeeds()];
  }
}

class RssPage extends ConsumerStatefulWidget {
  const RssPage({super.key});

  @override
  ConsumerState<RssPage> createState() => _RssPageState();
}

class _RssPageState extends ConsumerState<RssPage> {
  List<_RssNode> _tree = const [];
  Map<String, Map<String, dynamic>> _rules = {};
  final Set<String> _expanded = {};
  String? _selectedPath;
  int _tab = 0;
  bool _loading = true;
  bool _refreshing = false;
  String? _error;
  String? _rulesError;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
    _timer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (mounted && !_refreshing) _reloadItems(silent: true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    await Future.wait([_reloadItems(silent: false), _reloadRules()]);
    if (mounted) setState(() => _loading = false);
  }

  List<_RssNode> _parseTree(Map<String, dynamic> raw, String parentPath) {
    final nodes = <_RssNode>[];
    raw.forEach((name, value) {
      final path = parentPath.isEmpty ? name : '$parentPath\\$name';
      if (value is String) {
        nodes.add(_RssNode(name: name, path: path, isFolder: false, url: value));
      } else if (value is Map) {
        final map = Map<String, dynamic>.from(value);
        final isFeed = map['articles'] is List || (map['url'] is String && map['uid'] != null);
        if (isFeed) {
          nodes.add(_RssNode(
            name: (map['title'] ?? name).toString().isEmpty ? name : (map['title'] ?? name).toString(),
            path: path,
            isFolder: false,
            url: (map['url'] ?? '').toString(),
            uid: (map['uid'] ?? '').toString(),
            articles: (map['articles'] as List?)?.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() ?? const [],
            isLoading: map['isLoading'] == true,
            hasError: map['hasError'] == true,
          ));
        } else {
          final children = _parseTree(map, path);
          nodes.add(_RssNode(name: name, path: path, isFolder: true, children: children));
          _expanded.add(path);
        }
      }
    });
    nodes.sort((a, b) {
      if (a.isFolder != b.isFolder) return a.isFolder ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return nodes;
  }

  List<_RssNode> get _allFeeds => [for (final n in _tree) ...n.collectFeeds()];

  _RssNode? _findNode(List<_RssNode> nodes, String? path) {
    if (path == null) return null;
    for (final n in nodes) {
      if (n.path == path) return n;
      final inner = _findNode(n.children, path);
      if (inner != null) return inner;
    }
    return null;
  }

  Future<void> _reloadItems({bool silent = false}) async {
    final client = ref.read(clientProvider);
    if (client == null) return;
    _refreshing = true;
    if (!silent) {
      setState(() {
        _error = null;
      });
    }
    try {
      final data = await client.rssItems(withData: true);
      if (!mounted) return;
      setState(() {
        _tree = _parseTree(data, '');
        _error = null;
        if (_selectedPath != null && _findNode(_tree, _selectedPath) == null) _selectedPath = null;
      });
    } catch (e) {
      if (!mounted) return;
      if (!silent) setState(() => _error = describeError(e));
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _reloadRules() async {
    final client = ref.read(clientProvider);
    if (client == null) return;
    try {
      final data = await client.rssRules();
      if (!mounted) return;
      setState(() {
        _rules = data.map((k, v) => MapEntry(k, v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{}));
        _rulesError = null;
      });
    } catch (e) {
      if (mounted) setState(() => _rulesError = describeError(e));
    }
  }

  Future<void> _run(Future<void> Function() action, {String? success}) async {
    try {
      await action();
      if (mounted && success != null) showAppSnack(context, success);
    } catch (e) {
      if (mounted) showAppSnack(context, describeError(e), error: true);
    }
  }

  String _joinPath(String parent, String child) => parent.isEmpty ? child : '$parent\\$child';

  Future<void> _addFolder() async {
    final parent = _selectedFolderPath();
    final name = await showTextPrompt(
      context,
      title: 'New folder',
      label: 'Folder name',
      hint: 'Podcasts',
      helper: parent.isEmpty ? 'Created at the top level of the RSS reader.' : 'Created inside “$parent”.',
      validator: (v) => v.contains('\\') || v.contains('/') ? 'Enter a single folder name.' : null,
      confirmLabel: 'Create folder',
    );
    if (name == null || !mounted) return;
    await _run(() async {
      await ref.read(clientProvider)!.rssAddFolder(_joinPath(parent, name));
      _expanded.add(parent.isEmpty ? name : _joinPath(parent, name));
      await _reloadItems();
    }, success: 'Folder created');
  }

  Future<void> _addFeed() async {
    final parent = _selectedFolderPath();
    final feeds = await _allFeeds;
    final result = await showDialog<_FeedInput>(context: context, builder: (_) => _AddFeedDialog(parentPath: parent, existingFeeds: feeds.map((f) => f.url).toSet()));
    if (result == null || !mounted) return;
    var dest = parent;
    if (result.name.isNotEmpty) dest = _joinPath(parent, result.name);
    await _run(() async {
      await ref.read(clientProvider)!.rssAddFeed(result.url, dest);
      await _reloadItems(silent: true);
      if (dest.isNotEmpty) setState(() => _selectedPath = dest);
    }, success: 'Feed added');
  }

  String _selectedFolderPath() {
    final node = _findNode(_tree, _selectedPath);
    if (node == null) return '';
    if (node.isFolder) return node.path;
    final idx = node.path.lastIndexOf('\\');
    return idx < 0 ? '' : node.path.substring(0, idx);
  }

  Future<void> _nodeMenu(_RssNode node, Offset globalPosition) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final local = overlay.globalToLocal(globalPosition);
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(Rect.fromLTWH(local.dx, local.dy, 0, 0), Offset.zero & overlay.size),
      items: [
        MenuAction(value: 'addFolder', icon: Icons.create_new_folder_outlined, label: 'New folder here', enabled: node.isFolder),
        MenuAction(value: 'addFeed', icon: Icons.add_link_rounded, label: 'Add feed here', enabled: node.isFolder),
        const PopupMenuDivider(height: 9),
        MenuAction(value: 'refresh', icon: Icons.refresh_rounded, label: 'Refresh'),
        MenuAction(value: 'read', icon: Icons.mark_email_read_outlined, label: 'Mark all as read'),
        MenuAction(value: 'move', icon: Icons.drive_file_move_outline, label: 'Rename or move…'),
        const PopupMenuDivider(height: 9),
        MenuAction(value: 'remove', icon: Icons.delete_outline_rounded, label: 'Remove…', danger: true),
      ],
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'addFolder':
        setState(() => _selectedPath = node.path);
        await _addFolder();
      case 'addFeed':
        setState(() => _selectedPath = node.path);
        await _addFeed();
      case 'refresh':
        await _run(() => ref.read(clientProvider)!.rssRefreshItem(node.path), success: 'Refresh requested');
        await Future<void>.delayed(const Duration(milliseconds: 700));
        if (mounted) await _reloadItems(silent: true);
      case 'read':
        await _run(() => ref.read(clientProvider)!.rssMarkAsRead(node.path));
        await _reloadItems(silent: true);
      case 'move':
        final newPath = await showTextPrompt(
          context,
          title: 'Rename or move',
          label: 'Full path',
          initial: node.path,
          helper: 'Use a backslash (\\) between folders, for example “News\\Tech”.',
          validator: (v) => v.isEmpty ? 'Enter a path.' : null,
          confirmLabel: 'Move',
        );
        if (newPath == null || newPath == node.path || !mounted) return;
        await _run(() async {
          await ref.read(clientProvider)!.rssMoveItem(node.path, newPath);
          await _reloadItems(silent: true);
        }, success: 'Item moved');
        if (mounted && _selectedPath == node.path) setState(() => _selectedPath = newPath);
      case 'remove':
        final ok = await showConfirmDialog(
          context,
          title: 'Remove ${node.isFolder ? 'folder' : 'feed'}?',
          message: node.isFolder && node.children.isNotEmpty
              ? '“${node.name}” and everything inside it will be removed from the RSS reader. This does not affect downloaded torrents.'
              : '“${node.name}” will be removed from the RSS reader. Downloaded torrents are not affected.',
          confirmLabel: 'Remove',
          destructive: true,
        );
        if (!ok || !mounted) return;
        await _run(() async {
          await ref.read(clientProvider)!.rssRemoveItem(node.path);
          await _reloadItems(silent: true);
          if (mounted && (_selectedPath == node.path || (_selectedPath ?? '').startsWith('${node.path}\\'))) setState(() => _selectedPath = null);
        }, success: 'Removed');
    }
  }

  Future<void> _markArticle(_RssNode feed, Map<String, dynamic> article) async {
    final id = (article['id'] ?? '').toString();
    if (id.isEmpty) return;
    await _run(() async {
      await ref.read(clientProvider)!.rssMarkAsRead(feed.path, articleId: id);
      await _reloadItems(silent: true);
    });
  }

  String? _articleTorrentUrl(Map<String, dynamic> article) {
    final torrent = (article['torrentURL'] ?? '').toString();
    if (torrent.isNotEmpty) return torrent;
    final link = (article['link'] ?? '').toString();
    if (link.toLowerCase().startsWith('magnet:')) return link;
    return null;
  }

  Future<void> _addArticle(_RssNode feed, Map<String, dynamic> article) async {
    final url = _articleTorrentUrl(article);
    if (url == null) {
      showAppSnack(context, 'This article has no torrent or magnet link.', error: true);
      return;
    }
    await _run(() async {
      await ref.read(sessionProvider.notifier).mutate((c) => c.addTorrent(urls: [url]));
      final id = (article['id'] ?? '').toString();
      if (id.isNotEmpty) await ref.read(clientProvider)!.rssMarkAsRead(feed.path, articleId: id);
      await _reloadItems(silent: true);
    }, success: 'Sent to qBittorrent');
  }

  Future<void> _editRule(String? name) async {
    final existing = name == null ? null : _rules[name];
    final feeds = _allFeeds;
    final result = await showDialog<({String name, Map<String, dynamic> def})>(
      context: context,
      builder: (_) => _RuleEditorDialog(existingName: name, existing: existing, feeds: feeds),
    );
    if (result == null || !mounted) return;
    await _run(() async {
      await ref.read(clientProvider)!.rssSetRule(result.name, result.def);
      await _reloadRules();
    }, success: 'Rule saved');
  }

  Future<void> _ruleMenu(String name, Map<String, dynamic> rule, Offset pos) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final local = overlay.globalToLocal(pos);
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(Rect.fromLTWH(local.dx, local.dy, 0, 0), Offset.zero & overlay.size),
      items: [
        MenuAction(value: 'edit', icon: Icons.edit_outlined, label: 'Edit rule…'),
        MenuAction(value: 'matches', icon: Icons.fact_check_outlined, label: 'Preview matching articles'),
        MenuAction(value: 'clone', icon: Icons.copy_all_rounded, label: 'Clone rule…'),
        MenuAction(value: 'rename', icon: Icons.drive_file_rename_outline_rounded, label: 'Rename rule…'),
        const PopupMenuDivider(height: 9),
        MenuAction(value: 'delete', icon: Icons.delete_outline_rounded, label: 'Delete rule…', danger: true),
      ],
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'edit':
        await _editRule(name);
      case 'matches':
        await _showMatches(name);
      case 'clone':
        final cloneName = await showTextPrompt(context, title: 'Clone rule', label: 'New rule name', initial: '$name copy', confirmLabel: 'Clone', validator: (v) => _rules.containsKey(v) ? 'A rule with this name already exists.' : null);
        if (cloneName == null || !mounted) return;
        await _run(() => ref.read(clientProvider)!.rssCloneRule(name, cloneName), success: 'Rule cloned');
        await _reloadRules();
      case 'rename':
        final newName = await showTextPrompt(context, title: 'Rename rule', label: 'Rule name', initial: name, confirmLabel: 'Rename', validator: (v) => _rules.containsKey(v) && v != name ? 'A rule with this name already exists.' : null);
        if (newName == null || newName == name || !mounted) return;
        await _run(() => ref.read(clientProvider)!.rssRenameRule(name, newName), success: 'Rule renamed');
        await _reloadRules();
      case 'delete':
        final ok = await showConfirmDialog(context, title: 'Delete rule?', message: '“$name” will stop downloading matching articles. Existing torrents are not affected.', confirmLabel: 'Delete rule', destructive: true);
        if (!ok || !mounted) return;
        await _run(() => ref.read(clientProvider)!.rssRemoveRule(name), success: 'Rule deleted');
        await _reloadRules();
    }
  }

  Future<void> _showMatches(String name) async {
    try {
      final data = await ref.read(clientProvider)!.rssMatchingArticles(name);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AppDialog(
          title: 'Matching articles · $name',
          subtitle: 'Articles currently in the RSS reader that match this rule.',
          icon: Icons.fact_check_outlined,
          width: 620,
          actions: [AppButton(label: 'Close', variant: AppButtonVariant.primary, onPressed: () => Navigator.of(context).pop())],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (data.isEmpty) Text('No current articles match this rule.', style: TextStyle(fontSize: 13, color: context.palette.muted)),
              for (final entry in data.entries) ...[
                Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(entry.key.toString(), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700))),
                for (final article in (entry.value is List ? entry.value as List : const []))
                  Padding(padding: const EdgeInsets.only(left: 10, bottom: 3), child: Text('• ${article.toString()}', style: const TextStyle(fontSize: 12.5))),
                const SizedBox(height: 8),
              ],
            ],
          ),
        ),
      );
    } catch (e) {
      if (mounted) showAppSnack(context, describeError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      children: [
        Container(
          height: 50,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(color: palette.panel.withValues(alpha: context.isDark ? 0.5 : 0.82), border: Border(bottom: BorderSide(color: palette.border))),
          child: Row(
            children: [
              _Segmented(
                options: const ['Feeds', 'Auto-download rules'],
                index: _tab,
                onChanged: (i) {
                  setState(() => _tab = i);
                  if (i == 1) _reloadRules();
                },
              ),
              const Spacer(),
              if (_tab == 0) ...[
                AppButton(label: 'Add folder', icon: Icons.create_new_folder_outlined, dense: true, variant: AppButtonVariant.ghost, onPressed: _addFolder),
                AppButton(label: 'Add feed', icon: Icons.add_link_rounded, dense: true, variant: AppButtonVariant.primary, onPressed: _addFeed),
                const SizedBox(width: 4),
                AppIconButton(icon: Icons.refresh_rounded, tooltip: 'Refresh feeds from server', onPressed: _refreshing ? null : () => _reloadItems()),
              ] else ...[
                AppButton(label: 'New rule', icon: Icons.add_rounded, dense: true, variant: AppButtonVariant.primary, onPressed: () => _editRule(null)),
                const SizedBox(width: 4),
                AppIconButton(icon: Icons.refresh_rounded, tooltip: 'Reload rules', onPressed: _reloadRules),
              ],
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? const LoadingView(label: 'Loading RSS reader…')
              : _tab == 0
                  ? _buildFeeds(context)
                  : _buildRules(context),
        ),
        Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: palette.border)), color: palette.panel.withValues(alpha: context.isDark ? 0.55 : 0.8)),
          child: Row(
            children: [
              Text('${_allFeeds.length} feed${_allFeeds.length == 1 ? '' : 's'} · ${_allFeeds.fold<int>(0, (s, f) => s + f.unread)} unread · ${_rules.length} auto-download rule${_rules.length == 1 ? '' : 's'}', style: TextStyle(fontSize: 11.5, color: palette.muted)),
              const Spacer(),
              Text('RSS feeds are fetched and processed by the qBittorrent server', style: TextStyle(fontSize: 11.5, color: palette.muted)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildFeeds(BuildContext context) {
    final palette = context.palette;
    if (_error != null && _tree.isEmpty) {
      return Center(child: Padding(padding: const EdgeInsets.all(24), child: InlineError(message: _error!, onRetry: _bootstrap)));
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          width: 272,
          color: palette.panel.withValues(alpha: context.isDark ? 0.45 : 0.68),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 6, 4),
                child: Row(
                  children: [
                    Expanded(child: Text('FEEDS', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 0.85, color: palette.muted))),
                    if (_refreshing) const SizedBox(width: 11, height: 11, child: CircularProgressIndicator(strokeWidth: 1.6)),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(6, 0, 6, 10),
                  children: [
                    _TreeRow(
                      icon: Icons.rss_feed_rounded,
                      label: 'All feeds',
                      count: _allFeeds.fold<int>(0, (s, f) => s + f.unread),
                      selected: _selectedPath == null,
                      depth: 0,
                      onTap: () => setState(() => _selectedPath = null),
                    ),
                    for (final node in _tree) ..._buildTreeRows(node, 0),
                  ],
                ),
              ),
              if (_tree.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
                  child: Text('No feeds yet. Add a folder, then add an RSS feed URL. Torrent feeds with enclosures can be sent to qBittorrent in one click.', style: TextStyle(fontSize: 11.5, color: palette.muted, height: 1.4)),
                ),
            ],
          ),
        ),
        VerticalDivider(width: 1, color: palette.border),
        Expanded(child: _buildArticles(context)),
      ],
    );
  }

  List<Widget> _buildTreeRows(_RssNode node, int depth) {
    final expanded = _expanded.contains(node.path);
    final rows = <Widget>[
      _TreeRow(
        icon: node.isFolder ? (expanded ? Icons.folder_open_rounded : Icons.folder_rounded) : Icons.rss_feed_rounded,
        label: node.name,
        count: node.unread,
        selected: _selectedPath == node.path,
        depth: depth,
        expandable: node.isFolder && node.children.isNotEmpty,
        expanded: expanded,
        error: node.hasError,
        loading: node.isLoading,
        onToggle: node.isFolder
            ? () => setState(() => expanded ? _expanded.remove(node.path) : _expanded.add(node.path))
            : null,
        onTap: () => setState(() => _selectedPath = node.path),
        onSecondaryTap: (pos) => _nodeMenu(node, pos),
      ),
    ];
    if (node.isFolder && expanded) {
      for (final child in node.children) {
        rows.addAll(_buildTreeRows(child, depth + 1));
      }
    }
    return rows;
  }

  Widget _buildArticles(BuildContext context) {
    final palette = context.palette;
    final node = _findNode(_tree, _selectedPath);
    final List<({_RssNode feed, Map<String, dynamic> article})> items;
    if (node == null) {
      items = [for (final feed in _allFeeds) ...feed.collectArticles()];
    } else {
      items = node.collectArticles();
    }
    items.sort((a, b) => _parseDate(b.article['date'])?.compareTo(_parseDate(a.article['date']) ?? DateTime(1970)) ?? 0);
    final title = node?.name ?? 'All feeds';
    final unread = items.where((e) => e.article['isRead'] != true).length;
    final markTarget = node == null
        ? null
        : () async {
            await _run(() => ref.read(clientProvider)!.rssMarkAsRead(node.path));
            await _reloadItems(silent: true);
          };
    return Column(
      children: [
        Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: palette.border))),
          child: Row(
            children: [
              Expanded(child: Text(title, overflow: TextOverflow.ellipsis, style: context.texts.titleMedium?.copyWith(fontSize: 14))),
              if (items.isNotEmpty) Pill('$unread unread · ${items.length} articles', dense: true, color: unread > 0 ? context.colors.primary : null),
              const SizedBox(width: 8),
              if (markTarget != null)
                AppButton(label: 'Mark all read', icon: Icons.mark_email_read_outlined, dense: true, variant: AppButtonVariant.ghost, onPressed: unread == 0 ? null : markTarget),
              if (node != null)
                AppIconButton(compact: true, icon: Icons.refresh_rounded, tooltip: 'Refresh this ${node.isFolder ? 'folder' : 'feed'}', onPressed: () async {
                    await _run(() => ref.read(clientProvider)!.rssRefreshItem(node.path), success: 'Refresh requested');
                    await Future<void>.delayed(const Duration(milliseconds: 700));
                    if (mounted) await _reloadItems(silent: true);
                  }),
            ],
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? EmptyState(
                  icon: Icons.rss_feed_rounded,
                  title: node == null ? 'No articles yet' : 'No articles in this ${node.isFolder ? 'folder' : 'feed'}',
                  message: node == null && _tree.isEmpty ? 'Add an RSS feed to start reading articles. Feeds with torrent enclosures can send downloads straight to qBittorrent.' : 'Refresh the feed or check that its URL is still valid.',
                  action: _tree.isEmpty ? AppButton(label: 'Add feed', icon: Icons.add_link_rounded, variant: AppButtonVariant.primary, onPressed: _addFeed) : null,
                )
              : ListView.separated(
                  itemCount: items.length,
                  separatorBuilder: (_, _) => Divider(height: 1, color: palette.border.withValues(alpha: 0.5)),
                  itemBuilder: (context, i) {
                    final entry = items[i];
                    final a = entry.article;
                    final isRead = a['isRead'] == true;
                    final title = _stripHtml((a['title'] ?? 'Untitled').toString());
                    final desc = _stripHtml((a['description'] ?? '').toString());
                    final date = _parseDate(a['date']);
                    final torrentUrl = _articleTorrentUrl(a);
                    final link = (a['link'] ?? '').toString();
                    return _ArticleRow(
                      title: title,
                      description: desc,
                      feedName: entry.feed.name,
                      date: date,
                      isRead: isRead,
                      hasTorrent: torrentUrl != null,
                      hasLink: link.isNotEmpty,
                      onMarkRead: isRead ? null : () => _markArticle(entry.feed, a),
                      onAdd: torrentUrl == null ? null : () => _addArticle(entry.feed, a),
                      onOpen: link.isEmpty ? null : () => _openExternal(link),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildRules(BuildContext context) {
    final palette = context.palette;
    if (_rulesError != null) {
      return Center(child: Padding(padding: const EdgeInsets.all(24), child: InlineError(message: _rulesError!, onRetry: _reloadRules)));
    }
    final names = _rules.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    if (names.isEmpty) {
      return EmptyState(
        icon: Icons.auto_awesome_motion_outlined,
        title: 'No auto-download rules',
        message: 'Rules watch your RSS feeds and automatically add matching torrents to qBittorrent with the options you choose — for example a category, save path, regex filter or smart episode filter.',
        action: AppButton(label: 'Create a rule', icon: Icons.add_rounded, variant: AppButtonVariant.primary, onPressed: () => _editRule(null)),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Rules are evaluated by the qBittorrent server whenever feeds are processed. Disabled rules preview matches but do not download.', style: TextStyle(fontSize: 12.5, color: palette.muted)),
              const SizedBox(height: 12),
              for (final name in names) ...[
                _RuleCard(name: name, rule: _rules[name]!, onEdit: () => _editRule(name), onMenu: (pos) => _ruleMenu(name, _rules[name]!, pos)),
                const SizedBox(height: 8),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openExternal(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      if (mounted) showAppSnack(context, describeError(e), error: true);
    }
  }

  DateTime? _parseDate(dynamic raw) {
    if (raw == null) return null;
    final text = raw.toString().trim();
    if (text.isEmpty) return null;
    try {
      return HttpDate.parse(text).toLocal();
    } catch (_) {
      return DateTime.tryParse(text)?.toLocal();
    }
  }
}

String _stripHtml(String input) {
  var value = input.replaceAll(RegExp(r'<[^>]*>'), ' ');
  value = value
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return value;
}

String _formatArticleDate(DateTime? date) {
  if (date == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${date.year}-${two(date.month)}-${two(date.day)} ${two(date.hour)}:${two(date.minute)}';
}

class _FeedInput {
  const _FeedInput({required this.url, required this.name});
  final String url;
  final String name;
}

class _AddFeedDialog extends StatefulWidget {
  const _AddFeedDialog({required this.parentPath, required this.existingFeeds});
  final String parentPath;
  final Set<String> existingFeeds;

  @override
  State<_AddFeedDialog> createState() => _AddFeedDialogState();
}

class _AddFeedDialogState extends State<_AddFeedDialog> {
  final _url = TextEditingController();
  final _name = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final url = _url.text.trim();
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      setState(() => _error = 'Enter an http:// or https:// RSS feed URL.');
      return;
    }
    if (widget.existingFeeds.contains(url)) {
      setState(() => _error = 'This feed is already in the RSS reader.');
      return;
    }
    var name = _name.text.trim();
    if (name.isEmpty) name = uri.host;
    if (widget.parentPath.isEmpty && _name.text.trim().isEmpty) name = '';
    Navigator.of(context).pop(_FeedInput(url: url, name: name));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AppDialog(
      title: 'Add RSS feed',
      subtitle: widget.parentPath.isEmpty ? 'The feed will be added at the top level of the RSS reader.' : 'The feed will be added inside “${widget.parentPath}”.',
      icon: Icons.add_link_rounded,
      width: 540,
      actions: [
        AppButton(label: 'Cancel', onPressed: () => Navigator.of(context).pop()),
        AppButton(label: 'Add feed', variant: AppButtonVariant.primary, onPressed: _submit),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(controller: _url, autofocus: true, decoration: const InputDecoration(labelText: 'Feed URL', hintText: 'https://example.com/feed.xml', prefixIcon: Icon(Icons.link_rounded, size: 17)), onSubmitted: (_) => _submit()),
          const SizedBox(height: 12),
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Display name (optional)', hintText: 'Defaults to the site hostname', prefixIcon: Icon(Icons.label_outline_rounded, size: 17)), onSubmitted: (_) => _submit()),
          const SizedBox(height: 10),
          Text('Feeds with torrent enclosures can be sent to qBittorrent directly from the article list.', style: TextStyle(fontSize: 11.5, color: palette.muted)),
          if (_error != null) ...[const SizedBox(height: 10), InlineError(message: _error!)],
        ],
      ),
    );
  }
}

class _TreeRow extends StatefulWidget {
  const _TreeRow({
    required this.icon,
    required this.label,
    required this.count,
    required this.selected,
    required this.depth,
    required this.onTap,
    this.onToggle,
    this.expandable = false,
    this.expanded = false,
    this.error = false,
    this.loading = false,
    this.onSecondaryTap,
  });

  final IconData icon;
  final String label;
  final int count;
  final bool selected;
  final int depth;
  final VoidCallback onTap;
  final VoidCallback? onToggle;
  final bool expandable;
  final bool expanded;
  final bool error;
  final bool loading;
  final void Function(Offset globalPosition)? onSecondaryTap;

  @override
  State<_TreeRow> createState() => _TreeRowState();
}

class _TreeRowState extends State<_TreeRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colors = context.colors;
    final fg = widget.selected ? colors.primary : (context.isDark ? const Color(0xFFB3C0D3) : const Color(0xFF46556B));
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onSecondaryTapDown: widget.onSecondaryTap == null ? null : (d) => widget.onSecondaryTap!(d.globalPosition),
        child: Container(
          height: 30,
          margin: const EdgeInsets.symmetric(vertical: 1),
          padding: EdgeInsets.only(left: 4 + widget.depth * 13.0, right: 6),
          decoration: BoxDecoration(
            color: widget.selected ? colors.primary.withValues(alpha: context.isDark ? 0.16 : 0.11) : (_hover ? palette.hover : Colors.transparent),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 18,
                child: widget.expandable
                    ? AppInkWell(
                        onTap: widget.onToggle,
                        borderRadius: BorderRadius.circular(4),
                        child: Icon(widget.expanded ? Icons.expand_more_rounded : Icons.chevron_right_rounded, size: 16, color: fg),
                      )
                    : const SizedBox.shrink(),
              ),
              Icon(widget.icon, size: 14, color: widget.error ? palette.danger : fg),
              const SizedBox(width: 5),
              Expanded(child: Text(widget.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: widget.selected || widget.count > 0 ? FontWeight.w600 : FontWeight.w500, color: widget.selected ? colors.primary : colors.onSurface.withValues(alpha: 0.92)))),
              if (widget.loading) const SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 1.5)),
              if (widget.error) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(Icons.error_outline_rounded, size: 13, color: palette.danger)),
              if (widget.count > 0) ...[
                const SizedBox(width: 5),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                  decoration: BoxDecoration(color: colors.primary.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)),
                  child: Text('${widget.count}', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: colors.primary)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ArticleRow extends StatefulWidget {
  const _ArticleRow({required this.title, required this.description, required this.feedName, required this.date, required this.isRead, required this.hasTorrent, required this.hasLink, this.onMarkRead, this.onAdd, this.onOpen});
  final String title;
  final String description;
  final String feedName;
  final DateTime? date;
  final bool isRead;
  final bool hasTorrent;
  final bool hasLink;
  final VoidCallback? onMarkRead;
  final VoidCallback? onAdd;
  final VoidCallback? onOpen;

  @override
  State<_ArticleRow> createState() => _ArticleRowState();
}

class _ArticleRowState extends State<_ArticleRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colors = context.colors;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Container(
        color: _hover ? palette.hover : Colors.transparent,
        padding: const EdgeInsets.fromLTRB(14, 9, 8, 9),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 7,
              height: 7,
              margin: const EdgeInsets.only(top: 5, right: 9),
              decoration: BoxDecoration(color: widget.isRead ? Colors.transparent : colors.primary, shape: BoxShape.circle, border: widget.isRead ? Border.all(color: palette.muted.withValues(alpha: 0.5)) : null),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: widget.isRead ? FontWeight.w500 : FontWeight.w700, color: widget.isRead ? colors.onSurface.withValues(alpha: 0.75) : colors.onSurface)),
                  if (widget.description.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(widget.description, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: palette.muted))),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Icon(Icons.rss_feed_rounded, size: 11, color: palette.muted),
                      const SizedBox(width: 4),
                      Flexible(child: Text(widget.feedName, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: palette.muted))),
                      if (widget.date != null) ...[const SizedBox(width: 8), Text(_formatArticleDate(widget.date), style: TextStyle(fontSize: 11, color: palette.muted))],
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (widget.hasTorrent) Padding(padding: const EdgeInsets.only(top: 2), child: AppButton(label: 'Add to qBittorrent', icon: Icons.download_rounded, dense: true, variant: AppButtonVariant.subtle, onPressed: widget.onAdd)),
            if (widget.hasLink) AppIconButton(compact: true, icon: Icons.open_in_new_rounded, tooltip: 'Open article link', onPressed: widget.onOpen),
            AppIconButton(compact: true, icon: widget.isRead ? Icons.drafts_outlined : Icons.mark_email_read_outlined, tooltip: widget.isRead ? 'Already read' : 'Mark as read', onPressed: widget.onMarkRead),
          ],
        ),
      ),
    );
  }
}

class _Segmented extends StatelessWidget {
  const _Segmented({required this.options, required this.index, required this.onChanged});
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
              decoration: BoxDecoration(color: selected ? palette.panel : Colors.transparent, borderRadius: BorderRadius.circular(6)),
              child: Text(options[i], style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: selected ? context.colors.onSurface : palette.muted)),
            ),
          );
        }),
      ),
    );
  }
}

class _RuleCard extends StatelessWidget {
  const _RuleCard({required this.name, required this.rule, required this.onEdit, required this.onMenu});
  final String name;
  final Map<String, dynamic> rule;
  final VoidCallback onEdit;
  final void Function(Offset position) onMenu;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final enabled = rule['enabled'] == true;
    final name = this.name;
    final feeds = (rule['affectedFeeds'] as List?)?.length ?? 0;
    final must = (rule['mustContain'] ?? '').toString();
    final mustNot = (rule['mustNotContain'] ?? '').toString();
    final category = (rule['assignedCategory'] ?? '').toString();
    final smart = rule['smartFilter'] == true;
    final regex = rule['useRegex'] == true;
    return Panel(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(width: 34, height: 34, decoration: BoxDecoration(color: (enabled ? palette.success : palette.muted).withValues(alpha: 0.12), borderRadius: BorderRadius.circular(9)), child: Icon(enabled ? Icons.auto_awesome_motion_rounded : Icons.pause_circle_outline_rounded, size: 18, color: enabled ? palette.success : palette.muted)),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(child: Text(name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700))),
                    const SizedBox(width: 7),
                    Pill(enabled ? 'Enabled' : 'Disabled', color: enabled ? palette.success : palette.muted, dense: true),
                    if (regex) ...[const SizedBox(width: 5), const Pill('Regex', dense: true)],
                    if (smart) ...[const SizedBox(width: 5), const Pill('Smart filter', dense: true)],
                  ],
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 14,
                  runSpacing: 4,
                  children: [
                    _RuleFact(label: 'Must contain', value: must.isEmpty ? 'Anything' : must),
                    _RuleFact(label: 'Must not contain', value: mustNot.isEmpty ? '—' : mustNot),
                    _RuleFact(label: 'Category', value: category.isEmpty ? 'Uncategorized' : category),
                    _RuleFact(label: 'Feeds', value: '$feeds selected'),
                    _RuleFact(label: 'Add paused', value: rule['addPaused'] == true ? 'Yes' : 'No'),
                    if ((rule['savePath'] ?? '').toString().isNotEmpty) _RuleFact(label: 'Save path', value: rule['savePath'].toString()),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          AppButton(label: 'Edit', icon: Icons.edit_outlined, dense: true, variant: AppButtonVariant.secondary, onPressed: onEdit),
          Builder(builder: (context) {
            return AppIconButton(icon: Icons.more_horiz_rounded, tooltip: 'More rule actions', onPressed: () {
                final box2 = context.findRenderObject() as RenderBox?;
                if (box2 != null) onMenu(box2.localToGlobal(Offset(box2.size.width - 20, box2.size.height)));
              });
          }),
        ],
      ),
    );
  }
}

class _RuleFact extends StatelessWidget {
  const _RuleFact({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: '$label: ', style: TextStyle(fontSize: 11.5, color: context.palette.muted)),
          TextSpan(text: value, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: context.colors.onSurface.withValues(alpha: 0.9))),
        ],
      ),
    );
  }
}

class _RuleEditorDialog extends ConsumerStatefulWidget {
  const _RuleEditorDialog({this.existingName, this.existing, required this.feeds});
  final String? existingName;
  final Map<String, dynamic>? existing;
  final List<_RssNode> feeds;

  @override
  ConsumerState<_RuleEditorDialog> createState() => _RuleEditorDialogState();
}

class _RuleEditorDialogState extends ConsumerState<_RuleEditorDialog> {
  late final TextEditingController _name = TextEditingController(text: widget.existingName ?? '');
  late final TextEditingController _must = TextEditingController(text: (widget.existing?['mustContain'] ?? '').toString());
  late final TextEditingController _mustNot = TextEditingController(text: (widget.existing?['mustNotContain'] ?? '').toString());
  late final TextEditingController _episode = TextEditingController(text: (widget.existing?['episodeFilter'] ?? '').toString());
  late final TextEditingController _ignoreDays = TextEditingController(text: ((widget.existing?['ignoreDays'] as num?) ?? 0).toString());
  late final TextEditingController _savePath = TextEditingController(text: (widget.existing?['savePath'] ?? '').toString());
  late bool _enabled = widget.existing?['enabled'] == true || widget.existing == null;
  late bool _useRegex = widget.existing?['useRegex'] == true;
  late bool _smart = widget.existing?['smartFilter'] == true;
  late bool _addPaused = widget.existing?['addPaused'] == true;
  late String _category = (widget.existing?['assignedCategory'] ?? '').toString();
  late final Set<String> _affected = {...((widget.existing?['affectedFeeds'] as List?) ?? const []).map((e) => e.toString())};
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [_name, _must, _mustNot, _episode, _ignoreDays, _savePath]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _browse() async {
    final picked = await showRemoteDirectoryDialog(context, initialPath: _savePath.text.trim());
    if (picked != null && mounted) setState(() => _savePath.text = picked);
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Give the rule a name.');
      return;
    }
    final ignoreDays = int.tryParse(_ignoreDays.text.trim());
    if (ignoreDays == null || ignoreDays < 0) {
      setState(() => _error = 'Ignore days must be a non-negative whole number.');
      return;
    }
    final existing = widget.existing ?? const <String, dynamic>{};
    final def = <String, dynamic>{
      ...existing,
      'enabled': _enabled,
      'mustContain': _must.text.trim(),
      'mustNotContain': _mustNot.text.trim(),
      'useRegex': _useRegex,
      'episodeFilter': _episode.text.trim(),
      'smartFilter': _smart,
      'affectedFeeds': _affected.toList(),
      'ignoreDays': ignoreDays,
      'addPaused': _addPaused,
      'assignedCategory': _category,
      'savePath': _savePath.text.trim(),
      'previouslyMatchedEpisodes': existing['previouslyMatchedEpisodes'] ?? const <String>[],
      'lastMatch': existing['lastMatch'] ?? '',
    };
    setState(() {
      _saving = true;
      _error = null;
    });
    if (mounted) Navigator.of(context).pop((name: name, def: def));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final categories = ref.watch(sessionProvider.select((s) => s.sync.categories.keys.toList()..sort()));
    final feedOptions = widget.feeds;
    if (_category.isNotEmpty && !categories.contains(_category)) _category = '';
    return AppDialog(
      title: widget.existingName == null ? 'New auto-download rule' : 'Edit rule · ${widget.existingName}',
      subtitle: 'Matching articles from the selected feeds are added to qBittorrent automatically.',
      icon: Icons.auto_awesome_motion_outlined,
      width: 680,
      actions: [
        AppButton(label: 'Cancel', onPressed: _saving ? null : () => Navigator.of(context).pop()),
        AppButton(label: 'Save rule', variant: AppButtonVariant.primary, busy: _saving, onPressed: _save),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(controller: _name, enabled: widget.existingName == null, autofocus: widget.existingName == null, decoration: const InputDecoration(labelText: 'Rule name', hintText: 'Ubuntu ISOs', prefixIcon: Icon(Icons.label_outline_rounded, size: 17), helperText: 'Use the menu on the rule to rename it later.')),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: TextField(controller: _must, decoration: const InputDecoration(labelText: 'Must contain', hintText: 'ubuntu', prefixIcon: Icon(Icons.add_circle_outline_rounded, size: 17)))),
              const SizedBox(width: 12),
              Expanded(child: TextField(controller: _mustNot, decoration: const InputDecoration(labelText: 'Must not contain', hintText: 'server', prefixIcon: Icon(Icons.remove_circle_outline_rounded, size: 17)))),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            children: [
              _RuleCheck(label: 'Rule enabled', value: _enabled, onChanged: (v) => setState(() => _enabled = v)),
              _RuleCheck(label: 'Use regular expressions', value: _useRegex, onChanged: (v) => setState(() => _useRegex = v)),
              _RuleCheck(label: 'Smart episode filter', value: _smart, onChanged: (v) => setState(() => _smart = v)),
              _RuleCheck(label: 'Add stopped / paused', value: _addPaused, onChanged: (v) => setState(() => _addPaused = v)),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(flex: 2, child: TextField(controller: _episode, decoration: const InputDecoration(labelText: 'Episode filter', hintText: '1x01-; 2x03;', helperText: 'Smart episode filter syntax, e.g. “1x01-;” for all episodes from season 1'))),
              const SizedBox(width: 12),
              Expanded(child: TextField(controller: _ignoreDays, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Ignore days after match', hintText: '0'))),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: AppSelect<String>(label: 'Assigned category', value: _category, items: [(value: '', label: 'No category'), ...categories.map((c) => (value: c, label: c))], onChanged: (v) => setState(() => _category = v ?? ''))),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: TextField(controller: _savePath, style: const TextStyle(fontFamily: 'Menlo', fontSize: 12), decoration: const InputDecoration(labelText: 'Save path (optional)', hintText: 'Default save path'))),
                    const SizedBox(width: 6),
                    Padding(padding: const EdgeInsets.only(top: 2), child: AppIconButton(icon: Icons.folder_open_rounded, tooltip: 'Browse server folders', onPressed: _browse)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(children: [Text('Affected feeds', style: context.texts.titleSmall?.copyWith(fontSize: 13)), const Spacer(), Text('${_affected.length} of ${feedOptions.length} selected', style: TextStyle(fontSize: 11.5, color: palette.muted))]),
          const SizedBox(height: 6),
          Container(
            constraints: const BoxConstraints(maxHeight: 180),
            decoration: BoxDecoration(color: palette.panelAlt.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(9), border: Border.all(color: palette.border)),
            child: feedOptions.isEmpty
                ? Padding(padding: const EdgeInsets.all(14), child: Text('No feeds exist yet. Add RSS feeds first, then select them here.', style: TextStyle(fontSize: 12.5, color: palette.muted)))
                : SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    child: Column(
                      children: feedOptions.map((feed) {
                        final checked = _affected.contains(feed.url);
                        return AppInkWell(
                          borderRadius: BorderRadius.circular(6),
                          onTap: () => setState(() => checked ? _affected.remove(feed.url) : _affected.add(feed.url)),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
                            child: Row(
                              children: [
                                Checkbox(value: checked, onChanged: (v) => setState(() => v == true ? _affected.add(feed.url) : _affected.remove(feed.url))),
                                const SizedBox(width: 4),
                                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(feed.path, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)), Text(feed.url, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: palette.muted))])),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
          ),
          if (_error != null) ...[const SizedBox(height: 10), InlineError(message: _error!)],
        ],
      ),
    );
  }
}

class _RuleCheck extends StatelessWidget {
  const _RuleCheck({required this.label, required this.value, required this.onChanged});
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return AppInkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Checkbox(value: value, onChanged: (v) => onChanged(v ?? false)),
            const SizedBox(width: 2),
            Text(label, style: const TextStyle(fontSize: 12.5)),
          ],
        ),
      ),
    );
  }
}
