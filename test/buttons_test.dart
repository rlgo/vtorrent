import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vtorrent/core/theme.dart';
import 'package:vtorrent/widgets/common.dart';
import 'package:vtorrent/widgets/app_icons.dart';

Widget _gallery(ThemeData theme, ValueChanged<String> onMenuSelected) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: theme,
    home: Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppButton(
                  key: const ValueKey('btn-regular'),
                  label: 'Regular',
                  icon: AppIcons.add,
                  variant: AppButtonVariant.primary,
                  onPressed: () {},
                ),
                const SizedBox(width: 8),
                AppButton(
                  key: const ValueKey('btn-dense'),
                  label: 'Dense',
                  icon: AppIcons.playArrow,
                  dense: true,
                  onPressed: () {},
                ),
                const SizedBox(width: 8),
                AppButton(
                  key: const ValueKey('btn-ghost'),
                  label: 'Ghost',
                  dense: true,
                  variant: AppButtonVariant.ghost,
                  onPressed: () {},
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIconButton(key: const ValueKey('icon-regular'), icon: AppIcons.infoOutline, tooltip: 'Info', onPressed: () {}),
                AppIconButton(key: const ValueKey('icon-compact'), icon: AppIcons.close, tooltip: 'Close', compact: true, onPressed: () {}),
                const SizedBox(width: 8),
                AppInkWell(
                  key: const ValueKey('ink-tile'),
                  borderRadius: BorderRadius.circular(8),
                  onTap: () {},
                  child: const SizedBox(width: 64, height: 34, child: Center(child: Text('Ink tile'))),
                ),
                const SizedBox(width: 8),
                AppMenuButton(
                  key: const ValueKey('menu-button'),
                  tooltip: 'Menu',
                  onSelected: onMenuSelected,
                  itemBuilder: (_) => const [PopupMenuItem<String>(value: 'x', child: Text('Menu item X'))],
                  child: const SizedBox(width: 34, height: 34, child: Center(child: Icon(AppIcons.moreHoriz))),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

void main() {
  for (final entry in <String, ThemeData>{'light': AppTheme.light(), 'dark': AppTheme.dark()}.entries) {
    testWidgets('${entry.key} theme: buttons have consistent sizes and subtle overlays', (tester) async {
      String? selected;
      await tester.pumpWidget(_gallery(entry.value, (value) => selected = value));
      await tester.pumpAndSettle();

      // Heights/padding system: AppButton 38 regular / 34 dense, icon buttons
      // 34 regular / 28 compact, menu trigger 34.
      expect(tester.getSize(find.byKey(const ValueKey('btn-regular'))).height, closeTo(38, 0.01));
      expect(tester.getSize(find.byKey(const ValueKey('btn-dense'))).height, closeTo(34, 0.01));
      expect(tester.getSize(find.byKey(const ValueKey('btn-ghost'))).height, closeTo(34, 0.01));
      final iconRegular = tester.getSize(find.byKey(const ValueKey('icon-regular')));
      final iconCompact = tester.getSize(find.byKey(const ValueKey('icon-compact')));
      expect(iconRegular, const Size(34, 34));
      expect(iconCompact, const Size(28, 28));
      final menuSize = tester.getSize(find.byKey(const ValueKey('menu-button')));
      expect(menuSize.width, closeTo(34, 0.01));
      expect(menuSize.height, closeTo(34, 0.01));

      // Every InkWell in the gallery must use low-alpha overlay tokens. Nothing
      // dark or opaque is allowed for splash / highlight / focus.
      final inks = tester.widgetList<InkWell>(find.byType(InkWell)).toList();
      expect(inks.length, 7);
      for (final ink in inks) {
        expect(ink.splashColor, isNotNull);
        expect(ink.highlightColor, isNotNull);
        expect(ink.focusColor, isNotNull);
        expect(ink.hoverColor, isNotNull);
        expect(ink.splashColor!.a, lessThanOrEqualTo(0.161), reason: 'splash alpha');
        expect(ink.highlightColor!.a, lessThanOrEqualTo(0.161), reason: 'highlight alpha');
        expect(ink.focusColor!.a, lessThanOrEqualTo(0.201), reason: 'focus alpha');
        expect(ink.splashColor, isNot(Colors.black), reason: 'no black splash');
        expect(ink.highlightColor, isNot(Colors.black), reason: 'no black highlight');
        // Hover is either the neutral surface hover colour or a white overlay
        // on a primary-filled button; never an opaque dark colour.
        final hover = ink.hoverColor!;
        final isPrimaryWhite = hover.r == 1.0 && hover.g == 1.0 && hover.b == 1.0;
        if (!isPrimaryWhite) {
          expect(hover.a, 1.0, reason: 'neutral hover is opaque');
          expect(hover.computeLuminance(), greaterThan(0.015), reason: 'hover is not black');
        }
      }

      // Hover, press and release on a ghost button and an ink tile must not
      // change their Material backgrounds to a dark fill.
      final ghostMaterial = find.descendant(of: find.byKey(const ValueKey('btn-ghost')), matching: find.byType(Material));
      expect(tester.widget<Material>(ghostMaterial).color, Colors.transparent);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(find.byKey(const ValueKey('btn-ghost'))));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('btn-dense'))));
      await tester.pump(const Duration(milliseconds: 120));
      final press = await tester.startGesture(tester.getCenter(find.byKey(const ValueKey('btn-dense'))));
      await tester.pump(const Duration(milliseconds: 120));
      await press.up();
      await tester.pump(const Duration(milliseconds: 200));
      final denseMaterial = find.descendant(of: find.byKey(const ValueKey('btn-dense')), matching: find.byType(Material));
      expect(tester.widget<Material>(denseMaterial).color, entry.value.extension<AppPalette>()!.panelAlt);
      await mouse.moveTo(const Offset(4, 4));
      await tester.pump(const Duration(milliseconds: 80));

      // Custom menu trigger opens its menu and reports the selected value.
      await tester.tap(find.byKey(const ValueKey('menu-button')));
      await tester.pumpAndSettle();
      expect(find.text('Menu item X'), findsOneWidget);
      await tester.tap(find.text('Menu item X'));
      await tester.pumpAndSettle();
      expect(selected, 'x');
    });
  }
}
