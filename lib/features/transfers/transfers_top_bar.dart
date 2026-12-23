import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../state/app_providers.dart';
import '../../widgets/common.dart';
import 'transfers_actions.dart';

/// Left-aligned transfer action buttons rendered in the main top bar.
class TransfersHeaderButtons extends ConsumerWidget {
  const TransfersHeaderButtons({super.key});

  void _toggleSidebar(WidgetRef ref) {
    final collapsed = ref.read(settingsProvider).filterSidebarCollapsed;
    ref.read(settingsProvider.notifier).patch((s) => s.copyWith(filterSidebarCollapsed: !collapsed));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final colors = context.colors;
    final session = ref.watch(sessionProvider);
    final settings = ref.watch(settingsProvider);
    final ui = ref.watch(transfersUiProvider);
    final selected = session.selected;
    final hasSelection = selected.isNotEmpty;
    final selectedVisible = session.selectedTorrents;
    final anyStopped = selectedVisible.any((t) => t.isStopped);
    final anyRunning = selectedVisible.any((t) => !t.isStopped);
    final collapsed = settings.filterSidebarCollapsed;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            AppIconButton(
              key: const ValueKey('toolbar-filters-toggle'),
              compact: true,
              icon: Icons.view_sidebar_outlined,
              tooltip: collapsed ? 'Show filters' : 'Hide filters',
              active: !collapsed,
              onPressed: () => _toggleSidebar(ref),
            ),
            if (ui.activeFilterCount > 0)
              Positioned(
                right: 3,
                top: 3,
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
        if (ui.hasActiveFilter) ...[
          const SizedBox(width: 2),
          AppIconButton(
            key: const ValueKey('toolbar-clear-filters'),
            compact: true,
            icon: Icons.filter_alt_off_outlined,
            tooltip: 'Clear filters',
            color: colors.primary,
            onPressed: () => ref.read(transfersUiProvider.notifier).clearFilters(),
          ),
        ],
        const SizedBox(width: 8),
        ToolbarButton(
          key: const ValueKey('toolbar-add'),
          label: 'Add torrent',
          icon: Icons.add_rounded,
          variant: ToolbarButtonVariant.primary,
          onPressed: () => openAddTorrentDialog(context, ref),
        ),
        const SizedBox(width: 4),
        ToolbarButton(
          key: const ValueKey('toolbar-start'),
          label: 'Start',
          icon: Icons.play_arrow_rounded,
          onPressed: hasSelection && anyStopped ? () => handleTransferAction(context, ref, 'start', selected.toList()) : null,
          tooltip: 'Start selected torrents',
        ),
        const SizedBox(width: 2),
        ToolbarButton(
          key: const ValueKey('toolbar-stop'),
          label: 'Stop',
          icon: Icons.stop_rounded,
          onPressed: hasSelection && anyRunning ? () => handleTransferAction(context, ref, 'stop', selected.toList()) : null,
          tooltip: 'Stop selected torrents',
        ),
        const SizedBox(width: 2),
        ToolbarButton(
          key: const ValueKey('toolbar-remove'),
          label: 'Remove',
          icon: Icons.delete_outline_rounded,
          onPressed: hasSelection ? () => handleTransferAction(context, ref, 'delete', selected.toList()) : null,
          tooltip: 'Remove selected torrents',
        ),
      ],
    );
  }
}

/// Transfer search field positioned at the far right of the main top bar.
class TransfersHeaderSearch extends ConsumerStatefulWidget {
  const TransfersHeaderSearch({super.key});

  @override
  ConsumerState<TransfersHeaderSearch> createState() => _TransfersHeaderSearchState();
}

class _TransfersHeaderSearchState extends ConsumerState<TransfersHeaderSearch> {
  late final TextEditingController _search;

  @override
  void initState() {
    super.initState();
    _search = TextEditingController(text: ref.read(transfersUiProvider).query);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _syncSearch(String value) {
    if (value == _search.text) return;
    _search.value = TextEditingValue(text: value, selection: TextSelection.collapsed(offset: value.length));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String>(transfersUiProvider.select((s) => s.query), (_, next) => _syncSearch(next));
    return SizedBox(
      width: 200,
      height: 30,
      child: TextField(
        key: const ValueKey('top-bar-search'),
        controller: _search,
        onChanged: (value) => ref.read(transfersUiProvider.notifier).setQuery(value),
        style: const TextStyle(fontSize: 12.5),
        decoration: InputDecoration(
          hintText: 'Search torrents…',
          prefixIcon: const Icon(Icons.search_rounded, size: 16),
          prefixIconConstraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          suffixIcon: _search.text.isEmpty
              ? null
              : AppIconButton(
                  compact: true,
                  icon: Icons.close_rounded,
                  tooltip: 'Clear search',
                  onPressed: () {
                    _search.clear();
                    ref.read(transfersUiProvider.notifier).setQuery('');
                  },
                ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        ),
      ),
    );
  }
}
