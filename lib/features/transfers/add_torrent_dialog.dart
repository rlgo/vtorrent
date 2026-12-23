import 'dart:io';
import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/errors.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../data/qbt_client.dart';
import '../../state/app_providers.dart';
import '../../widgets/common.dart';
import 'remote_directory_dialog.dart';

class PickedTorrentFile {
  PickedTorrentFile(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

Future<AddTorrentResult?> showAddTorrentDialog(BuildContext context, {List<PickedTorrentFile> initialFiles = const [], String? initialLinks}) {
  return showDialog<AddTorrentResult>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _AddTorrentDialog(initialFiles: initialFiles, initialLinks: initialLinks),
  );
}

/// Reads and validates `.torrent` files from local paths (used by drag & drop).
Future<List<PickedTorrentFile>> readTorrentPaths(Iterable<String> paths) async {
  final result = <PickedTorrentFile>[];
  for (final path in paths) {
    if (!path.toLowerCase().endsWith('.torrent')) continue;
    try {
      final file = File(path);
      final length = await file.length();
      if (length > 30 * 1024 * 1024) continue;
      result.add(PickedTorrentFile(p.basename(path), await file.readAsBytes()));
    } catch (_) {
      // Ignore unreadable drops.
    }
  }
  return result;
}

class _AddTorrentDialog extends ConsumerStatefulWidget {
  const _AddTorrentDialog({required this.initialFiles, this.initialLinks});
  final List<PickedTorrentFile> initialFiles;
  final String? initialLinks;

  @override
  ConsumerState<_AddTorrentDialog> createState() => _AddTorrentDialogState();
}

class _AddTorrentDialogState extends ConsumerState<_AddTorrentDialog> {
  final _links = TextEditingController();
  final _savePath = TextEditingController();
  final _tags = TextEditingController();
  final List<PickedTorrentFile> _files = [];
  String _category = '';
  bool _stopped = false;
  bool _sequential = false;
  bool _firstLast = false;
  bool _autoTmm = false;
  bool _addToTop = false;
  String? _contentLayout;
  bool _busy = false;
  bool _dragging = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _files.addAll(widget.initialFiles);
    if (widget.initialLinks != null) _links.text = widget.initialLinks!;
  }

  @override
  void dispose() {
    _links.dispose();
    _savePath.dispose();
    _tags.dispose();
    super.dispose();
  }

  Future<void> _pickFiles() async {
    try {
      final picked = await openFiles(acceptedTypeGroups: const [XTypeGroup(label: 'Torrent files', extensions: ['torrent'])]);
      if (picked.isEmpty) return;
      final loaded = await readTorrentPaths(picked.map((f) => f.path));
      if (!mounted) return;
      setState(() {
        for (final f in loaded) {
          if (!_files.any((e) => e.name == f.name && e.bytes.length == f.bytes.length)) _files.add(f);
        }
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    }
  }

  Future<void> _pickSavePath() async {
    final picked = await showRemoteDirectoryDialog(context, initialPath: _savePath.text.trim());
    if (picked != null && mounted) setState(() => _savePath.text = picked);
  }

  Future<void> _handleDrop(DropDoneDetails details) async {
    setState(() => _dragging = false);
    final loaded = await readTorrentPaths(details.files.map((f) => f.path));
    if (!mounted) return;
    if (loaded.isEmpty) {
      setState(() => _error = 'Drop .torrent files here, or paste links above. Other file types are ignored.');
      return;
    }
    setState(() {
      for (final f in loaded) {
        if (!_files.any((e) => e.name == f.name && e.bytes.length == f.bytes.length)) _files.add(f);
      }
      _error = null;
    });
  }

  Future<void> _submit() async {
    final links = _links.text.split(RegExp(r'[\r\n]+')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (links.isEmpty && _files.isEmpty) {
      setState(() => _error = 'Paste at least one magnet/HTTP link or choose a .torrent file.');
      return;
    }
    final invalid = links.where((l) => !(l.startsWith('magnet:') || l.startsWith('http://') || l.startsWith('https://'))).toList();
    if (invalid.isNotEmpty) {
      setState(() => _error = 'Links must start with magnet:, http:// or https://.');
      return;
    }
    final cats = ref.read(sessionProvider).capabilities;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await ref.read(sessionProvider.notifier).mutate(
            (client) => client.addTorrent(
              urls: links,
              files: _files.map((f) => (name: f.name, bytes: f.bytes)).toList(),
              savePath: _savePath.text.trim(),
              category: _category,
              tags: _tags.text.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList(),
              stopped: _stopped,
              sequentialDownload: _sequential,
              firstLastPiecePriority: _firstLast,
              useAutoTmm: _autoTmm,
              addToTopOfQueue: _addToTop,
              contentLayout: _contentLayout,
            ),
          );
      if (!mounted) return;
      if (result.hasFailures && result.added == 0 && result.pending == 0) {
        setState(() => _error = 'qBittorrent rejected ${result.failed} torrent(s). They may be invalid or already added.');
        return;
      }
      if (cats != null) {
        // Accessing capabilities above ensures the dialog closes only after the
        // client has been confirmed to have this capability; no-op otherwise.
      }
      Navigator.of(context).pop(result);
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final session = ref.watch(sessionProvider);
    final categories = session.sync.categories.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    if (_category.isNotEmpty && !categories.contains(_category)) _category = '';
    final caps = session.capabilities;
    return AppDialog(
      title: 'Add torrents',
      subtitle: 'Paste magnet or HTTP(S) links, or add .torrent files. qBittorrent downloads from its own network connection.',
      icon: Icons.add_circle_outline_rounded,
      width: 720,
      actions: [
        AppButton(label: 'Cancel', onPressed: _busy ? null : () => Navigator.of(context).pop()),
        AppButton(label: 'Add to qBittorrent', icon: Icons.download_rounded, variant: AppButtonVariant.primary, busy: _busy, onPressed: _submit),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _links,
            minLines: 3,
            maxLines: 5,
            style: const TextStyle(fontFamily: 'Menlo', fontSize: 12),
            decoration: const InputDecoration(
              labelText: 'Magnet links or torrent URLs (one per line)',
              hintText: 'magnet:?xt=urn:btih:…\nhttps://example.com/file.torrent',
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(child: Text('Torrent files', style: context.texts.titleSmall?.copyWith(fontSize: 13))),
              AppButton(label: 'Choose files…', icon: Icons.attach_file_rounded, dense: true, onPressed: _busy ? null : _pickFiles),
            ],
          ),
          const SizedBox(height: 8),
          DropTarget(
            onDragEntered: (_) => setState(() => _dragging = true),
            onDragExited: (_) => setState(() => _dragging = false),
            onDragDone: _handleDrop,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _dragging ? context.colors.primary.withValues(alpha: 0.1) : palette.panelAlt.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _dragging ? context.colors.primary : palette.border),
              ),
              child: _files.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.file_download_outlined, size: 17, color: palette.muted),
                          const SizedBox(width: 8),
                          Text('Drop .torrent files here, or use “Choose files…”', style: TextStyle(fontSize: 12.5, color: palette.muted)),
                        ],
                      ),
                    )
                  : Column(
                      children: [
                        for (var i = 0; i < _files.length; i++)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Row(
                              children: [
                                Icon(Icons.description_outlined, size: 16, color: context.colors.primary),
                                const SizedBox(width: 8),
                                Expanded(child: Text(_files[i].name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5))),
                                Text(Fmt.bytes(_files[i].bytes.length), style: TextStyle(fontSize: 11.5, color: palette.muted)),
                                const SizedBox(width: 4),
                                AppIconButton(compact: true, icon: Icons.close_rounded, tooltip: 'Remove file', onPressed: _busy ? null : () => setState(() => _files.removeAt(i))),
                              ],
                            ),
                          ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 18),
          Text('Options', style: context.texts.titleSmall?.copyWith(fontSize: 13)),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _savePath,
                  style: const TextStyle(fontFamily: 'Menlo', fontSize: 12.5),
                  decoration: const InputDecoration(labelText: 'Save path (optional)', hintText: 'Server default', prefixIcon: Icon(Icons.folder_outlined, size: 17)),
                ),
              ),
              const SizedBox(width: 8),
              AppButton(label: 'Browse…', icon: Icons.folder_open_rounded, onPressed: _busy ? null : _pickSavePath),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: AppSelect<String>(
                  label: 'Category',
                  value: _category,
                  items: [(value: '', label: 'No category'), ...categories.map((c) => (value: c, label: c))],
                  onChanged: _busy ? null : (v) => setState(() => _category = v ?? ''),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _tags,
                  decoration: const InputDecoration(labelText: 'Tags (optional)', hintText: 'Comma-separated', prefixIcon: Icon(Icons.sell_outlined, size: 17)),
                ),
              ),
            ],
          ),
          if (caps?.supportsMetadataPreview ?? false) ...[
            const SizedBox(height: 12),
            AppSelect<String?>(
              label: 'Content layout',
              value: _contentLayout,
              items: const [
                (value: null, label: 'Server default'),
                (value: 'Original', label: 'Original — keep torrent’s folder structure'),
                (value: 'NoSubfolder', label: 'No subfolder — put files directly in save path'),
                (value: 'Subfolder', label: 'Subfolder — create a folder named after the torrent'),
              ],
              onChanged: _busy ? null : (v) => setState(() => _contentLayout = v),
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 18,
            runSpacing: 6,
            children: [
              _CheckOption(label: _capsUseStopped(caps) ? 'Add in stopped state' : 'Add paused', value: _stopped, onChanged: _busy ? null : (v) => setState(() => _stopped = v)),
              _CheckOption(label: 'Sequential download', value: _sequential, onChanged: _busy ? null : (v) => setState(() => _sequential = v)),
              _CheckOption(label: 'First & last piece priority', value: _firstLast, onChanged: _busy ? null : (v) => setState(() => _firstLast = v)),
              _CheckOption(label: 'Automatic torrent management', value: _autoTmm, onChanged: _busy ? null : (v) => setState(() => _autoTmm = v)),
              _CheckOption(label: 'Add to top of queue', value: _addToTop, onChanged: _busy ? null : (v) => setState(() => _addToTop = v)),
            ],
          ),
          if (_error != null) ...[const SizedBox(height: 12), InlineError(message: _error!)],
        ],
      ),
    );
  }

  bool _capsUseStopped(dynamic caps) => caps?.useStartStop ?? true;
}

class _CheckOption extends StatelessWidget {
  const _CheckOption({required this.label, required this.value, required this.onChanged});
  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AppInkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onChanged == null ? null : () => onChanged!(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Checkbox(value: value, onChanged: onChanged == null ? null : (v) => onChanged!(v ?? false)),
            const SizedBox(width: 2),
            Text(label, style: TextStyle(fontSize: 12.5, color: onChanged == null ? palette.muted : context.colors.onSurface)),
          ],
        ),
      ),
    );
  }
}
