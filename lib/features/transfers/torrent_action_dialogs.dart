import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../models/torrent.dart';
import '../../state/app_providers.dart';
import '../../widgets/common.dart';
import 'remote_directory_dialog.dart';

class DeleteChoice {
  const DeleteChoice({required this.deleteFiles});
  final bool deleteFiles;
}

Future<DeleteChoice?> showDeleteTorrentsDialog(BuildContext context, {required int count, required int totalSize}) {
  return showDialog<DeleteChoice>(context: context, builder: (_) => _DeleteTorrentsDialog(count: count, totalSize: totalSize));
}

class _DeleteTorrentsDialog extends StatefulWidget {
  const _DeleteTorrentsDialog({required this.count, required this.totalSize});
  final int count;
  final int totalSize;

  @override
  State<_DeleteTorrentsDialog> createState() => _DeleteTorrentsDialogState();
}

class _DeleteTorrentsDialogState extends State<_DeleteTorrentsDialog> {
  bool _deleteFiles = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final label = widget.count == 1 ? 'this torrent' : '${widget.count} torrents';
    return AppDialog(
      title: 'Remove $label?',
      icon: Icons.delete_outline_rounded,
      width: 480,
      actions: [
        AppButton(label: 'Cancel', onPressed: () => Navigator.of(context).pop()),
        AppButton(
          label: _deleteFiles ? 'Remove & delete files' : 'Remove torrent${widget.count == 1 ? '' : 's'}',
          variant: AppButtonVariant.danger,
          onPressed: () => Navigator.of(context).pop(DeleteChoice(deleteFiles: _deleteFiles)),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.count == 1
                ? 'The torrent will be removed from qBittorrent. Its downloaded files stay on the server unless you choose otherwise.'
                : 'These ${widget.count} torrents (${Fmt.bytes(widget.totalSize)}) will be removed from qBittorrent. Downloaded files stay on the server unless you choose otherwise.',
            style: const TextStyle(fontSize: 13.5, height: 1.45),
          ),
          const SizedBox(height: 14),
          AppInkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() => _deleteFiles = !_deleteFiles),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: _deleteFiles ? palette.danger.withValues(alpha: 0.12) : palette.panelAlt,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _deleteFiles ? palette.danger.withValues(alpha: 0.6) : palette.border),
              ),
              child: Row(
                children: [
                  Checkbox(value: _deleteFiles, onChanged: (v) => setState(() => _deleteFiles = v ?? false), activeColor: palette.danger),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Also delete downloaded files', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _deleteFiles ? palette.danger : context.colors.onSurface)),
                        const SizedBox(height: 2),
                        Text('Permanently removes up to ${Fmt.bytes(widget.totalSize)} of data from the server. This cannot be undone.', style: TextStyle(fontSize: 11.5, color: palette.muted, height: 1.35)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Dialog used for "Set location", "Save path" etc. Returns the selected remote path.
Future<String?> showSetLocationDialog(BuildContext context, {required String initialPath, int count = 1, String? title}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _SetLocationDialog(initialPath: initialPath, count: count, title: title ?? 'Set location'),
  );
}

class _SetLocationDialog extends ConsumerStatefulWidget {
  const _SetLocationDialog({required this.initialPath, required this.count, required this.title});
  final String initialPath;
  final int count;
  final String title;

  @override
  ConsumerState<_SetLocationDialog> createState() => _SetLocationDialogState();
}

class _SetLocationDialogState extends ConsumerState<_SetLocationDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initialPath);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _browse() async {
    final picked = await showRemoteDirectoryDialog(context, initialPath: _controller.text.trim());
    if (picked != null && mounted) setState(() => _controller.text = picked);
  }

  void _submit() {
    final path = _controller.text.trim();
    if (path.isEmpty) {
      setState(() => _error = 'Enter a folder path on the server.');
      return;
    }
    Navigator.of(context).pop(path);
  }

  @override
  Widget build(BuildContext context) {
    return AppDialog(
      title: widget.title,
      subtitle: widget.count == 1 ? 'Move the torrent’s files on the qBittorrent server.' : 'Move the files of ${widget.count} torrents on the qBittorrent server.',
      icon: Icons.drive_file_move_outline,
      width: 540,
      actions: [
        AppButton(label: 'Cancel', onPressed: () => Navigator.of(context).pop()),
        AppButton(label: 'Move', variant: AppButtonVariant.primary, onPressed: _submit),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  autofocus: true,
                  style: const TextStyle(fontFamily: 'Menlo', fontSize: 12.5),
                  decoration: InputDecoration(labelText: 'Destination folder on server', errorText: _error, prefixIcon: const Icon(Icons.folder_outlined, size: 17)),
                  onSubmitted: (_) => _submit(),
                ),
              ),
              const SizedBox(width: 8),
              AppButton(label: 'Browse…', icon: Icons.folder_open_rounded, onPressed: _browse),
            ],
          ),
          const SizedBox(height: 10),
          Text('The folder must be an absolute path as seen by the machine running qBittorrent.', style: TextStyle(fontSize: 11.5, color: context.palette.muted)),
        ],
      ),
    );
  }
}

class CategorySelection {
  const CategorySelection(this.category);
  final String category;
}

Future<CategorySelection?> showSetCategoryDialog(BuildContext context, {String? initial}) {
  return showDialog<CategorySelection>(context: context, builder: (_) => _SetCategoryDialog(initial: initial));
}

class _SetCategoryDialog extends ConsumerStatefulWidget {
  const _SetCategoryDialog({this.initial});
  final String? initial;

  @override
  ConsumerState<_SetCategoryDialog> createState() => _SetCategoryDialogState();
}

class _SetCategoryDialogState extends ConsumerState<_SetCategoryDialog> {
  late String _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.initial ?? '';
  }

  Future<void> _newCategory() async {
    final created = await showCategoryEditorDialog(context);
    if (created != null && mounted) setState(() => _selected = created);
  }

  @override
  Widget build(BuildContext context) {
    final categories = ref.watch(sessionProvider.select((s) => s.sync.categories));
    final names = categories.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    if (!names.contains(_selected)) _selected = '';
    return AppDialog(
      title: 'Set category',
      icon: Icons.folder_special_outlined,
      width: 460,
      actions: [
        AppButton(label: 'Cancel', onPressed: () => Navigator.of(context).pop()),
        AppButton(label: 'Apply category', variant: AppButtonVariant.primary, onPressed: () => Navigator.of(context).pop(CategorySelection(_selected))),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppSelect<String>(
            label: 'Category',
            value: _selected,
            items: [
              (value: '', label: 'No category'),
              ...names.map((n) => (value: n, label: n)),
            ],
            onChanged: (v) => setState(() => _selected = v ?? ''),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: AppButton(label: 'New category…', icon: Icons.add_rounded, variant: AppButtonVariant.ghost, dense: true, onPressed: _newCategory),
          ),
          Text('Categories can also move torrents when automatic torrent management is enabled.', style: TextStyle(fontSize: 11.5, color: context.palette.muted)),
        ],
      ),
    );
  }
}

const _shareLimitActions = ['Default', 'Stop', 'Remove', 'RemoveWithContent', 'EnableSuperSeeding'];
const _shareLimitModes = ['Default', 'MatchAny', 'MatchAll'];

String _shareActionLabel(String value) => switch (value) {
      'Default' => 'Use global setting',
      'Stop' => 'Stop torrent',
      'Remove' => 'Remove torrent',
      'RemoveWithContent' => 'Remove torrent and files',
      'EnableSuperSeeding' => 'Enable super seeding',
      _ => value,
    };

String _shareModeLabel(String value) => switch (value) {
      'Default' => 'Use global setting',
      'MatchAny' => 'Match any limit',
      'MatchAll' => 'Match all limits',
      _ => value,
    };

/// Creates or edits a category. Returns the category name when saved.
Future<String?> showCategoryEditorDialog(BuildContext context, {String? existing}) {
  return showDialog<String>(context: context, builder: (_) => _CategoryEditorDialog(existing: existing));
}

class _CategoryEditorDialog extends ConsumerStatefulWidget {
  const _CategoryEditorDialog({this.existing});
  final String? existing;

  @override
  ConsumerState<_CategoryEditorDialog> createState() => _CategoryEditorDialogState();
}

class _CategoryEditorDialogState extends ConsumerState<_CategoryEditorDialog> {
  final _name = TextEditingController();
  final _savePath = TextEditingController();
  final _ratio = TextEditingController(text: '-2');
  final _seedTime = TextEditingController(text: '-2');
  final _inactiveTime = TextEditingController(text: '-2');
  String _mode = 'Default';
  String _action = 'Default';
  bool _busy = false;
  bool _loadingDefaults = false;
  String? _error;

  bool get _editing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    if (_editing) {
      final cat = ref.read(sessionProvider).sync.categories[widget.existing];
      _name.text = widget.existing!;
      if (cat != null) {
        _savePath.text = cat.savePath;
        _ratio.text = cat.ratioLimit.toString();
        _seedTime.text = cat.seedingTimeLimit.toString();
        _inactiveTime.text = cat.inactiveSeedingTimeLimit.toString();
        _mode = cat.shareLimitsMode ?? 'Default';
        _action = cat.shareLimitAction ?? 'Default';
      }
    } else {
      _loadingDefaults = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final client = ref.read(clientProvider);
        if (client == null) return;
        try {
          final path = await client.defaultSavePath();
          if (mounted && _savePath.text.isEmpty) _savePath.text = path;
        } catch (_) {}
        if (mounted) setState(() => _loadingDefaults = false);
      });
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _savePath.dispose();
    _ratio.dispose();
    _seedTime.dispose();
    _inactiveTime.dispose();
    super.dispose();
  }

  Future<void> _browse() async {
    final picked = await showRemoteDirectoryDialog(context, initialPath: _savePath.text.trim());
    if (picked != null && mounted) setState(() => _savePath.text = picked);
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter a category name.');
      return;
    }
    if (name.contains('/')) {
      setState(() => _error = 'Use subcategories from the category manager; names themselves cannot contain “/”.');
      return;
    }
    final path = _savePath.text.trim();
    final caps = ref.read(sessionProvider).capabilities;
    final supportsLimits = caps?.supportsCategoryLimits ?? false;
    double? ratio;
    int? seedTime;
    int? inactiveTime;
    if (supportsLimits) {
      ratio = double.tryParse(_ratio.text.trim());
      seedTime = int.tryParse(_seedTime.text.trim());
      inactiveTime = int.tryParse(_inactiveTime.text.trim());
      if (ratio == null || seedTime == null || inactiveTime == null) {
        setState(() => _error = 'Share limits must be numbers. Use -2 for default and -1 for unlimited.');
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider.notifier).mutate((client) async {
        if (_editing) {
          await client.editCategory(
            name: name,
            savePath: path,
            ratioLimit: ratio,
            seedingTimeLimit: seedTime,
            inactiveSeedingTimeLimit: inactiveTime,
            shareLimitsMode: _mode,
            shareLimitAction: _action,
            supportsLimits: supportsLimits,
          );
        } else {
          await client.createCategory(
            name: name,
            savePath: path,
            ratioLimit: ratio ?? -2,
            seedingTimeLimit: seedTime ?? -2,
            inactiveSeedingTimeLimit: inactiveTime ?? -2,
            shareLimitsMode: _mode,
            shareLimitAction: _action,
            supportsLimits: supportsLimits,
          );
        }
      });
      if (mounted) Navigator.of(context).pop(name);
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final caps = ref.watch(sessionProvider.select((s) => s.capabilities));
    final supportsLimits = caps?.supportsCategoryLimits ?? false;
    final palette = context.palette;
    return AppDialog(
      title: _editing ? 'Edit category' : 'New category',
      subtitle: _editing ? 'Update the save path and (on newer servers) share limits for “${widget.existing}”.' : 'Torrents assigned to a category can be filtered and saved to a dedicated folder.',
      icon: Icons.folder_special_outlined,
      width: 520,
      actions: [
        AppButton(label: 'Cancel', onPressed: _busy ? null : () => Navigator.of(context).pop()),
        AppButton(label: _editing ? 'Save changes' : 'Create category', variant: AppButtonVariant.primary, busy: _busy, onPressed: _save),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _name,
            autofocus: !_editing,
            enabled: !_editing,
            decoration: InputDecoration(labelText: 'Category name', hintText: 'Movies', helperText: _editing ? 'Category names cannot be changed after creation.' : 'Use “Parent/Child” to create a nested subcategory.', prefixIcon: const Icon(Icons.label_outline_rounded, size: 17)),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _savePath,
                  style: const TextStyle(fontFamily: 'Menlo', fontSize: 12.5),
                  decoration: InputDecoration(labelText: 'Save path on server', hintText: _loadingDefaults ? 'Loading default…' : '/downloads/movies', prefixIcon: const Icon(Icons.folder_outlined, size: 17)),
                ),
              ),
              const SizedBox(width: 8),
              AppButton(label: 'Browse…', icon: Icons.folder_open_rounded, onPressed: _busy ? null : _browse),
            ],
          ),
          if (supportsLimits) ...[
            const SizedBox(height: 16),
            Row(children: [Text('Category share limits', style: context.texts.titleSmall?.copyWith(fontSize: 13)), const SizedBox(width: 8), const Pill('Web API 2.16.2+', dense: true)]),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: _numberField(_ratio, 'Ratio limit', '-2 default · -1 unlimited')),
                const SizedBox(width: 10),
                Expanded(child: _numberField(_seedTime, 'Seed time (min)', '-2 default · -1 unlimited', decimal: false)),
                const SizedBox(width: 10),
                Expanded(child: _numberField(_inactiveTime, 'Inactive time (min)', '-2 default · -1 unlimited', decimal: false)),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: AppSelect<String>(
                    label: 'When limits are reached',
                    value: _action,
                    items: _shareLimitActions.map((e) => (value: e, label: _shareActionLabel(e))).toList(),
                    onChanged: (v) => setState(() => _action = v ?? 'Default'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: AppSelect<String>(
                    label: 'Limit combination',
                    value: _mode,
                    items: _shareLimitModes.map((e) => (value: e, label: _shareModeLabel(e))).toList(),
                    onChanged: (v) => setState(() => _mode = v ?? 'Default'),
                  ),
                ),
              ],
            ),
          ] else ...[
            const SizedBox(height: 10),
            Text('Per-category share limits require qBittorrent 5.3 (Web API 2.16.2) or newer.', style: TextStyle(fontSize: 11.5, color: palette.muted)),
          ],
          if (_error != null) ...[const SizedBox(height: 12), InlineError(message: _error!)],
        ],
      ),
    );
  }

  Widget _numberField(TextEditingController c, String label, String helper, {bool decimal = true}) {
    return TextField(
      controller: c,
      keyboardType: TextInputType.numberWithOptions(decimal: decimal, signed: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(decimal ? r'[-0-9.]' : r'[-0-9]'))],
      decoration: InputDecoration(labelText: label, helperText: helper, helperMaxLines: 1),
    );
  }
}

Future<void> showCategoryManagerDialog(BuildContext context) {
  return showDialog<void>(context: context, builder: (_) => const _CategoryManagerDialog());
}

class _CategoryManagerDialog extends ConsumerStatefulWidget {
  const _CategoryManagerDialog();

  @override
  ConsumerState<_CategoryManagerDialog> createState() => _CategoryManagerDialogState();
}

class _CategoryManagerDialogState extends ConsumerState<_CategoryManagerDialog> {
  bool _busy = false;

  Future<void> _delete(String name) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Remove category?',
      message: 'Torrents in “$name” will become uncategorized. Their files and downloaded data are not touched.',
      confirmLabel: 'Remove category',
      destructive: true,
    );
    if (!ok) return;
    try {
      await ref.read(sessionProvider.notifier).mutate((c) => c.removeCategories([name]));
    } catch (e) {
      if (mounted) showAppSnack(context, describeError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final categories = ref.watch(sessionProvider.select((s) => s.sync.categories));
    final torrents = ref.watch(sessionProvider.select((s) => s.sync.torrents.values));
    final names = categories.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return AppDialog(
      title: 'Categories',
      subtitle: 'Categories organize torrents and can optionally control where automatic torrent management stores them.',
      icon: Icons.folder_special_outlined,
      width: 680,
      actions: [
        AppButton(label: 'Close', onPressed: () => Navigator.of(context).pop()),
        AppButton(
          label: 'New category',
          icon: Icons.add_rounded,
          variant: AppButtonVariant.primary,
          onPressed: _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  await showCategoryEditorDialog(context);
                  if (mounted) setState(() => _busy = false);
                },
        ),
      ],
      child: SizedBox(
        height: 360,
        child: names.isEmpty
            ? EmptyState(
                icon: Icons.folder_off_outlined,
                title: 'No categories yet',
                message: 'Create categories such as “Movies” or “Linux ISOs” to group torrents and route downloads.',
                action: AppButton(
                  label: 'Create the first category',
                  icon: Icons.add_rounded,
                  variant: AppButtonVariant.primary,
                  onPressed: () => showCategoryEditorDialog(context),
                ),
              )
            : ListView.separated(
                itemCount: names.length,
                separatorBuilder: (_, _) => Divider(height: 1, color: context.palette.border),
                itemBuilder: (context, index) {
                  final name = names[index];
                  final cat = categories[name]!;
                  final count = torrents.where((t) => t.category == name || t.category.startsWith('$name/')).length;
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(color: context.colors.primary.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
                          child: Icon(Icons.folder_rounded, size: 17, color: context.colors.primary),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(children: [
                                Flexible(child: Text(name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600))),
                                const SizedBox(width: 8),
                                Pill('$count torrent${count == 1 ? '' : 's'}', dense: true),
                              ]),
                              const SizedBox(height: 2),
                              Text(cat.savePath.isEmpty ? 'No save path set' : cat.savePath, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: context.palette.muted, fontFamily: 'Menlo')),
                            ],
                          ),
                        ),
                        AppIconButton(icon: Icons.edit_outlined, tooltip: 'Edit category', onPressed: () => showCategoryEditorDialog(context, existing: name)),
                        AppIconButton(icon: Icons.delete_outline_rounded, tooltip: 'Remove category', onPressed: () => _delete(name), color: context.palette.danger),
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }
}

Future<void> showTagsManagerDialog(BuildContext context) {
  return showDialog<void>(context: context, builder: (_) => const _TagsManagerDialog());
}

class _TagsManagerDialog extends ConsumerStatefulWidget {
  const _TagsManagerDialog();

  @override
  ConsumerState<_TagsManagerDialog> createState() => _TagsManagerDialogState();
}

class _TagsManagerDialogState extends ConsumerState<_TagsManagerDialog> {
  final _newTag = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _newTag.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final tags = _newTag.text.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList();
    if (tags.isEmpty) return;
    try {
      await ref.read(sessionProvider.notifier).mutate((c) => c.createTags(tags));
      _newTag.clear();
      setState(() => _error = null);
    } catch (e) {
      setState(() => _error = describeError(e));
    }
  }

  Future<void> _delete(String tag) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Delete tag?',
      message: '“$tag” will be removed from every torrent that uses it.',
      confirmLabel: 'Delete tag',
      destructive: true,
    );
    if (!ok) return;
    try {
      await ref.read(sessionProvider.notifier).mutate((c) => c.deleteTags([tag]));
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tags = ref.watch(sessionProvider.select((s) => s.sync.tags));
    final torrents = ref.watch(sessionProvider.select((s) => s.sync.torrents.values));
    final sorted = [...tags]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return AppDialog(
      title: 'Tags',
      subtitle: 'Tags are shared labels you can attach to any number of torrents.',
      icon: Icons.sell_outlined,
      width: 560,
      actions: [AppButton(label: 'Close', onPressed: () => Navigator.of(context).pop())],
      child: SizedBox(
        height: 380,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _newTag,
                    decoration: const InputDecoration(labelText: 'New tag(s)', hintText: 'Comma-separated, e.g. linux, iso', prefixIcon: Icon(Icons.add_rounded, size: 18)),
                    onSubmitted: (_) => _add(),
                  ),
                ),
                const SizedBox(width: 8),
                AppButton(label: 'Add', variant: AppButtonVariant.primary, onPressed: _add),
              ],
            ),
            if (_error != null) ...[const SizedBox(height: 8), InlineError(message: _error!)],
            const SizedBox(height: 12),
            Expanded(
              child: sorted.isEmpty
                  ? EmptyState(icon: Icons.sell_outlined, title: 'No tags yet', message: 'Add tags above, then assign them from a torrent’s context menu.')
                  : ListView.separated(
                      itemCount: sorted.length,
                      separatorBuilder: (_, _) => Divider(height: 1, color: context.palette.border),
                      itemBuilder: (context, index) {
                        final tag = sorted[index];
                        final count = torrents.where((t) => t.tags.contains(tag)).length;
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 7),
                          child: Row(
                            children: [
                              Icon(Icons.sell_outlined, size: 16, color: context.colors.primary),
                              const SizedBox(width: 9),
                              Expanded(child: Text(tag, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500))),
                              Pill('$count torrent${count == 1 ? '' : 's'}', dense: true),
                              const SizedBox(width: 6),
                              AppIconButton(icon: Icons.delete_outline_rounded, tooltip: 'Delete tag', color: context.palette.danger, onPressed: () => _delete(tag)),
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

Future<Set<String>?> showSetTagsDialog(BuildContext context, {required List<String> allTags, required Set<String> initialTags}) {
  return showDialog<Set<String>>(context: context, builder: (_) => _SetTagsDialog(allTags: allTags, initialTags: initialTags));
}

class _SetTagsDialog extends StatefulWidget {
  const _SetTagsDialog({required this.allTags, required this.initialTags});
  final List<String> allTags;
  final Set<String> initialTags;

  @override
  State<_SetTagsDialog> createState() => _SetTagsDialogState();
}

class _SetTagsDialogState extends State<_SetTagsDialog> {
  late Set<String> _selected;
  late List<String> _available;
  final _newTag = TextEditingController();

  @override
  void initState() {
    super.initState();
    _selected = {...widget.initialTags};
    _available = [...widget.allTags, ...widget.initialTags.where((t) => !widget.allTags.contains(t))]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  @override
  void dispose() {
    _newTag.dispose();
    super.dispose();
  }

  void _addNew() {
    final tags = _newTag.text.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (tags.isEmpty) return;
    setState(() {
      for (final tag in tags) {
        if (!_available.contains(tag)) _available.add(tag);
        _selected.add(tag);
      }
      _available.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      _newTag.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AppDialog(
      title: 'Set tags',
      subtitle: 'Selected tags replace the tags currently assigned to the chosen torrent(s).',
      icon: Icons.sell_outlined,
      width: 480,
      actions: [
        AppButton(label: 'Cancel', onPressed: () => Navigator.of(context).pop()),
        AppButton(label: 'Apply tags', variant: AppButtonVariant.primary, onPressed: () => Navigator.of(context).pop(_selected)),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240),
            child: SingleChildScrollView(
              child: _available.isEmpty
                  ? Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Text('No tags exist yet. Add one below.', style: TextStyle(fontSize: 12.5, color: palette.muted)))
                  : Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _available.map((tag) {
                        final selected = _selected.contains(tag);
                        return AppInkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: () => setState(() => selected ? _selected.remove(tag) : _selected.add(tag)),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: selected ? context.colors.primary.withValues(alpha: 0.16) : palette.panelAlt,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: selected ? context.colors.primary.withValues(alpha: 0.5) : palette.border),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(selected ? Icons.check_circle_rounded : Icons.circle_outlined, size: 14, color: selected ? context.colors.primary : palette.muted),
                                const SizedBox(width: 5),
                                Text(tag, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: selected ? context.colors.primary : context.colors.onSurface)),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _newTag,
                  decoration: const InputDecoration(labelText: 'Add new tag', hintText: 'Type a tag and press Enter', prefixIcon: Icon(Icons.add_rounded, size: 18)),
                  onSubmitted: (_) => _addNew(),
                ),
              ),
              const SizedBox(width: 8),
              AppButton(label: 'Add', onPressed: _addNew),
            ],
          ),
        ],
      ),
    );
  }
}

class TorrentLimitsInput {
  const TorrentLimitsInput({required this.downloadBytes, required this.uploadBytes});
  final int downloadBytes;
  final int uploadBytes;
}

Future<TorrentLimitsInput?> showTorrentLimitsDialog(BuildContext context, {required int currentDown, required int currentUp, int count = 1}) {
  return showDialog<TorrentLimitsInput>(context: context, builder: (_) => _TorrentLimitsDialog(currentDown: currentDown, currentUp: currentUp, count: count));
}

class _TorrentLimitsDialog extends StatefulWidget {
  const _TorrentLimitsDialog({required this.currentDown, required this.currentUp, required this.count});
  final int currentDown;
  final int currentUp;
  final int count;

  @override
  State<_TorrentLimitsDialog> createState() => _TorrentLimitsDialogState();
}

class _TorrentLimitsDialogState extends State<_TorrentLimitsDialog> {
  late final TextEditingController _down = TextEditingController(text: widget.currentDown > 0 ? _kib(widget.currentDown) : '');
  late final TextEditingController _up = TextEditingController(text: widget.currentUp > 0 ? _kib(widget.currentUp) : '');
  String? _error;

  static String _kib(int bytes) {
    final kib = bytes / 1024;
    return kib == kib.roundToDouble() ? kib.round().toString() : kib.toStringAsFixed(1);
  }

  @override
  void dispose() {
    _down.dispose();
    _up.dispose();
    super.dispose();
  }

  int? _parse(String s) {
    final t = s.trim();
    if (t.isEmpty) return 0;
    final v = double.tryParse(t);
    if (v == null || v < 0) return null;
    return (v * 1024).round();
  }

  void _submit() {
    final d = _parse(_down.text);
    final u = _parse(_up.text);
    if (d == null || u == null) {
      setState(() => _error = 'Enter a positive number, or leave empty for unlimited.');
      return;
    }
    Navigator.of(context).pop(TorrentLimitsInput(downloadBytes: d, uploadBytes: u));
  }

  @override
  Widget build(BuildContext context) {
    return AppDialog(
      title: 'Torrent speed limits',
      subtitle: widget.count == 1 ? 'Per-torrent limits override the global limits for this torrent.' : 'Limits apply to the ${widget.count} selected torrents.',
      icon: Icons.speed_rounded,
      width: 470,
      actions: [
        AppButton(label: 'Cancel', onPressed: () => Navigator.of(context).pop()),
        AppButton(label: 'Apply limits', variant: AppButtonVariant.primary, onPressed: _submit),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(child: TextField(controller: _down, autofocus: true, decoration: const InputDecoration(labelText: 'Download (KiB/s)', hintText: 'Unlimited', prefixIcon: Icon(Icons.south_rounded, size: 17)), onSubmitted: (_) => _submit())),
              const SizedBox(width: 12),
              Expanded(child: TextField(controller: _up, decoration: const InputDecoration(labelText: 'Upload (KiB/s)', hintText: 'Unlimited', prefixIcon: Icon(Icons.north_rounded, size: 17)), onSubmitted: (_) => _submit())),
            ],
          ),
          const SizedBox(height: 10),
          Text('Leave a field empty for unlimited (0).', style: TextStyle(fontSize: 11.5, color: context.palette.muted)),
          if (_error != null) ...[const SizedBox(height: 10), InlineError(message: _error!)],
        ],
      ),
    );
  }
}

class ShareLimitsInput {
  const ShareLimitsInput({required this.ratioLimit, required this.seedingTimeLimit, required this.inactiveSeedingTimeLimit, required this.action, required this.mode});
  final double ratioLimit;
  final int seedingTimeLimit;
  final int inactiveSeedingTimeLimit;
  final String action;
  final String mode;
}

Future<ShareLimitsInput?> showShareLimitsDialog(BuildContext context, {required Torrent first, required bool supportsAction, required bool supportsMode, int count = 1}) {
  return showDialog<ShareLimitsInput>(
    context: context,
    builder: (_) => _ShareLimitsDialog(first: first, supportsAction: supportsAction, supportsMode: supportsMode, count: count),
  );
}

class _ShareLimitsDialog extends StatefulWidget {
  const _ShareLimitsDialog({required this.first, required this.supportsAction, required this.supportsMode, required this.count});
  final Torrent first;
  final bool supportsAction;
  final bool supportsMode;
  final int count;

  @override
  State<_ShareLimitsDialog> createState() => _ShareLimitsDialogState();
}

class _ShareLimitsDialogState extends State<_ShareLimitsDialog> {
  late final TextEditingController _ratio = TextEditingController(text: widget.first.ratioLimit.toStringAsFixed(widget.first.ratioLimit == widget.first.ratioLimit.roundToDouble() ? 0 : 2));
  late final TextEditingController _seedTime = TextEditingController(text: widget.first.seedingTimeLimit.toString());
  late final TextEditingController _inactiveTime = TextEditingController(text: widget.first.inactiveSeedingTimeLimit.toString());
  late String _action = _shareLimitActions.contains(widget.first.shareLimitAction) ? widget.first.shareLimitAction : 'Default';
  String _mode = 'Default';
  String? _error;

  @override
  void dispose() {
    _ratio.dispose();
    _seedTime.dispose();
    _inactiveTime.dispose();
    super.dispose();
  }

  void _submit() {
    final ratio = double.tryParse(_ratio.text.trim());
    final seed = int.tryParse(_seedTime.text.trim());
    final inactive = int.tryParse(_inactiveTime.text.trim());
    if (ratio == null || seed == null || inactive == null) {
      setState(() => _error = 'Share limits must be numeric. Use -2 to inherit and -1 for unlimited.');
      return;
    }
    Navigator.of(context).pop(ShareLimitsInput(ratioLimit: ratio, seedingTimeLimit: seed, inactiveSeedingTimeLimit: inactive, action: _action, mode: _mode));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AppDialog(
      title: 'Share limits',
      subtitle: widget.count == 1 ? 'Control when this torrent stops seeding.' : 'Control when these ${widget.count} torrents stop seeding.',
      icon: Icons.timelapse_rounded,
      width: 520,
      actions: [
        AppButton(label: 'Cancel', onPressed: () => Navigator.of(context).pop()),
        AppButton(label: 'Apply limits', variant: AppButtonVariant.primary, onPressed: _submit),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(child: TextField(controller: _ratio, autofocus: true, decoration: const InputDecoration(labelText: 'Ratio limit', helperText: '-2 default · -1 unlimited'))),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: _seedTime, decoration: const InputDecoration(labelText: 'Seeding time (min)', helperText: '-2 default · -1 unlimited'))),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: _inactiveTime, decoration: const InputDecoration(labelText: 'Inactive time (min)', helperText: '-2 default · -1 unlimited'))),
            ],
          ),
          if (widget.supportsAction || widget.supportsMode) ...[
            const SizedBox(height: 16),
            if (widget.supportsAction)
              AppSelect<String>(
                label: 'When a limit is reached',
                value: _action,
                items: _shareLimitActions.map((e) => (value: e, label: _shareActionLabel(e))).toList(),
                onChanged: (v) => setState(() => _action = v ?? 'Default'),
              ),
            if (widget.supportsAction && widget.supportsMode) const SizedBox(height: 10),
            if (widget.supportsMode)
              AppSelect<String>(
                label: 'Limit combination',
                value: _mode,
                items: _shareLimitModes.map((e) => (value: e, label: _shareModeLabel(e))).toList(),
                onChanged: (v) => setState(() => _mode = v ?? 'Default'),
              ),
          ] else ...[
            const SizedBox(height: 10),
            Text('“When reached” actions require Web API 2.12+; limit combination modes require 2.15.3+.', style: TextStyle(fontSize: 11.5, color: palette.muted)),
          ],
          if (_error != null) ...[const SizedBox(height: 10), InlineError(message: _error!)],
        ],
      ),
    );
  }
}
