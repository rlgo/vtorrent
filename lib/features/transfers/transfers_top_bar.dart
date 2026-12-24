import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  const TransfersHeaderSearch({super.key, this.focusNode});

  final FocusNode? focusNode;

  @override
  ConsumerState<TransfersHeaderSearch> createState() => _TransfersHeaderSearchState();
}

class _TransfersHeaderSearchState extends ConsumerState<TransfersHeaderSearch> {
  late final TextEditingController _search;
  late final FocusNode _focus;
  late final bool _ownsFocus;

  @override
  void initState() {
    super.initState();
    _search = TextEditingController(text: ref.read(transfersUiProvider).query);
    _ownsFocus = widget.focusNode == null;
    _focus = widget.focusNode ?? FocusNode(debugLabel: 'transfers-search');
  }

  @override
  void dispose() {
    if (_ownsFocus) _focus.dispose();
    _search.dispose();
    super.dispose();
  }

  void _syncSearch(String value) {
    if (value == _search.text) return;
    _search.value = TextEditingValue(text: value, selection: TextSelection.collapsed(offset: value.length));
  }

  void _clearSearch() {
    _search.clear();
    ref.read(transfersUiProvider.notifier).setQuery('');
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    ref.listen<String>(transfersUiProvider.select((s) => s.query), (_, next) {
      if (_search.text == next) return;
      setState(() => _syncSearch(next));
    });
    return SizedBox(
      width: 200,
      height: 30,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
            _focus.unfocus();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: TextField(
        key: const ValueKey('top-bar-search'),
        controller: _search,
        focusNode: _focus,
        onChanged: (value) {
          ref.read(transfersUiProvider.notifier).setQuery(value);
          setState(() {});
        },
        style: const TextStyle(fontSize: 12.5),
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search_rounded, size: 16),
          prefixIconConstraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          suffixIconConstraints: const BoxConstraints(maxWidth: 28, maxHeight: 26),
          hint: _SearchHint(
            key: const ValueKey('top-bar-search-hint'),
            color: palette.muted.withValues(alpha: 0.8),
            keycapColor: palette.muted,
            borderColor: palette.border,
            isDark: context.isDark,
          ),
          suffixIcon: _search.text.isEmpty
              ? null
              : Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Tooltip(
                    message: 'Clear search',
                    waitDuration: const Duration(milliseconds: 500),
                    child: SizedBox(
                      key: const ValueKey('top-bar-search-clear'),
                      width: 22,
                      height: 22,
                      child: Material(
                        color: Colors.transparent,
                        borderRadius: BorderRadius.circular(6),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: _clearSearch,
                          borderRadius: BorderRadius.circular(6),
                          hoverColor: AppOverlays.hover(context),
                          splashColor: AppOverlays.pressed(context),
                          highlightColor: AppOverlays.pressed(context),
                          focusColor: AppOverlays.focus(context),
                          child: Icon(Icons.close_rounded, size: 14, color: palette.muted),
                        ),
                      ),
                    ),
                  ),
                ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        ),
        ),
      ),
    );
  }
}


/// GitHub-style search placeholder with an inline `/` keycap.
class _SearchHint extends StatelessWidget {
  const _SearchHint({
    super.key,
    required this.color,
    required this.keycapColor,
    required this.borderColor,
    required this.isDark,
  });

  final Color color;
  final Color keycapColor;
  final Color borderColor;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(
        style: TextStyle(fontSize: 12.5, color: color),
        children: [
          const TextSpan(text: 'Type '),
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: _SlashKeycap(
              key: const ValueKey('top-bar-search-keycap'),
              color: keycapColor,
              borderColor: borderColor,
              isDark: isDark,
            ),
          ),
          const TextSpan(text: ' to search'),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.clip,
    );
  }
}

/// Compact keycap badge with a monospace slash glyph (no rotation).
class _SlashKeycap extends StatelessWidget {
  const _SlashKeycap({
    super.key,
    required this.color,
    required this.borderColor,
    required this.isDark,
  });

  final Color color;
  final Color borderColor;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 16,
      height: 16,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: borderColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.08),
            offset: const Offset(0, 1),
            blurRadius: 0,
          ),
        ],
      ),
      child: Text(
        '/',
        style: TextStyle(
          fontFamily: 'Menlo',
          fontFamilyFallback: const ['Courier New', 'monospace'],
          fontStyle: FontStyle.italic,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          height: 1,
          color: color,
        ),
      ),
    );
  }
}
