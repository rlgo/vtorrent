import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/errors.dart';
import '../../core/theme.dart';
import '../../state/app_providers.dart';
import '../../widgets/common.dart';
import '../transfers/remote_directory_dialog.dart';

Future<void> showCreatorDialog(BuildContext context) {
  return showDialog<void>(context: context, builder: (_) => const _CreatorDialog());
}

class _CreatorDialog extends ConsumerStatefulWidget {
  const _CreatorDialog();

  @override
  ConsumerState<_CreatorDialog> createState() => _CreatorDialogState();
}

class _CreatorDialogState extends ConsumerState<_CreatorDialog> {
  final _sourcePath = TextEditingController();
  final _trackers = TextEditingController();
  final _webSeeds = TextEditingController();
  final _comment = TextEditingController();
  final _source = TextEditingController();
  String _format = 'hybrid';
  int _pieceSize = 0;
  bool _ignoreDotfiles = true;
  bool _private = false;
  bool _startSeeding = true;
  bool _optimizeAlignment = true;
  bool _busy = false;
  String? _error;
  List<Map<String, dynamic>> _tasks = const [];
  Timer? _timer;
  String? _savingTaskId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _refreshTasks();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted && _tasks.any((t) => t['status'] == 'Running' || t['status'] == 'Queued')) _refreshTasks();
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _sourcePath.dispose();
    _trackers.dispose();
    _webSeeds.dispose();
    _comment.dispose();
    _source.dispose();
    super.dispose();
  }

  Future<void> _refreshTasks() async {
    final client = ref.read(clientProvider);
    if (client == null) return;
    try {
      final tasks = await client.creatorStatus();
      if (mounted) setState(() => _tasks = tasks);
    } catch (_) {
      // Polling can fail while the server is reconnecting; the next tick retries.
    }
  }

  Future<void> _browse() async {
    final picked = await showRemoteDirectoryDialog(context, initialPath: _sourcePath.text.trim(), title: 'Choose source folder on server');
    if (picked != null && mounted) setState(() => _sourcePath.text = picked);
  }

  String _encodeUrls(String input) {
    return input.split(RegExp(r'[\r\n]+')).map((e) => e.trim()).where((e) => e.isNotEmpty).map(Uri.encodeComponent).join('|');
  }

  Future<void> _create() async {
    final sourcePath = _sourcePath.text.trim();
    if (sourcePath.isEmpty) {
      setState(() => _error = 'Enter the path of the file or folder on the qBittorrent server.');
      return;
    }
    final client = ref.read(clientProvider);
    if (client == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await client.creatorAddTask({
        'sourcePath': sourcePath,
        'format': _format,
        'pieceSize': _pieceSize * 1024,
        'ignoreDotfiles': _ignoreDotfiles,
        'private': _private,
        'startSeeding': _startSeeding,
        'optimizeAlignment': _optimizeAlignment,
        'trackers': _encodeUrls(_trackers.text),
        'urlSeeds': _encodeUrls(_webSeeds.text),
        'comment': _comment.text,
        'source': _source.text.trim(),
      });
      await _refreshTasks();
      if (mounted) showAppSnack(context, 'Torrent creation started on the server');
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveTask(Map<String, dynamic> task) async {
    final id = (task['taskID'] ?? '').toString();
    if (id.isEmpty) return;
    final sourcePath = (task['sourcePath'] ?? 'source').toString();
    final base = p.posix.basename(sourcePath.replaceAll('\\', '/'));
    final location = await getSaveLocation(
      suggestedName: '${base.isEmpty ? id : base}.torrent',
      acceptedTypeGroups: const [XTypeGroup(label: 'Torrent files', extensions: ['torrent'])],
    );
    if (location == null || !mounted) return;
    setState(() => _savingTaskId = id);
    try {
      final bytes = await ref.read(clientProvider)!.creatorTorrentFile(id);
      await File(location.path).writeAsBytes(bytes, flush: true);
      if (mounted) showAppSnack(context, 'Saved ${p.basename(location.path)}');
    } catch (e) {
      if (mounted) showAppSnack(context, describeError(e), error: true);
    } finally {
      if (mounted) setState(() => _savingTaskId = null);
    }
  }

  Future<void> _deleteTask(Map<String, dynamic> task) async {
    final id = (task['taskID'] ?? '').toString();
    if (id.isEmpty) return;
    try {
      await ref.read(clientProvider)!.creatorDeleteTask(id);
      await _refreshTasks();
    } catch (e) {
      if (mounted) showAppSnack(context, describeError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AppDialog(
      title: 'Torrent Creator',
      subtitle: 'Create a .torrent from files already on the qBittorrent server, then save the result to this Mac.',
      icon: Icons.add_box_outlined,
      width: 820,
      actions: [
        AppButton(label: 'Close', onPressed: () => Navigator.of(context).pop()),
        AppButton(label: 'Create torrent', icon: Icons.play_arrow_rounded, variant: AppButtonVariant.primary, busy: _busy, onPressed: _create),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _sourcePath,
                  style: const TextStyle(fontFamily: 'Menlo', fontSize: 12.5),
                  decoration: const InputDecoration(labelText: 'Source file or folder on server', hintText: '/downloads/ubuntu.iso', prefixIcon: Icon(Icons.folder_outlined, size: 17), helperText: 'The source must be readable by the qBittorrent process.'),
                ),
              ),
              const SizedBox(width: 8),
              AppButton(label: 'Browse…', icon: Icons.folder_open_rounded, onPressed: _busy ? null : _browse),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: AppSelect<String>(
                  label: 'Torrent format',
                  value: _format,
                  items: const [
                    (value: 'hybrid', label: 'Hybrid — v1 + v2 (recommended)'),
                    (value: 'v1', label: 'v1 — BitTorrent v1'),
                    (value: 'v2', label: 'v2 — BitTorrent v2'),
                  ],
                  onChanged: _busy ? null : (v) => setState(() => _format = v ?? 'hybrid'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AppSelect<int>(
                  label: 'Piece size',
                  value: _pieceSize,
                  items: const [
                    (value: 0, label: 'Automatic'),
                    (value: 16, label: '16 KiB'),
                    (value: 32, label: '32 KiB'),
                    (value: 64, label: '64 KiB'),
                    (value: 128, label: '128 KiB'),
                    (value: 256, label: '256 KiB'),
                    (value: 512, label: '512 KiB'),
                    (value: 1024, label: '1 MiB'),
                    (value: 2048, label: '2 MiB'),
                    (value: 4096, label: '4 MiB'),
                    (value: 8192, label: '8 MiB'),
                    (value: 16384, label: '16 MiB'),
                    (value: 32768, label: '32 MiB'),
                    (value: 65536, label: '64 MiB'),
                    (value: 131072, label: '128 MiB'),
                  ],
                  onChanged: _busy ? null : (v) => setState(() => _pieceSize = v ?? 0),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 16,
            runSpacing: 2,
            children: [
              _Check(label: 'Ignore dotfiles', value: _ignoreDotfiles, onChanged: _busy ? null : (v) => setState(() => _ignoreDotfiles = v)),
              _Check(label: 'Private torrent (no DHT/PEX/LSD)', value: _private, onChanged: _busy ? null : (v) => setState(() => _private = v)),
              _Check(label: 'Start seeding immediately', value: _startSeeding, onChanged: _busy ? null : (v) => setState(() => _startSeeding = v)),
              _Check(label: 'Optimize alignment', value: _optimizeAlignment, onChanged: _busy ? null : (v) => setState(() => _optimizeAlignment = v)),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _trackers,
                  minLines: 2,
                  maxLines: 4,
                  style: const TextStyle(fontFamily: 'Menlo', fontSize: 11.5),
                  decoration: const InputDecoration(labelText: 'Tracker URLs (one per line)', hintText: 'https://tracker.example/announce\nudp://tracker.example:1337/announce', alignLabelWithHint: true),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _webSeeds,
                  minLines: 2,
                  maxLines: 4,
                  style: const TextStyle(fontFamily: 'Menlo', fontSize: 11.5),
                  decoration: const InputDecoration(labelText: 'Web seed URLs (one per line)', hintText: 'https://mirror.example/files/', alignLabelWithHint: true),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(flex: 3, child: TextField(controller: _comment, decoration: const InputDecoration(labelText: 'Comment (optional)'))),
              const SizedBox(width: 12),
              Expanded(flex: 2, child: TextField(controller: _source, decoration: const InputDecoration(labelText: 'Source (optional)', hintText: 'e.g. release group'))),
            ],
          ),
          if (_error != null) ...[const SizedBox(height: 12), InlineError(message: _error!)],
          const SizedBox(height: 18),
          Row(
            children: [
              Text('Creation tasks', style: context.texts.titleSmall?.copyWith(fontSize: 13)),
              const SizedBox(width: 8),
              if (_tasks.isNotEmpty) Pill('${_tasks.length}', dense: true),
              const Spacer(),
              AppIconButton(compact: true, icon: Icons.refresh_rounded, tooltip: 'Refresh tasks', onPressed: _refreshTasks),
            ],
          ),
          const SizedBox(height: 8),
          if (_tasks.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
              decoration: BoxDecoration(color: palette.panelAlt.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(10), border: Border.all(color: palette.border)),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.hourglass_empty_rounded, size: 16, color: palette.muted),
                  const SizedBox(width: 8),
                  Flexible(child: Text('No creation tasks. Finished tasks can be saved as .torrent files.', style: TextStyle(fontSize: 12.5, color: palette.muted))),
                ],
              ),
            )
          else
            for (final task in _tasks) Padding(padding: const EdgeInsets.only(bottom: 8), child: _TaskRow(task: task, saving: _savingTaskId == task['taskID'], onSave: () => _saveTask(task), onDelete: () => _deleteTask(task))),
          const SizedBox(height: 4),
          Text('Torrent creation runs on the server. Large files may take a while; you can close this dialog and reopen it to see running tasks.', style: TextStyle(fontSize: 11.5, color: palette.muted)),
        ],
      ),
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({required this.task, required this.saving, required this.onSave, required this.onDelete});
  final Map<String, dynamic> task;
  final bool saving;
  final VoidCallback onSave;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final status = (task['status'] ?? 'Queued').toString();
    final progress = ((task['progress'] as num?) ?? 0).toDouble().clamp(0.0, 100.0);
    final source = (task['sourcePath'] ?? '').toString();
    final error = (task['errorMessage'] ?? '').toString();
    final format = (task['format'] ?? '').toString();
    final color = switch (status) {
      'Finished' => palette.success,
      'Failed' => palette.danger,
      'Running' => palette.download,
      _ => palette.warning,
    };
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(color: palette.panelAlt.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(10), border: Border.all(color: palette.border)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(width: 32, height: 32, decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)), child: Icon(status == 'Failed' ? Icons.error_outline_rounded : Icons.description_outlined, size: 17, color: color)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(source, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'Menlo', fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Pill(status, color: color, dense: true),
                    if (format.isNotEmpty) ...[const SizedBox(width: 6), Pill(format, dense: true)],
                    const SizedBox(width: 8),
                    Expanded(
                      child: status == 'Running'
                          ? Row(
                              children: [
                                Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(2), child: LinearProgressIndicator(value: progress / 100, minHeight: 4, color: color, backgroundColor: context.colors.onSurface.withValues(alpha: 0.08)))),
                                const SizedBox(width: 6),
                                Text('${progress.toStringAsFixed(0)}%', style: TextStyle(fontSize: 10.5, color: palette.muted)),
                              ],
                            )
                          : Text(error.isNotEmpty ? error : (task['torrentFilePath'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: error.isNotEmpty ? palette.danger : palette.muted)),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (status == 'Finished') AppButton(label: 'Save .torrent', icon: Icons.save_alt_rounded, dense: true, variant: AppButtonVariant.primary, busy: saving, onPressed: saving ? null : onSave),
          AppIconButton(compact: true, icon: Icons.close_rounded, tooltip: 'Remove task', color: palette.danger, onPressed: onDelete),
        ],
      ),
    );
  }
}

class _Check extends StatelessWidget {
  const _Check({required this.label, required this.value, required this.onChanged});
  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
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
            Text(label, style: TextStyle(fontSize: 12.5, color: onChanged == null ? context.palette.muted : context.colors.onSurface)),
          ],
        ),
      ),
    );
  }
}
