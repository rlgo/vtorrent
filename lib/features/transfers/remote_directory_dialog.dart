import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/theme.dart';
import '../../state/app_providers.dart';
import '../../widgets/common.dart';
import '../../widgets/app_icons.dart';

/// Browses directories on the qBittorrent host (not on this Mac).
Future<String?> showRemoteDirectoryDialog(BuildContext context, {String initialPath = '', String title = 'Choose folder on server'}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _RemoteDirectoryDialog(initialPath: initialPath, title: title),
  );
}

class _RemoteDirectoryDialog extends ConsumerStatefulWidget {
  const _RemoteDirectoryDialog({required this.initialPath, required this.title});
  final String initialPath;
  final String title;

  @override
  ConsumerState<_RemoteDirectoryDialog> createState() => _RemoteDirectoryDialogState();
}

class _RemoteDirectoryDialogState extends ConsumerState<_RemoteDirectoryDialog> {
  final _pathController = TextEditingController();
  List<String> _entries = const [];
  bool _loading = false;
  String? _error;
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    _pathController.text = widget.initialPath;
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  Future<void> _bootstrap() async {
    if (_initialized) return;
    _initialized = true;
    if (_pathController.text.trim().isEmpty) {
      final client = ref.read(clientProvider);
      if (client != null) {
        try {
          final path = await client.defaultSavePath();
          if (mounted && _pathController.text.trim().isEmpty) _pathController.text = path;
        } catch (_) {}
      }
    }
    await _load(_pathController.text.trim());
  }

  bool get _isWindowsPath => _pathController.text.contains('\\') || RegExp(r'^[A-Za-z]:').hasMatch(_pathController.text);

  String _parentOf(String path) {
    final trimmed = path.replaceAll(RegExp(r'[\\/]+$'), '');
    if (trimmed.isEmpty) return path;
    final sep = _isWindowsPath ? r'\' : '/';
    final parts = trimmed.split(RegExp(r'[\\/]'));
    if (parts.length <= 1) return trimmed;
    parts.removeLast();
    if (parts.isEmpty || (parts.length == 1 && RegExp(r'^[A-Za-z]:$').hasMatch(parts.first))) {
      return parts.isEmpty ? sep : '${parts.first}$sep';
    }
    return parts.join(sep);
  }

  String _join(String dir, String name) {
    if (name.startsWith('/') || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(name)) return name;
    final sep = _isWindowsPath ? r'\' : '/';
    return dir.endsWith('/') || dir.endsWith(r'\') ? '$dir$name' : '$dir$sep$name';
  }

  Future<void> _load(String path) async {
    final client = ref.read(clientProvider);
    if (client == null) return;
    if (path.trim().isEmpty) {
      setState(() {
        _error = 'Enter a folder path.';
        _entries = const [];
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await client.getDirectoryContent(path.trim(), mode: 'dirs');
      if (!mounted) return;
      final dirs = raw.map((e) {
        final value = e.toString();
        final normalized = value.endsWith('/') || value.endsWith(r'\') ? value.substring(0, value.length - 1) : value;
        final parts = normalized.split(RegExp(r'[\\/]'));
        return parts.isEmpty ? normalized : parts.last;
      }).where((e) => e.isNotEmpty).toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      setState(() {
        _entries = dirs;
        _loading = false;
        _pathController.text = path.trim();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _entries = const [];
        _error = describeError(e);
      });
    }
  }

  @override
  void dispose() {
    _pathController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final current = _pathController.text.trim();
    final parent = current.isEmpty ? '' : _parentOf(current);
    return AppDialog(
      title: widget.title,
      subtitle: 'Browse folders on the machine running qBittorrent.',
      icon: AppIcons.folderOpen,
      width: 600,
      actions: [
        AppButton(label: 'Cancel', onPressed: () => Navigator.of(context).pop()),
        AppButton(
          label: 'Select this folder',
          icon: AppIcons.check,
          variant: AppButtonVariant.primary,
          onPressed: current.isEmpty ? null : () => Navigator.of(context).pop(current),
        ),
      ],
      child: SizedBox(
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _pathController,
                    autofocus: false,
                    style: const TextStyle(fontFamily: 'Menlo', fontSize: 12.5),
                    decoration: const InputDecoration(labelText: 'Server folder path', prefixIcon: Icon(AppIcons.folder, size: 17)),
                    onSubmitted: (v) => _load(v),
                  ),
                ),
                const SizedBox(width: 8),
                AppButton(label: 'Go', icon: AppIcons.arrowForward, onPressed: _loading ? null : () => _load(_pathController.text)),
              ],
            ),
            const SizedBox(height: 10),
            Expanded(
              child: Container(
                decoration: BoxDecoration(color: context.isDark ? const Color(0xFF0C121A) : Colors.white, borderRadius: BorderRadius.circular(9), border: Border.all(color: palette.border)),
                child: _loading
                    ? const LoadingView(label: 'Reading folders…')
                    : _error != null
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(18),
                              child: InlineError(message: _error!, onRetry: () => _load(_pathController.text)),
                            ),
                          )
                        : ListView(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            children: [
                              if (parent.isNotEmpty && parent != current)
                                _DirRow(
                                  icon: AppIcons.driveFileMove,
                                  name: '..  (parent folder)',
                                  muted: true,
                                  onTap: () => _load(parent),
                                ),
                              ..._entries.map((dir) => _DirRow(
                                    icon: AppIcons.folder,
                                    name: dir,
                                    onTap: () => _load(_join(current, dir)),
                                  )),
                              if (_entries.isEmpty)
                                Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Center(child: Text('No subfolders', style: TextStyle(fontSize: 12.5, color: palette.muted))),
                                ),
                            ],
                          ),
              ),
            ),
            const SizedBox(height: 8),
            Text('Folder listings come from qBittorrent’s Web API and reflect the server’s filesystem.', style: TextStyle(fontSize: 11.5, color: palette.muted)),
          ],
        ),
      ),
    );
  }
}

class _DirRow extends StatelessWidget {
  const _DirRow({required this.icon, required this.name, required this.onTap, this.muted = false});
  final IconData icon;
  final String name;
  final VoidCallback onTap;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AppInkWell(
      onTap: onTap,
      hoverColor: palette.hover,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(
          children: [
            Icon(icon, size: 17, color: muted ? palette.muted : const Color(0xFFE0A93F)),
            const SizedBox(width: 9),
            Expanded(child: Text(name, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: muted ? palette.muted : context.colors.onSurface))),
          ],
        ),
      ),
    );
  }
}
