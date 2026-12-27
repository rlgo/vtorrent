import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme.dart';
import 'app_icons.dart';

/// Column definition for [AppDataTable].
///
/// A column is either fixed-width ([width] given, never flexing) or flexible
/// (no width, [flex] > 0, [minWidth] lower bound). When the table has spare
/// width, flexible columns share it; when available width is below the sum of
/// fixed widths plus flexible minimums, the table scrolls horizontally.
class AppTableColumn<T> {
  const AppTableColumn({
    required this.id,
    required this.label,
    this.width,
    this.minWidth = 48,
    this.flex = 0,
    this.numeric = false,
    this.sortable = true,
    this.resizable = true,
    this.horizontalPadding = 10,
    this.tooltip,
    required this.sortValue,
    required this.cell,
  }) : assert(width != null || flex > 0, 'A flexible column needs flex > 0');

  final String id;
  final String label;
  final double? width;
  final double minWidth;
  final int flex;
  final bool numeric;
  final bool sortable;
  final bool resizable;
  final double horizontalPadding;
  final String? tooltip;
  final Comparable<dynamic> Function(T item) sortValue;
  final Widget Function(BuildContext context, T item) cell;

  bool get flexible => width == null;

  Alignment get alignment =>
      numeric ? Alignment.centerRight : Alignment.centerLeft;
}

/// Resolves a saved column order against the current default ids. Unknown ids
/// are dropped and newly added columns are appended in their default order.
List<String> resolveColumnOrder(List<String> defaults, List<String>? saved) {
  final result = <String>[];
  if (saved != null) {
    for (final id in saved) {
      if (defaults.contains(id) && !result.contains(id)) result.add(id);
    }
  }
  for (final id in defaults) {
    if (!result.contains(id)) result.add(id);
  }
  return result;
}

String effectiveTableSortId<T>(List<AppTableColumn<T>> columns, String sortId) {
  if (columns.any((c) => c.id == sortId && c.sortable)) return sortId;
  return columns.where((c) => c.sortable).firstOrNull?.id ?? '';
}

/// Sorts [items] in place using the column matching [sortId], falling back to
/// the first sortable column. Equal values keep their original order.
void sortAppTableItems<T>(
  List<T> items,
  List<AppTableColumn<T>> columns,
  String sortId,
  bool ascending,
) {
  if (items.isEmpty || columns.isEmpty) return;
  var column = columns.where((c) => c.id == sortId && c.sortable).firstOrNull;
  column ??= columns.where((c) => c.sortable).firstOrNull;
  if (column == null) return;

  final indexed = items.asMap().entries.toList();
  indexed.sort((a, b) {
    final result = column!
        .sortValue(a.value)
        .compareTo(column.sortValue(b.value));
    if (result != 0) return ascending ? result : -result;
    return a.key.compareTo(b.key);
  });
  items
    ..clear()
    ..addAll(indexed.map((e) => e.value));
}

/// An entry in an [AppDataTable] right-click context menu. Using lightweight
/// closures instead of a modal route lets a menu be replaced in place when the
/// user right-clicks another row while one is already open.
sealed class AppContextMenuEntry {
  const AppContextMenuEntry();
}

class AppContextMenuItem extends AppContextMenuEntry {
  const AppContextMenuItem({
    required this.label,
    this.icon,
    this.checked,
    this.onSelected,
    this.enabled = true,
    this.danger = false,
    this.shortcut,
  });

  final String label;
  final IconData? icon;

  /// When non-null the item renders as a checkbox entry with this state.
  final bool? checked;
  final VoidCallback? onSelected;
  final bool enabled;
  final bool danger;
  final String? shortcut;
}

class AppContextMenuDivider extends AppContextMenuEntry {
  const AppContextMenuDivider();
}

/// Tracks the currently open [AppDataTable] context menu so global shortcuts
/// (such as Esc to close the details drawer) can dismiss the menu first.
class AppContextMenuRegistry {
  static Object? _owner;
  static VoidCallback? _dismisser;

  static bool get isOpen => _dismisser != null;

  static void register(Object owner, VoidCallback dismiss) {
    if (_owner != null && !identical(_owner, owner)) _dismisser?.call();
    _owner = owner;
    _dismisser = dismiss;
  }

  static void unregister(Object owner) {
    if (identical(_owner, owner)) {
      _owner = null;
      _dismisser = null;
    }
  }

  static void dismiss() {
    _dismisser?.call();
  }
}

/// Immutable selection state shared by the transfer table and the details
/// tables: a set of selected row keys, the focused row and the anchor used for
/// shift-range selection.
@immutable
class TableSelection {
  const TableSelection({
    this.selected = const {},
    this.focusedKey,
    this.anchorKey,
  });

  static const empty = TableSelection();

  final Set<String> selected;
  final String? focusedKey;
  final String? anchorKey;

  TableSelection selectOnly(String key) => TableSelection(
    selected: Set.unmodifiable({key}),
    focusedKey: key,
    anchorKey: key,
  );

  TableSelection toggle(String key) {
    final next = Set<String>.from(selected);
    if (!next.remove(key)) next.add(key);
    return TableSelection(
      selected: Set.unmodifiable(next),
      focusedKey: key,
      anchorKey: key,
    );
  }

  TableSelection extendTo(String key, List<String> orderedKeys) {
    final anchor = (anchorKey != null && orderedKeys.contains(anchorKey))
        ? anchorKey!
        : ((focusedKey != null && orderedKeys.contains(focusedKey))
              ? focusedKey!
              : key);
    final a = orderedKeys.indexOf(anchor);
    final b = orderedKeys.indexOf(key);
    if (a < 0 || b < 0) return selectOnly(key);
    final lo = math.min(a, b);
    final hi = math.max(a, b);
    return TableSelection(
      selected: Set.unmodifiable(orderedKeys.sublist(lo, hi + 1).toSet()),
      focusedKey: key,
      anchorKey: anchor,
    );
  }

  /// Moves focus by [delta] rows in [orderedKeys].
  ///
  /// Without [extend] the destination becomes the only selected row. With
  /// [extend] the selection becomes the range from the anchor to the new
  /// focused row (Shift+Up/Down, Home/End, PageUp/PageDown).
  TableSelection navigate(
    List<String> orderedKeys,
    int delta, {
    required bool extend,
  }) {
    if (orderedKeys.isEmpty) return empty;
    final current = focusedKey == null ? -1 : orderedKeys.indexOf(focusedKey!);
    int target;
    if (current < 0) {
      target = delta >= 0 ? 0 : orderedKeys.length - 1;
    } else {
      target = (current + delta).clamp(0, orderedKeys.length - 1);
    }
    final targetKey = orderedKeys[target];
    if (extend) {
      final anchor = (anchorKey != null && orderedKeys.contains(anchorKey))
          ? anchorKey!
          : ((focusedKey != null && orderedKeys.contains(focusedKey))
                ? focusedKey!
                : targetKey);
      final a = orderedKeys.indexOf(anchor);
      if (a < 0) return selectOnly(targetKey);
      final lo = math.min(a, target);
      final hi = math.max(a, target);
      return TableSelection(
        selected: Set.unmodifiable(orderedKeys.sublist(lo, hi + 1).toSet()),
        focusedKey: targetKey,
        anchorKey: anchor,
      );
    }
    return selectOnly(targetKey);
  }

  TableSelection selectAll(List<String> orderedKeys) {
    if (orderedKeys.isEmpty) return empty;
    final focus = (focusedKey != null && orderedKeys.contains(focusedKey))
        ? focusedKey
        : orderedKeys.first;
    final anchor = (anchorKey != null && orderedKeys.contains(anchorKey))
        ? anchorKey
        : focus;
    return TableSelection(
      selected: Set.unmodifiable(orderedKeys.toSet()),
      focusedKey: focus,
      anchorKey: anchor,
    );
  }

  TableSelection prune(Iterable<String> validKeys) {
    final valid = validKeys.toSet();
    final nextSelected = selected.where(valid.contains).toSet();
    final nextFocus = focusedKey != null && valid.contains(focusedKey)
        ? focusedKey
        : null;
    final nextAnchor = anchorKey != null && valid.contains(anchorKey)
        ? anchorKey
        : nextFocus;
    return TableSelection(
      selected: Set.unmodifiable(nextSelected),
      focusedKey: nextFocus,
      anchorKey: nextAnchor,
    );
  }
}

/// Shared data table used by the transfer list and the torrent-details
/// Trackers / Peers tabs.
///
/// Features: sticky header, virtualised rows, sortable headers, resizable
/// columns, drag-to-reorder columns, zebra/hover rows, left-accent focus marker,
/// multi-selection highlighting without checkboxes, arrow-key navigation with
/// auto-scroll and a right-click context-menu hook.
class AppDataTable<T> extends StatefulWidget {
  const AppDataTable({
    super.key,
    required this.tableId,
    required this.rows,
    required this.columns,
    required this.rowKey,
    this.selectedKeys = const {},
    this.focusedKey,
    required this.sortId,
    required this.sortAscending,
    required this.onSort,
    this.onRowTap,
    this.onRowDoubleTap,
    this.onNavigate,
    this.onActivate,
    this.onSelectAll,
    this.rowContextMenuBuilder,
    this.headerContextMenuBuilder,
    this.emptyContextMenuBuilder,
    this.onColumnResize,
    this.onColumnResizeEnd,
    this.onReorder,
    this.widths = const {},
    this.alternateRows = true,
    this.rowHeight = 36,
    this.empty,
  });

  static const double headerHeight = 32;

  final String tableId;
  final List<T> rows;
  final List<AppTableColumn<T>> columns;
  final String Function(T item) rowKey;
  final Set<String> selectedKeys;
  final String? focusedKey;
  final String sortId;
  final bool sortAscending;
  final ValueChanged<String> onSort;
  final void Function(String key, {required bool toggle, required bool range})?
  onRowTap;
  final void Function(String key)? onRowDoubleTap;
  final void Function(int delta, {required bool extend})? onNavigate;
  final VoidCallback? onActivate;
  final VoidCallback? onSelectAll;
  final List<AppContextMenuEntry> Function(String key)? rowContextMenuBuilder;
  final List<AppContextMenuEntry> Function(String columnId)?
  headerContextMenuBuilder;
  final List<AppContextMenuEntry> Function()? emptyContextMenuBuilder;
  final void Function(String id, double newWidth)? onColumnResize;
  final VoidCallback? onColumnResizeEnd;
  final void Function(String fromId, String targetId, bool insertAfter)?
  onReorder;
  final Map<String, double> widths;
  final bool alternateRows;
  final double rowHeight;
  final Widget? empty;

  @override
  State<AppDataTable<T>> createState() => _AppDataTableState<T>();
}

class _AppDataTableState<T> extends State<AppDataTable<T>> {
  final _horizontal = ScrollController();
  final _vertical = ScrollController();
  final _focusNode = FocusNode(debugLabel: 'AppDataTable');
  final _headerRowKey = GlobalKey();

  List<AppTableColumn<T>> _buildColumns = const [];
  List<double> _buildWidths = const [];

  String? _draggingColumnId;
  String? _dragTargetId;
  bool _dragInsertAfter = false;

  String? _menuKey;
  List<AppContextMenuEntry>? _menuEntries;
  Offset _menuAnchor = Offset.zero;
  OverlayEntry? _menuEntry;
  int? _headerSortPointer;
  Offset? _headerSortDownPosition;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(covariant AppDataTable<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.focusedKey != oldWidget.focusedKey &&
        widget.focusedKey != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _ensureFocusedVisible(),
      );
    }
    if (_menuKey != null &&
        _menuKey != 'empty' &&
        !_menuKey!.startsWith('header:') &&
        !widget.rows.any((row) => widget.rowKey(row) == _menuKey)) {
      _menuKey = null;
      _menuEntries = null;
      AppContextMenuRegistry.unregister(this);
      final entry = _menuEntry;
      _menuEntry = null;
      if (entry != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          entry.remove();
          entry.dispose();
        });
      }
    }
  }

  @override
  void dispose() {
    AppContextMenuRegistry.unregister(this);
    final entry = _menuEntry;
    _menuEntry = null;
    entry?.remove();
    entry?.dispose();
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    _horizontal.dispose();
    _vertical.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  void _ensureFocusedVisible() {
    if (!mounted || !_vertical.hasClients || widget.focusedKey == null) return;
    final index = widget.rows.indexWhere(
      (item) => widget.rowKey(item) == widget.focusedKey,
    );
    if (index < 0) return;
    final position = _vertical.position;
    final top = index * widget.rowHeight;
    final bottom = top + widget.rowHeight;
    final viewTop = position.pixels;
    final viewBottom = viewTop + position.viewportDimension;
    if (top < viewTop) {
      _vertical.jumpTo(
        top
            .clamp(position.minScrollExtent, position.maxScrollExtent)
            .toDouble(),
      );
    } else if (bottom > viewBottom) {
      _vertical.jumpTo(
        (bottom - position.viewportDimension)
            .clamp(position.minScrollExtent, position.maxScrollExtent)
            .toDouble(),
      );
    }
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent)
      return KeyEventResult.ignored;
    if (_menuEntries != null && event.logicalKey == LogicalKeyboardKey.escape) {
      _closeContextMenu();
      return KeyEventResult.handled;
    }

    final keyboard = HardwareKeyboard.instance;
    final meta = keyboard.isMetaPressed || keyboard.isControlPressed;
    final shift = keyboard.isShiftPressed;

    if (event.logicalKey == LogicalKeyboardKey.keyA &&
        meta &&
        widget.onSelectAll != null) {
      widget.onSelectAll!();
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter) &&
        widget.onActivate != null &&
        widget.focusedKey != null) {
      widget.onActivate!();
      return KeyEventResult.handled;
    }
    if (widget.onNavigate == null) return KeyEventResult.ignored;

    final page = math.max(
      1,
      ((_vertical.hasClients
                  ? _vertical.position.viewportDimension
                  : widget.rowHeight * 10) /
              widget.rowHeight)
          .floor(),
    );
    int? delta;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      delta = 1;
    } else if (key == LogicalKeyboardKey.arrowUp) {
      delta = -1;
    } else if (key == LogicalKeyboardKey.pageDown) {
      delta = page;
    } else if (key == LogicalKeyboardKey.pageUp) {
      delta = -page;
    } else if (key == LogicalKeyboardKey.home) {
      delta = -widget.rows.length;
    } else if (key == LogicalKeyboardKey.end) {
      delta = widget.rows.length;
    }
    if (delta == null) return KeyEventResult.ignored;
    widget.onNavigate!(delta, extend: shift);
    return KeyEventResult.handled;
  }

  // ---------------------------------------------------------------------------
  // Column drag-to-reorder (header labels)
  // ---------------------------------------------------------------------------

  void _startColumnDrag(String id) {
    if (widget.onReorder == null) return;
    setState(() {
      _draggingColumnId = id;
      _dragTargetId = null;
      _dragInsertAfter = false;
    });
  }

  void _updateColumnDrag(DragUpdateDetails details) {
    final dragging = _draggingColumnId;
    if (dragging == null || widget.onReorder == null) return;
    final headerContext = _headerRowKey.currentContext;
    final box = headerContext?.findRenderObject() as RenderBox?;
    if (box == null || _buildColumns.isEmpty) return;
    final local = box.globalToLocal(details.globalPosition);
    var cumulative = 0.0;
    String? targetId;
    var insertAfter = false;
    for (var i = 0; i < _buildColumns.length; i++) {
      final width = _buildWidths[i];
      if (local.dx < cumulative + width || i == _buildColumns.length - 1) {
        targetId = _buildColumns[i].id;
        insertAfter = local.dx > cumulative + width / 2;
        break;
      }
      cumulative += width;
    }
    if (targetId == dragging) {
      targetId = null;
    }
    if (targetId != _dragTargetId || insertAfter != _dragInsertAfter) {
      setState(() {
        _dragTargetId = targetId;
        _dragInsertAfter = insertAfter;
      });
    }
  }

  void _endColumnDrag() {
    final dragging = _draggingColumnId;
    final target = _dragTargetId;
    final after = _dragInsertAfter;
    setState(() {
      _draggingColumnId = null;
      _dragTargetId = null;
      _dragInsertAfter = false;
    });
    if (dragging != null && target != null && target != dragging) {
      widget.onReorder?.call(dragging, target, after);
    }
  }

  void _cancelColumnDrag() {
    setState(() {
      _draggingColumnId = null;
      _dragTargetId = null;
      _dragInsertAfter = false;
    });
  }

  // ---------------------------------------------------------------------------
  // Context menu
  // ---------------------------------------------------------------------------

  void _showContextMenu(
    String key,
    Offset globalPosition,
    List<AppContextMenuEntry> entries,
  ) {
    if (!mounted) return;
    if (entries.isEmpty) {
      if (_menuEntries != null) _closeContextMenu();
      return;
    }
    final overlay = Overlay.of(context, rootOverlay: true);
    _menuKey = key;
    _menuEntries = entries;
    _menuAnchor = globalPosition;
    final existing = _menuEntry;
    if (existing != null && existing.mounted) {
      existing.markNeedsBuild();
    } else {
      final entry = OverlayEntry(builder: _buildOverlayMenu);
      _menuEntry = entry;
      overlay.insert(entry);
    }
    AppContextMenuRegistry.register(this, () {
      if (mounted && _menuEntries != null) _closeContextMenu();
    });
  }

  Widget _buildOverlayMenu(BuildContext overlayContext) {
    final entries = _menuEntries;
    if (entries == null) return const SizedBox.shrink();
    final overlay = Overlay.of(overlayContext, rootOverlay: true);
    final box = overlay.context.findRenderObject() as RenderBox?;
    final anchor = box == null ? _menuAnchor : box.globalToLocal(_menuAnchor);
    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, constraints) {
          return Stack(
            children: [
              Positioned.fill(
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: _onMenuBarrierPointerDown,
                ),
              ),
              _buildContextMenu(context, entries, constraints, anchor),
            ],
          );
        },
      ),
    );
  }

  void _openContextMenu(String key, Offset globalPosition) {
    if (widget.rowContextMenuBuilder == null) return;
    _showContextMenu(key, globalPosition, widget.rowContextMenuBuilder!(key));
  }

  void _openHeaderContextMenu(String columnId, Offset globalPosition) {
    if (widget.headerContextMenuBuilder == null) return;
    _showContextMenu(
      'header:$columnId',
      globalPosition,
      widget.headerContextMenuBuilder!(columnId),
    );
  }

  void _openEmptyContextMenu(Offset globalPosition) {
    if (widget.emptyContextMenuBuilder == null) return;
    _showContextMenu(
      'empty',
      globalPosition,
      widget.emptyContextMenuBuilder!(),
    );
  }

  void _closeContextMenu() {
    _menuKey = null;
    _menuEntries = null;
    AppContextMenuRegistry.unregister(this);
    final entry = _menuEntry;
    _menuEntry = null;
    if (entry != null) {
      entry.remove();
      entry.dispose();
    }
  }

  void _onMenuBarrierPointerDown(PointerDownEvent event) {
    // Secondary clicks pass through to the row beneath, which replaces the
    // open menu with the menu for the newly clicked entry.
    if (event.buttons == kSecondaryMouseButton) return;
    _closeContextMenu();
  }

  Widget _buildContextMenu(
    BuildContext context,
    List<AppContextMenuEntry> entries,
    BoxConstraints constraints,
    Offset anchor,
  ) {
    final palette = context.palette;
    const menuWidth = 248.0;
    var menuHeight = 8.0;
    for (final entry in entries) {
      menuHeight += entry is AppContextMenuDivider ? 9 : 36;
    }
    final maxMenuHeight = math.max(80.0, constraints.maxHeight - 8);
    final visibleHeight = math.min(menuHeight, maxMenuHeight);
    final maxLeft = math.max(8.0, constraints.maxWidth - menuWidth - 8);
    final left = anchor.dx.clamp(8.0, maxLeft).toDouble();
    var top = anchor.dy;
    if (top + visibleHeight > constraints.maxHeight - 8)
      top = anchor.dy - visibleHeight;
    final maxTop = math.max(4.0, constraints.maxHeight - visibleHeight - 4);
    top = top.clamp(4.0, maxTop).toDouble();

    return Positioned(
      left: left,
      top: top,
      child: TapRegion(
        onTapOutside: (event) {
          if ((event.buttons & kSecondaryMouseButton) == 0 && mounted) {
            _closeContextMenu();
          }
        },
        child: Listener(
          behavior: HitTestBehavior.opaque,
          child: Material(
            key: const ValueKey('app-context-menu'),
            color: palette.panel,
            elevation: 12,
            shadowColor: Colors.black.withValues(
              alpha: context.isDark ? 0.5 : 0.25,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(color: palette.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              width: menuWidth,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxMenuHeight),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final entry in entries)
                        if (entry is AppContextMenuDivider)
                          const SizedBox(
                            height: 9,
                            child: Center(
                              child: Divider(height: 1, thickness: 1),
                            ),
                          )
                        else
                          _buildContextMenuItem(
                            context,
                            entry as AppContextMenuItem,
                          ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildContextMenuItem(BuildContext context, AppContextMenuItem item) {
    final palette = context.palette;
    final color = item.danger
        ? palette.danger
        : (item.enabled
              ? context.colors.onSurface
              : palette.muted.withValues(alpha: 0.55));
    return InkWell(
      onTap: item.enabled
          ? () {
              final callback = item.onSelected;
              _closeContextMenu();
              if (callback != null && mounted) {
                _focusNode.requestFocus();
                callback();
              }
            }
          : null,
      hoverColor: item.enabled ? palette.hover : Colors.transparent,
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      focusColor: AppOverlays.focus(context),
      child: SizedBox(
        height: 36,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              if (item.checked != null) ...[
                Icon(
                  item.checked!
                      ? AppIcons.checkBox
                      : AppIcons.checkBoxOutlineBlank,
                  size: 16,
                  color: item.checked!
                      ? (item.enabled
                            ? context.colors.primary
                            : palette.muted.withValues(alpha: 0.55))
                      : palette.muted.withValues(
                          alpha: item.enabled ? 0.85 : 0.4,
                        ),
                ),
                const SizedBox(width: 10),
              ] else if (item.icon != null) ...[
                Icon(item.icon, size: 16, color: color),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: color),
                ),
              ),
              if (item.shortcut != null)
                Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: Text(
                    item.shortcut!,
                    style: TextStyle(
                      fontSize: 11,
                      color: palette.muted.withValues(alpha: 0.8),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Layout
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    if (widget.rows.isEmpty) {
      final emptyWidget = widget.empty ?? const SizedBox.shrink();
      if (widget.emptyContextMenuBuilder == null) return emptyWidget;
      return SizedBox.expand(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onSecondaryTapDown: (details) =>
              _openEmptyContextMenu(details.globalPosition),
          child: emptyWidget,
        ),
      );
    }

    final palette = context.palette;
    final columns = widget.columns;

    return Focus(
      focusNode: _focusNode,
      onKeyEvent: _onKeyEvent,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _focusNode.requestFocus(),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final overrides = widget.widths;
            var fixedAndMin = 0.0;
            var flexTotal = 0;
            for (final col in columns) {
              final override = overrides[col.id];
              if (override != null) {
                fixedAndMin += override.clamp(col.minWidth, 1400.0);
              } else if (col.width != null) {
                fixedAndMin += col.width!;
              } else {
                fixedAndMin += col.minWidth;
                flexTotal += col.flex;
              }
            }
            final extra = constraints.maxWidth - fixedAndMin;
            final widths = <double>[];
            for (final col in columns) {
              final override = overrides[col.id];
              if (override != null) {
                widths.add(override.clamp(col.minWidth, 1400.0).toDouble());
              } else if (col.width != null) {
                widths.add(col.width!);
              } else {
                final share = extra > 0 && flexTotal > 0
                    ? extra * col.flex / flexTotal
                    : 0.0;
                widths.add(col.minWidth + share);
              }
            }
            _buildColumns = columns;
            _buildWidths = widths;
            final totalWidth = widths.fold<double>(0, (a, b) => a + b);
            final bodyWidth = math.max(totalWidth, constraints.maxWidth);
            final effectiveSort = effectiveTableSortId(columns, widget.sortId);

            final horizontalTable = Scrollbar(
              controller: _horizontal,
              thumbVisibility: false,
              scrollbarOrientation: ScrollbarOrientation.bottom,
              notificationPredicate: (notification) =>
                  notification.metrics.axis == Axis.horizontal,
              child: SingleChildScrollView(
                controller: _horizontal,
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: bodyWidth,
                  height: constraints.maxHeight,
                  child: Column(
                    children: [
                      Container(
                        key: ValueKey('${widget.tableId}-header'),
                        height: AppDataTable.headerHeight,
                        decoration: BoxDecoration(
                          color: palette.panelAlt,
                          border: Border(
                            bottom: BorderSide(color: palette.border),
                          ),
                        ),
                        child: SizedBox(
                          key: _headerRowKey,
                          height: AppDataTable.headerHeight,
                          child: Row(
                            children: [
                              for (var i = 0; i < columns.length; i++)
                                _buildHeaderCell(
                                  context,
                                  columns[i],
                                  widths[i],
                                  effectiveSort,
                                  widget.sortAscending,
                                ),
                            ],
                          ),
                        ),
                      ),
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onSecondaryTapDown:
                              widget.emptyContextMenuBuilder == null
                              ? null
                              : (details) => _openEmptyContextMenu(
                                  details.globalPosition,
                                ),
                          child: ListView.builder(
                            controller: _vertical,
                            itemExtent: widget.rowHeight,
                            itemCount: widget.rows.length,
                            itemBuilder: (context, index) {
                              final item = widget.rows[index];
                              final key = widget.rowKey(item);
                              return _DataRow<T>(
                                key: ValueKey('${widget.tableId}-row-$index'),
                                tableId: widget.tableId,
                                item: item,
                                index: index,
                                columns: columns,
                                widths: widths,
                                selected: widget.selectedKeys.contains(key),
                                focused: widget.focusedKey == key,
                                alternate: widget.alternateRows && index.isOdd,
                                tableFocused: _focusNode.hasFocus,
                                onTap: widget.onRowTap == null
                                    ? null
                                    : (toggle, range) => widget.onRowTap!(
                                        key,
                                        toggle: toggle,
                                        range: range,
                                      ),
                                onDoubleTap: widget.onRowDoubleTap == null
                                    ? null
                                    : () => widget.onRowDoubleTap!(key),
                                onSecondaryTap:
                                    widget.rowContextMenuBuilder == null
                                    ? null
                                    : (position) =>
                                          _openContextMenu(key, position),
                              );
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
            // Keep the vertical scrollbar pinned to the visible viewport rather
            // than the horizontally scrolled content width.
            final scrollbarTheme = ScrollbarTheme.of(context);
            const states = <WidgetState>{};
            return RawScrollbar(
              controller: _vertical,
              thumbVisibility: false,
              interactive: true,
              thickness: scrollbarTheme.thickness?.resolve(states),
              radius: scrollbarTheme.radius,
              thumbColor: scrollbarTheme.thumbColor?.resolve(states),
              crossAxisMargin: scrollbarTheme.crossAxisMargin ?? 2,
              padding: EdgeInsets.only(
                top:
                    AppDataTable.headerHeight +
                    (MediaQuery.paddingOf(context).top),
              ),
              scrollbarOrientation: ScrollbarOrientation.right,
              notificationPredicate: (notification) =>
                  notification.metrics.axis == Axis.vertical,
              child: horizontalTable,
            );
          },
        ),
      ),
    );
  }

  Widget _buildHeaderCell(
    BuildContext context,
    AppTableColumn<T> col,
    double width,
    String effectiveSort,
    bool ascending,
  ) {
    final palette = context.palette;
    final active = col.sortable && col.id == effectiveSort;
    final dragging = _draggingColumnId == col.id;
    final content = Opacity(
      opacity: dragging ? 0.35 : 1,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: col.horizontalPadding),
        child: Row(
          mainAxisAlignment: col.numeric
              ? MainAxisAlignment.end
              : MainAxisAlignment.start,
          children: [
            Flexible(
              child: Text(
                col.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  color: active
                      ? context.colors.primary
                      : context.colors.onSurface.withValues(alpha: 0.92),
                ),
              ),
            ),
            if (active) ...[
              const SizedBox(width: 2),
              Icon(
                ascending ? AppIcons.arrowUpward : AppIcons.arrowDownward,
                size: 12,
                color: context.colors.primary,
              ),
            ],
          ],
        ),
      ),
    );

    final canReorder = widget.onReorder != null;
    final canResize = widget.onColumnResize != null && col.resizable;
    final label = MouseRegion(
      cursor: canReorder
          ? SystemMouseCursors.grab
          : (col.sortable
                ? SystemMouseCursors.click
                : SystemMouseCursors.basic),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTapDown: widget.headerContextMenuBuilder == null
            ? null
            : (details) =>
                  _openHeaderContextMenu(col.id, details.globalPosition),
        onHorizontalDragStart: canReorder
            ? (_) => _startColumnDrag(col.id)
            : null,
        onHorizontalDragUpdate: canReorder ? _updateColumnDrag : null,
        onHorizontalDragEnd: canReorder ? (_) => _endColumnDrag() : null,
        onHorizontalDragCancel: canReorder ? _cancelColumnDrag : null,
        child: Tooltip(
          message:
              col.tooltip ??
              (col.sortable
                  ? 'Sort by ${col.label}${canReorder ? ' · drag to reorder' : ''}'
                  : (col.label.isEmpty ? 'Actions' : col.label)),
          waitDuration: const Duration(milliseconds: 700),
          child: Align(
            alignment: col.numeric
                ? Alignment.centerRight
                : Alignment.centerLeft,
            child: content,
          ),
        ),
      ),
    );

    return SizedBox(
      key: ValueKey('${widget.tableId}-header-${col.id}'),
      width: width,
      height: AppDataTable.headerHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (event) {
                if (event.buttons == kPrimaryButton && col.sortable) {
                  _headerSortPointer = event.pointer;
                  _headerSortDownPosition = event.position;
                } else {
                  _headerSortPointer = null;
                  _headerSortDownPosition = null;
                }
              },
              onPointerUp: (event) {
                final down = _headerSortDownPosition;
                if (event.pointer == _headerSortPointer &&
                    down != null &&
                    col.sortable) {
                  if ((event.position - down).distance <= 8)
                    widget.onSort(col.id);
                }
                _headerSortPointer = null;
                _headerSortDownPosition = null;
              },
              onPointerCancel: (_) {
                _headerSortPointer = null;
                _headerSortDownPosition = null;
              },
              child: label,
            ),
          ),
          if (_dragTargetId == col.id)
            Positioned(
              left: _dragInsertAfter ? null : 0,
              right: _dragInsertAfter ? 0 : null,
              top: 4,
              bottom: 4,
              width: 3,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: context.colors.primary,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          if (canResize)
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: 7,
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeColumn,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragUpdate: (details) {
                    final next = (width + details.delta.dx)
                        .clamp(col.minWidth, 1400.0)
                        .toDouble();
                    widget.onColumnResize!(col.id, next);
                  },
                  onHorizontalDragEnd: (_) => widget.onColumnResizeEnd?.call(),
                  onHorizontalDragCancel: widget.onColumnResizeEnd,
                  child: Center(
                    child: Container(
                      width: 1,
                      height: 16,
                      color: palette.border,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DataRow<T> extends StatefulWidget {
  const _DataRow({
    super.key,
    required this.tableId,
    required this.item,
    required this.index,
    required this.columns,
    required this.widths,
    required this.selected,
    required this.focused,
    required this.alternate,
    required this.tableFocused,
    this.onTap,
    this.onDoubleTap,
    this.onSecondaryTap,
  });

  final String tableId;
  final T item;
  final int index;
  final List<AppTableColumn<T>> columns;
  final List<double> widths;
  final bool selected;
  final bool focused;
  final bool alternate;
  final bool tableFocused;
  final void Function(bool toggle, bool range)? onTap;
  final VoidCallback? onDoubleTap;
  final void Function(Offset globalPosition)? onSecondaryTap;

  @override
  State<_DataRow<T>> createState() => _DataRowState<T>();
}

class _DataRowState<T> extends State<_DataRow<T>> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colors = context.colors;
    final Color background;
    if (widget.selected) {
      background = colors.primary.withValues(
        alpha: context.isDark ? 0.17 : 0.11,
      );
    } else if (_hover) {
      background = palette.hover;
    } else if (widget.alternate) {
      background = palette.rowAlternate;
    } else {
      background = Colors.transparent;
    }

    return MouseRegion(
      cursor:
          widget.onTap != null ||
              widget.onDoubleTap != null ||
              widget.onSecondaryTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap == null
            ? null
            : () {
                final keyboard = HardwareKeyboard.instance;
                final meta =
                    keyboard.isMetaPressed || keyboard.isControlPressed;
                final shift = keyboard.isShiftPressed;
                widget.onTap!(meta, shift);
              },
        onDoubleTap: widget.onDoubleTap,
        onSecondaryTapDown: widget.onSecondaryTap == null
            ? null
            : (details) => widget.onSecondaryTap!(details.globalPosition),
        child: Container(
          decoration: BoxDecoration(
            color: background,
            border: Border(
              bottom: BorderSide(color: palette.border.withValues(alpha: 0.45)),
            ),
          ),
          // Painted rather than laid out so the focus marker never steals width
          // from the fixed-width columns.
          foregroundDecoration: widget.focused
              ? BoxDecoration(
                  border: Border(
                    left: BorderSide(color: colors.primary, width: 2),
                  ),
                )
              : null,
          child: Row(
            children: [
              for (var i = 0; i < widget.columns.length; i++)
                SizedBox(
                  width: widget.widths[i],
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: widget.columns[i].horizontalPadding,
                    ),
                    child: Align(
                      alignment: widget.columns[i].alignment,
                      child: widget.columns[i].cell(context, widget.item),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
