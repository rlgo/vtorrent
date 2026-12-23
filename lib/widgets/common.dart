import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme.dart';

enum AppButtonVariant { primary, secondary, ghost, danger, subtle }

class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.variant = AppButtonVariant.secondary,
    this.tooltip,
    this.dense = false,
    this.busy = false,
    this.expand = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final AppButtonVariant variant;
  final String? tooltip;
  final bool dense;
  final bool busy;
  final bool expand;

  static const double regularHeight = 38;
  static const double denseHeight = 34;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final palette = context.palette;
    final visualEnabled = onPressed != null;
    final interactive = visualEnabled && !busy;
    final height = dense ? denseHeight : regularHeight;
    final horizontal = switch (variant) {
      AppButtonVariant.primary || AppButtonVariant.danger => dense ? 14.0 : 16.0,
      AppButtonVariant.secondary => dense ? 12.0 : 14.0,
      AppButtonVariant.ghost || AppButtonVariant.subtle => 12.0,
    };
    const iconSize = 16.0;
    final gap = dense ? 7.0 : 8.0;

    late final Color background;
    Color? border;
    late final Color foreground;
    var hover = Colors.transparent;
    var press = Colors.transparent;
    var focus = Colors.transparent;

    switch (variant) {
      case AppButtonVariant.primary:
        background = visualEnabled ? colors.primary : palette.panelAlt;
        foreground = visualEnabled ? colors.onPrimary : palette.muted.withValues(alpha: 0.6);
        hover = interactive ? AppOverlays.primaryHover(context) : Colors.transparent;
        press = interactive ? AppOverlays.primaryPressed(context) : Colors.transparent;
        focus = interactive ? AppOverlays.primaryFocus(context) : Colors.transparent;
      case AppButtonVariant.danger:
        background = visualEnabled ? palette.danger : palette.panelAlt;
        foreground = visualEnabled ? Colors.white : palette.muted.withValues(alpha: 0.6);
        hover = interactive ? AppOverlays.primaryHover(context) : Colors.transparent;
        press = interactive ? AppOverlays.primaryPressed(context) : Colors.transparent;
        focus = interactive ? AppOverlays.primaryFocus(context) : Colors.transparent;
      case AppButtonVariant.secondary:
        background = visualEnabled ? palette.panelAlt : palette.panelAlt.withValues(alpha: 0.5);
        foreground = visualEnabled ? colors.onSurface : palette.muted.withValues(alpha: 0.52);
        border = visualEnabled ? palette.border : palette.border.withValues(alpha: 0.55);
        hover = interactive ? AppOverlays.hover(context) : Colors.transparent;
        press = interactive ? AppOverlays.pressed(context) : Colors.transparent;
        focus = interactive ? AppOverlays.focus(context) : Colors.transparent;
      case AppButtonVariant.ghost:
        background = Colors.transparent;
        foreground = visualEnabled ? colors.onSurface : palette.muted.withValues(alpha: 0.48);
        hover = interactive ? AppOverlays.hover(context) : Colors.transparent;
        press = interactive ? AppOverlays.pressed(context) : Colors.transparent;
        focus = interactive ? AppOverlays.focus(context) : Colors.transparent;
      case AppButtonVariant.subtle:
        background = visualEnabled ? colors.primary.withValues(alpha: context.isDark ? 0.15 : 0.10) : palette.panelAlt.withValues(alpha: 0.45);
        foreground = visualEnabled ? colors.primary : palette.muted.withValues(alpha: 0.48);
        hover = interactive ? AppOverlays.hover(context) : Colors.transparent;
        press = interactive ? AppOverlays.pressed(context) : Colors.transparent;
        focus = interactive ? AppOverlays.focus(context) : Colors.transparent;
    }

    final labelWidget = Text(
      label,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, height: 1.1, letterSpacing: 0.05, color: foreground),
    );
    final leading = busy
        ? SizedBox(width: iconSize, height: iconSize, child: CircularProgressIndicator(strokeWidth: 1.8, color: foreground))
        : (icon != null ? Icon(icon, size: iconSize, color: foreground) : null);

    final button = SizedBox(
      height: height,
      width: expand ? double.infinity : null,
      child: Material(
        color: background,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: border != null ? BorderSide(color: border) : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: interactive ? onPressed : null,
          mouseCursor: interactive ? SystemMouseCursors.click : SystemMouseCursors.basic,
          borderRadius: BorderRadius.circular(8),
          hoverColor: hover,
          splashColor: press,
          highlightColor: press,
          focusColor: focus,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: horizontal),
            child: Row(
              mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (leading != null) ...[leading, SizedBox(width: gap)],
                if (expand) Flexible(child: labelWidget) else labelWidget,
              ],
            ),
          ),
        ),
      ),
    );
    if (tooltip != null) return Tooltip(message: tooltip!, child: button);
    return button;
  }
}

enum ToolbarButtonVariant { primary, ghost, active }

/// Toolbar action with fixed 34 px height so it aligns exactly with toolbar
/// text fields and 34 px square icon buttons.
class ToolbarButton extends StatelessWidget {
  const ToolbarButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.variant = ToolbarButtonVariant.ghost,
    this.tooltip,
  });

  static const double height = 34;

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final ToolbarButtonVariant variant;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final palette = context.palette;
    final interactive = onPressed != null;

    late final Color foreground;
    late final Color background;
    late final Color hover;
    late final Color press;
    late final Color focus;
    switch (variant) {
      case ToolbarButtonVariant.primary:
        background = interactive ? colors.primary : palette.panelAlt;
        foreground = interactive ? colors.onPrimary : palette.muted.withValues(alpha: 0.55);
        hover = interactive ? AppOverlays.primaryHover(context) : Colors.transparent;
        press = interactive ? AppOverlays.primaryPressed(context) : Colors.transparent;
        focus = interactive ? AppOverlays.primaryFocus(context) : Colors.transparent;
      case ToolbarButtonVariant.active:
        // Open/toggled state deliberately keeps neutral ghost chrome; only the
        // small indicator dot carries the accent. No blue/black fill, even
        // while hovered, pressed or focused.
        background = Colors.transparent;
        foreground = interactive ? colors.onSurface.withValues(alpha: 0.92) : palette.muted.withValues(alpha: 0.48);
        hover = interactive ? AppOverlays.hover(context) : Colors.transparent;
        press = interactive ? AppOverlays.pressed(context) : Colors.transparent;
        focus = interactive ? AppOverlays.focus(context) : Colors.transparent;
      case ToolbarButtonVariant.ghost:
        background = Colors.transparent;
        foreground = interactive ? colors.onSurface.withValues(alpha: 0.92) : palette.muted.withValues(alpha: 0.48);
        hover = interactive ? AppOverlays.hover(context) : Colors.transparent;
        press = interactive ? AppOverlays.pressed(context) : Colors.transparent;
        focus = interactive ? AppOverlays.focus(context) : Colors.transparent;
    }

    final horizontal = variant == ToolbarButtonVariant.primary ? 14.0 : 12.0;
    final button = SizedBox(
      height: height,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: interactive ? onPressed : null,
          mouseCursor: interactive ? SystemMouseCursors.click : SystemMouseCursors.basic,
          borderRadius: BorderRadius.circular(8),
          hoverColor: hover,
          splashColor: press,
          highlightColor: press,
          focusColor: focus,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: horizontal),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 16, color: foreground),
                  const SizedBox(width: 7),
                ],
                Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, height: 1.1, letterSpacing: 0.05, color: foreground),
                ),
                if (variant == ToolbarButtonVariant.active) ...[
                  const SizedBox(width: 6),
                  Container(
                    key: const ValueKey('toolbar-active-indicator'),
                    width: 5,
                    height: 5,
                    decoration: BoxDecoration(
                      color: interactive ? colors.primary : palette.muted.withValues(alpha: 0.45),
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, waitDuration: const Duration(milliseconds: 500), child: button);
  }
}

class AppIconButton extends StatelessWidget {
  const AppIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onPressed,
    this.color,
    this.compact = false,
    this.active = false,
  });

  static const double regularSize = 34;
  static const double compactSize = 28;

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color? color;
  final bool compact;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colors = context.colors;
    final enabled = onPressed != null;
    final dimension = compact ? compactSize : regularSize;
    final iconSize = compact ? 15.0 : 18.0;
    final defaultColor = active ? colors.primary : (context.isDark ? const Color(0xFFB8C5D8) : const Color(0xFF46556B));
    final foreground = enabled ? (color ?? defaultColor) : palette.muted.withValues(alpha: 0.4);
    final background = active && enabled ? colors.primary.withValues(alpha: context.isDark ? 0.15 : 0.10) : Colors.transparent;
    final radius = BorderRadius.circular(compact ? 7 : 8);
    return Tooltip(
      message: tooltip,
      child: SizedBox(
        width: dimension,
        height: dimension,
        child: Material(
          color: background,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled ? onPressed : null,
            mouseCursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
            borderRadius: radius,
            hoverColor: enabled ? AppOverlays.hover(context) : Colors.transparent,
            splashColor: enabled ? AppOverlays.pressed(context) : Colors.transparent,
            highlightColor: enabled ? AppOverlays.pressed(context) : Colors.transparent,
            focusColor: enabled ? AppOverlays.focus(context) : Colors.transparent,
            child: Center(child: Icon(icon, size: iconSize, color: foreground)),
          ),
        ),
      ),
    );
  }
}

/// Bare [InkWell] replacement with the app's neutral overlay tokens. Use this
/// for clickable rows, tiles, segmented controls and check rows so presses
/// never fall back to Material's dark-on-light default highlight.
class AppInkWell extends StatelessWidget {
  const AppInkWell({
    super.key,
    required this.child,
    this.onTap,
    this.onDoubleTap,
    this.onLongPress,
    this.onSecondaryTap,
    this.onSecondaryTapDown,
    this.borderRadius,
    this.customBorder,
    this.hoverColor,
    this.splashColor,
    this.highlightColor,
    this.focusColor,
    this.canRequestFocus = true,
    this.mouseCursor,
    this.enableFeedback,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onSecondaryTap;
  final GestureTapDownCallback? onSecondaryTapDown;
  final BorderRadius? borderRadius;
  final ShapeBorder? customBorder;
  final Color? hoverColor;
  final Color? splashColor;
  final Color? highlightColor;
  final Color? focusColor;
  final bool canRequestFocus;
  final MouseCursor? mouseCursor;
  final bool? enableFeedback;

  @override
  Widget build(BuildContext context) {
    final interactive = onTap != null || onDoubleTap != null || onLongPress != null || onSecondaryTap != null || onSecondaryTapDown != null;
    final pressed = AppOverlays.pressed(context);
    return InkWell(
      onTap: onTap,
      onDoubleTap: onDoubleTap,
      onLongPress: onLongPress,
      onSecondaryTap: onSecondaryTap,
      onSecondaryTapDown: onSecondaryTapDown,
      borderRadius: borderRadius,
      customBorder: customBorder,
      canRequestFocus: interactive && canRequestFocus,
      mouseCursor: mouseCursor ?? (onTap != null ? SystemMouseCursors.click : SystemMouseCursors.basic),
      hoverColor: hoverColor ?? (interactive ? AppOverlays.hover(context) : Colors.transparent),
      splashColor: splashColor ?? (interactive ? pressed : Colors.transparent),
      highlightColor: highlightColor ?? (interactive ? pressed : Colors.transparent),
      focusColor: focusColor ?? (interactive ? AppOverlays.focus(context) : Colors.transparent),
      enableFeedback: enableFeedback ?? true,
      child: child,
    );
  }
}

typedef AppMenuItemsBuilder = List<PopupMenuEntry<String>> Function(BuildContext context);

/// Popup menu trigger with fully controlled Material/InkWell styling.
/// `PopupMenuButton` with a custom child uses a bare InkWell with Material's
/// default overlays (a dark flash in light themes), so this widget shows the
/// same kind of menu through [showMenu] using the app overlay tokens.
class AppMenuButton extends StatelessWidget {
  const AppMenuButton({
    super.key,
    required this.child,
    required this.itemBuilder,
    required this.onSelected,
    this.tooltip,
    this.enabled = true,
    this.padding = EdgeInsets.zero,
    this.height,
    this.backgroundColor,
    this.borderColor,
    this.borderRadius = 8,
    this.menuGap = 2,
  });

  final Widget child;
  final AppMenuItemsBuilder itemBuilder;
  final ValueChanged<String> onSelected;
  final String? tooltip;
  final bool enabled;
  final EdgeInsetsGeometry padding;
  final double? height;
  final Color? backgroundColor;
  final Color? borderColor;
  final double borderRadius;
  final double menuGap;

  Future<void> _open(BuildContext context) async {
    if (!enabled) return;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    final box = context.findRenderObject() as RenderBox?;
    if (overlay == null || box == null) return;
    final global = box.localToGlobal(Offset(0, box.size.height + menuGap));
    final local = overlay.globalToLocal(global);
    final position = RelativeRect.fromLTRB(local.dx, local.dy, overlay.size.width - local.dx, overlay.size.height - local.dy);
    final value = await showMenu<String>(context: context, position: position, items: itemBuilder(context));
    if (value != null) onSelected(value);
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(borderRadius);
    Widget content;
    if (height != null) {
      content = SizedBox(
        height: height,
        child: Padding(
          padding: padding,
          child: Center(widthFactor: 1, heightFactor: 1, child: child),
        ),
      );
    } else {
      content = Padding(padding: padding, child: child);
    }

    final button = Material(
      color: backgroundColor ?? Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: borderColor != null ? BorderSide(color: borderColor!) : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? () => _open(context) : null,
        mouseCursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        borderRadius: radius,
        hoverColor: enabled ? AppOverlays.hover(context) : Colors.transparent,
        splashColor: enabled ? AppOverlays.pressed(context) : Colors.transparent,
        highlightColor: enabled ? AppOverlays.pressed(context) : Colors.transparent,
        focusColor: enabled ? AppOverlays.focus(context) : Colors.transparent,
        child: content,
      ),
    );
    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, waitDuration: const Duration(milliseconds: 500), child: button);
  }
}

class ToolbarSeparator extends StatelessWidget {
  const ToolbarSeparator({super.key});
  @override
  Widget build(BuildContext context) => Container(width: 1, height: 22, margin: const EdgeInsets.symmetric(horizontal: 6), color: context.palette.border);
}

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.color,
    this.radius = 12,
    this.border = true,
    this.clip = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final double radius;
  final bool border;
  final bool clip;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final box = DecoratedBox(
      decoration: BoxDecoration(
        color: color ?? palette.panel,
        borderRadius: BorderRadius.circular(radius),
        border: border ? Border.all(color: palette.border) : null,
      ),
      child: Padding(padding: padding, child: child),
    );
    if (!clip) return box;
    return ClipRRect(borderRadius: BorderRadius.circular(radius), child: box);
  }
}

class Pill extends StatelessWidget {
  const Pill(this.label, {super.key, this.color, this.icon, this.dense = false, this.tooltip, this.fontWeight = FontWeight.w600});
  final String label;
  final Color? color;
  final IconData? icon;
  final bool dense;
  final String? tooltip;
  final FontWeight fontWeight;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final c = color ?? palette.muted;
    final child = Container(
      padding: EdgeInsets.symmetric(horizontal: dense ? 6 : 8, vertical: dense ? 2 : 3),
      decoration: BoxDecoration(color: c.withValues(alpha: context.isDark ? 0.16 : 0.12), borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: dense ? 11 : 12, color: c), const SizedBox(width: 4)],
          Text(label, style: TextStyle(fontSize: dense ? 10.5 : 11.5, fontWeight: fontWeight, color: c, letterSpacing: 0.1)),
        ],
      ),
    );
    return tooltip == null ? child : Tooltip(message: tooltip!, child: child);
  }
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(child: Text(text.toUpperCase(), style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 0.9, color: context.palette.muted))),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class AppDialog extends StatelessWidget {
  const AppDialog({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.icon,
    this.actions = const [],
    this.width = 560,
    this.scrollable = true,
    this.headerTrailing,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget child;
  final List<Widget> actions;
  final double width;
  final bool scrollable;
  final Widget? headerTrailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colors = context.colors;
    final content = scrollable ? SingleChildScrollView(padding: const EdgeInsets.fromLTRB(22, 18, 22, 20), child: child) : Padding(padding: const EdgeInsets.fromLTRB(22, 18, 22, 20), child: child);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width, maxHeight: MediaQuery.sizeOf(context).height * 0.9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 14, 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (icon != null) ...[
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(color: colors.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(9)),
                      child: Icon(icon, size: 19, color: colors.primary),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: context.texts.titleLarge?.copyWith(fontSize: 18)),
                        if (subtitle != null) Padding(padding: const EdgeInsets.only(top: 3), child: Text(subtitle!, style: TextStyle(fontSize: 12.5, color: palette.muted, height: 1.35))),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (headerTrailing != null) headerTrailing!,
                  AppIconButton(icon: Icons.close, tooltip: 'Close', onPressed: () => Navigator.of(context).maybePop()),
                ],
              ),
            ),
            Divider(height: 1, color: palette.border),
            Flexible(child: content),
            if (actions.isNotEmpty) ...[
              Divider(height: 1, color: palette.border),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                child: Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: actions),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class ConfirmDialog extends StatefulWidget {
  const ConfirmDialog({
    super.key,
    required this.title,
    required this.message,
    this.confirmLabel = 'Confirm',
    this.destructive = false,
    this.checkboxLabel,
    this.icon,
  });

  final String title;
  final String message;
  final String confirmLabel;
  final bool destructive;
  final String? checkboxLabel;
  final IconData? icon;

  @override
  State<ConfirmDialog> createState() => _ConfirmDialogState();
}

class _ConfirmDialogState extends State<ConfirmDialog> {
  bool _checked = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final needsCheck = widget.checkboxLabel != null;
    return AppDialog(
      title: widget.title,
      icon: widget.icon ?? (widget.destructive ? Icons.warning_amber_rounded : Icons.help_outline_rounded),
      width: 460,
      actions: [
        AppButton(label: 'Cancel', onPressed: () => Navigator.of(context).pop(false)),
        AppButton(
          label: widget.confirmLabel,
          variant: widget.destructive ? AppButtonVariant.danger : AppButtonVariant.primary,
          onPressed: needsCheck && !_checked ? null : () => Navigator.of(context).pop(true),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.message, style: TextStyle(fontSize: 13.5, height: 1.45, color: context.colors.onSurface)),
          if (widget.checkboxLabel != null) ...[
            const SizedBox(height: 14),
            InkWell(
              onTap: () => setState(() => _checked = !_checked),
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(color: palette.danger.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(8), border: Border.all(color: palette.danger.withValues(alpha: 0.3))),
                child: Row(
                  children: [
                    Checkbox(value: _checked, onChanged: (v) => setState(() => _checked = v ?? false), activeColor: palette.danger),
                    const SizedBox(width: 6),
                    Expanded(child: Text(widget.checkboxLabel!, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: palette.danger))),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
  bool destructive = false,
  String? checkboxLabel,
  IconData? icon,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (_) => ConfirmDialog(
      title: title,
      message: message,
      confirmLabel: confirmLabel,
      destructive: destructive,
      checkboxLabel: checkboxLabel,
      icon: icon,
    ),
  );
  return result ?? false;
}

Future<String?> showTextPrompt(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
  String? hint,
  String? helper,
  String confirmLabel = 'Save',
  String? Function(String value)? validator,
  int maxLines = 1,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _TextPromptDialog(
      title: title,
      label: label,
      initial: initial,
      hint: hint,
      helper: helper,
      confirmLabel: confirmLabel,
      validator: validator,
      maxLines: maxLines,
    ),
  );
}

class _TextPromptDialog extends StatefulWidget {
  const _TextPromptDialog({required this.title, required this.label, required this.initial, this.hint, this.helper, required this.confirmLabel, this.validator, required this.maxLines});
  final String title;
  final String label;
  final String initial;
  final String? hint;
  final String? helper;
  final String confirmLabel;
  final String? Function(String value)? validator;
  final int maxLines;

  @override
  State<_TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<_TextPromptDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text.trim();
    final error = widget.validator?.call(value) ?? (value.isEmpty ? 'This field cannot be empty' : null);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return AppDialog(
      title: widget.title,
      width: 480,
      actions: [
        AppButton(label: 'Cancel', onPressed: () => Navigator.of(context).pop()),
        AppButton(label: widget.confirmLabel, variant: AppButtonVariant.primary, onPressed: _submit),
      ],
      child: TextField(
        controller: _controller,
        autofocus: true,
        maxLines: widget.maxLines,
        onSubmitted: widget.maxLines == 1 ? (_) => _submit() : null,
        decoration: InputDecoration(labelText: widget.label, hintText: widget.hint, helperText: widget.helper, errorText: _error),
      ),
    );
  }
}

void showAppSnack(BuildContext context, String message, {bool error = false}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      duration: Duration(seconds: error ? 6 : 3),
      content: Row(
        children: [
          Icon(error ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded, color: error ? const Color(0xFFFF8A8A) : const Color(0xFF6FE7C0), size: 18),
          const SizedBox(width: 10),
          Expanded(child: Text(message)),
        ],
      ),
      backgroundColor: error ? (context.isDark ? const Color(0xFF3B1D22) : const Color(0xFF7F1D1D)) : null,
    ),
  );
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, required this.message, this.action});
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(color: context.colors.primary.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(16)),
                child: Icon(icon, size: 28, color: context.colors.primary),
              ),
              const SizedBox(height: 16),
              Text(title, style: context.texts.titleMedium?.copyWith(fontSize: 16), textAlign: TextAlign.center),
              const SizedBox(height: 6),
              Text(message, style: TextStyle(fontSize: 13, color: palette.muted, height: 1.45), textAlign: TextAlign.center),
              if (action != null) ...[const SizedBox(height: 18), action!],
            ],
          ),
        ),
      ),
    );
  }
}

class LoadingView extends StatelessWidget {
  const LoadingView({super.key, this.label = 'Loading…'});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.2)),
          const SizedBox(height: 12),
          Text(label, style: TextStyle(fontSize: 13, color: context.palette.muted)),
        ],
      ),
    );
  }
}

class InlineError extends StatelessWidget {
  const InlineError({super.key, required this.message, this.onRetry, this.retryLabel = 'Retry'});
  final String message;
  final VoidCallback? onRetry;
  final String retryLabel;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(color: palette.danger.withValues(alpha: 0.09), borderRadius: BorderRadius.circular(8), border: Border.all(color: palette.danger.withValues(alpha: 0.28))),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, size: 16, color: palette.danger),
          const SizedBox(width: 8),
          Expanded(child: Text(message, style: TextStyle(fontSize: 12.5, color: context.colors.onSurface, height: 1.35))),
          if (onRetry != null) TextButton(onPressed: onRetry, child: Text(retryLabel)),
        ],
      ),
    );
  }
}

/// A slim, consistent context-menu entry used in many popup menus.
class MenuAction extends PopupMenuItem<String> {
  MenuAction({
    super.key,
    required String value,
    required IconData icon,
    required String label,
    String? shortcut,
    bool enabled = true,
    bool danger = false,
  }) : super(
          value: value,
          enabled: enabled,
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Builder(builder: (context) {
            final palette = context.palette;
            final color = danger ? palette.danger : (enabled ? context.colors.onSurface : palette.muted.withValues(alpha: 0.55));
            return Row(
              children: [
                Icon(icon, size: 16, color: color),
                const SizedBox(width: 10),
                Expanded(child: Text(label, style: TextStyle(fontSize: 13, color: color))),
                if (shortcut != null) Padding(padding: const EdgeInsets.only(left: 16), child: Text(shortcut, style: TextStyle(fontSize: 11, color: palette.muted.withValues(alpha: 0.8)))),
              ],
            );
          }),
        );
}

/// Compact dropdown with the same visual language as text fields.
class AppSelect<T> extends StatelessWidget {
  const AppSelect({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.label,
    this.hint,
    this.isExpanded = true,
  });

  final T? value;
  final List<({T value, String label})> items;
  final ValueChanged<T?>? onChanged;
  final String? label;
  final String? hint;
  final bool isExpanded;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final safeValue = items.any((e) => e.value == value) ? value : null;
    final dropdown = DropdownButtonHideUnderline(
      child: DropdownButton<T>(
        value: safeValue,
        isExpanded: isExpanded,
        isDense: true,
        hint: hint == null ? null : Text(hint!, style: TextStyle(fontSize: 13, color: palette.muted)),
        icon: Icon(Icons.expand_more_rounded, size: 18, color: palette.muted),
        style: TextStyle(fontSize: 13, color: context.colors.onSurface, fontWeight: FontWeight.w500),
        dropdownColor: palette.panel,
        borderRadius: BorderRadius.circular(10),
        menuMaxHeight: 360,
        items: items
            .map((e) => DropdownMenuItem<T>(
                  value: e.value,
                  child: Text(e.label, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: context.colors.onSurface)),
                ))
            .toList(),
        onChanged: onChanged,
      ),
    );
    if (label == null) {
      return Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(color: context.isDark ? const Color(0xFF0C121A) : Colors.white, borderRadius: BorderRadius.circular(8), border: Border.all(color: palette.border)),
        child: dropdown,
      );
    }
    return InputDecorator(
      decoration: InputDecoration(labelText: label, contentPadding: const EdgeInsets.fromLTRB(12, 7, 8, 7), enabled: onChanged != null),
      child: dropdown,
    );
  }
}

class ShortcutKey extends StatelessWidget {
  const ShortcutKey(this.label, {super.key});
  final String label;
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(color: context.palette.panelAlt, borderRadius: BorderRadius.circular(4), border: Border.all(color: context.palette.border)),
      child: Text(label, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: context.palette.muted)),
    );
  }
}

String? requiredValidator(String? value, {String field = 'This field'}) => (value == null || value.trim().isEmpty) ? '$field is required' : null;

String? intValidator(String? value, {int? min, int? max, bool allowEmpty = false}) {
  final text = value?.trim() ?? '';
  if (text.isEmpty) return allowEmpty ? null : 'Enter a number';
  final parsed = int.tryParse(text);
  if (parsed == null) return 'Enter a whole number';
  if (min != null && parsed < min) return 'Must be at least $min';
  if (max != null && parsed > max) return 'Must be at most $max';
  return null;
}

void copyToClipboard(BuildContext context, String text, {String? message}) {
  Clipboard.setData(ClipboardData(text: text));
  showAppSnack(context, message ?? 'Copied to clipboard');
}
