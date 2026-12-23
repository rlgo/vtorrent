import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vtorrent3/app.dart';
import 'package:vtorrent3/data/local_store.dart';
import 'package:vtorrent3/data/qbt_client.dart';
import 'package:vtorrent3/models/profile.dart';
import 'package:vtorrent3/state/app_providers.dart';

import '../tool/fake_qbt_server.dart';

/// Pumps one fake-async frame, then gives real socket I/O a short slice of
/// real time so requests made by the app can complete before the next frame.
Future<void> _tick(WidgetTester tester, [Duration step = const Duration(milliseconds: 100)]) async {
  await tester.pump(step);
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 22)));
}

Future<void> _pumpFor(WidgetTester tester, Duration duration, {Duration step = const Duration(milliseconds: 100)}) async {
  final steps = duration.inMilliseconds ~/ step.inMilliseconds;
  for (var i = 0; i < steps; i++) {
    await _tick(tester, step);
  }
}

Future<void> _pumpUntil(WidgetTester tester, Finder finder, {int maxTicks = 120}) async {
  for (var i = 0; i < maxTicks; i++) {
    await _tick(tester);
    if (finder.evaluate().isNotEmpty) return;
  }
  throw TestFailure('Timed out waiting for $finder');
}

Future<AppBootstrap> _bootstrap(List<Profile> profiles, AppSettings settings, MemorySecretStore secrets) async {
  final dir = Directory.systemTemp.createTempSync('vtorrent3_test_');
  return AppBootstrap(store: LocalStore(Directory('${dir.path}/data')), secrets: secrets, profiles: profiles, settings: settings);
}

void _setDesktopSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _tapWithModifier(WidgetTester tester, Finder finder, LogicalKeyboardKey modifier, PhysicalKeyboardKey physical) async {
  await tester.sendKeyDownEvent(modifier, physicalKey: physical);
  await tester.pump(const Duration(milliseconds: 20));
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 80));
  await tester.sendKeyUpEvent(modifier, physicalKey: physical);
  await tester.pump(const Duration(milliseconds: 80));
}

Future<void> _rightClick(WidgetTester tester, Finder finder) async {
  final gesture = await tester.startGesture(tester.getCenter(finder), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
  await gesture.up();
  // Several frames are needed: the first tick starts the popup animation and
  // later ticks finish the route transition so the menu becomes hit-testable.
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
}

void main() {
  late FakeQbtServer server;
  late int port;

  setUp(() async {
    // flutter_test installs a mock HttpClient that answers every request with
    // HTTP 400. Restore real networking so the app can talk to the local fake
    // qBittorrent server during these end-to-end widget tests.
    HttpOverrides.global = null;
    server = FakeQbtServer(port: 0);
    port = await server.start();
  });

  tearDown(() async {
    await server.close();
  });

  testWidgets('onboarding: add a connection, test it and connect', (tester) async {
    _setDesktopSurface(tester);

    final secrets = MemorySecretStore();
    final boot = await _bootstrap(const [], const AppSettings(), secrets);
    await tester.pumpWidget(ProviderScope(overrides: [bootstrapProvider.overrideWithValue(boot)], child: const VTorrentApp()));
    await _tick(tester);

    expect(find.text('Connect to qBittorrent'), findsOneWidget);
    expect(find.text('Add a connection'), findsOneWidget);

    final fields = find.byType(TextFormField);
    expect(fields, findsNWidgets(4));
    await tester.enterText(fields.at(0), 'Home server');
    await tester.enterText(fields.at(1), '127.0.0.1:$port');
    await tester.enterText(fields.at(2), 'admin');
    await tester.enterText(fields.at(3), 'adminadmin');
    await tester.pump();

    // Test connection displays the server version without saving.
    await tester.tap(find.text('Test connection'));
    await _pumpUntil(tester, find.textContaining('Connected to qBittorrent v5.3.1'));
    expect(find.textContaining('Web API 2.16.2'), findsOneWidget);

    await tester.tap(find.text('Save & connect'));
    await _pumpUntil(tester, find.text('Transfers'));
    await tester.pump(const Duration(milliseconds: 300));

    // Profile and credentials were persisted to the store abstractions.
    final savedProfiles = (await tester.runAsync(() => boot.store.loadProfiles()))!;
    expect(savedProfiles, hasLength(1));
    expect(savedProfiles.single.name, 'Home server');
    expect(savedProfiles.single.baseUrl, 'http://127.0.0.1:$port');
    final savedSecret = await secrets.read(savedProfiles.single.id);
    expect(savedSecret.password, 'adminadmin');

    // The live transfer list is populated from the fake server.
    expect(find.text('ubuntu-24.04.3-desktop-amd64.iso'), findsOneWidget);
    expect(find.text('Dune.Part.Two.2024.2160p.WEB-DL.DDP5.1.Atmos.DV.HDR.H.265-FLUX'), findsOneWidget);
    expect(find.text('Transfers'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpFor(tester, const Duration(seconds: 2));
  });

  testWidgets('transfers: filter, search, details, start/stop, add and remove', (tester) async {
    _setDesktopSurface(tester);
    final clipboardMessenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? copiedText;
    clipboardMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copiedText = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => clipboardMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    final profile = Profile(id: 'home', name: 'Home server', baseUrl: 'http://127.0.0.1:$port', username: 'admin');
    final secrets = MemorySecretStore();
    await secrets.write(profile.id, const SecretBundle(password: 'adminadmin'));
    final boot = await _bootstrap([profile], AppSettings(lastProfileId: profile.id), secrets);

    await tester.pumpWidget(ProviderScope(overrides: [bootstrapProvider.overrideWithValue(boot)], child: const VTorrentApp()));
    await _pumpUntil(tester, find.text('ubuntu-24.04.3-desktop-amd64.iso'));
    await _pumpFor(tester, const Duration(milliseconds: 400));

    // Toolbar geometry: every action shares a 34 px height and center line with
    // the search field and the 34×34 Columns / More icon buttons.
    for (final key in ['toolbar-add', 'toolbar-start', 'toolbar-stop', 'toolbar-remove', 'toolbar-details']) {
      final size = tester.getSize(find.byKey(ValueKey(key)));
      expect(size.height, closeTo(34, 0.01), reason: '$key height');
    }
    for (final key in ['toolbar-columns', 'toolbar-more']) {
      final size = tester.getSize(find.byKey(ValueKey(key)));
      expect(size.width, closeTo(34, 0.01), reason: '$key width');
      expect(size.height, closeTo(34, 0.01), reason: '$key height');
    }
    final addCenterY = tester.getCenter(find.byKey(const ValueKey('toolbar-add'))).dy;
    for (final key in ['toolbar-start', 'toolbar-stop', 'toolbar-remove', 'toolbar-details', 'toolbar-columns', 'toolbar-more']) {
      expect(tester.getCenter(find.byKey(ValueKey(key))).dy, closeTo(addCenterY, 0.01), reason: '$key vertical alignment');
    }

    // Footer stats (qBittorrent version, Web API version, Synced time) sit flush
    // against the right edge of the footer's inner padding.
    final footer = find.byKey(const ValueKey('transfers-footer'));
    final footerStats = find.byKey(const ValueKey('footer-sync-stats'));
    expect(footerStats, findsOneWidget);
    final footerStatsText = tester.widget<Text>(footerStats).data ?? '';
    expect(footerStatsText, contains('qBittorrent'));
    expect(footerStatsText, contains('Web API'));
    expect(footerStatsText, contains('Synced'));
    expect(tester.getTopRight(footerStats).dx, closeTo(tester.getTopRight(footer).dx - 12, 0.6));

    // Left rail geometry: every item is a 62×52 pill centered in the 70 px
    // rail, with a consistent 56 px vertical footprint (52 px + 2×2 margins).
    for (final key in ['rail-transfers', 'rail-search', 'rail-rss', 'rail-log', 'rail-create', 'rail-stats', 'rail-cookies', 'rail-options', 'rail-about']) {
      final pill = find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Material));
      final size = tester.getSize(pill);
      expect(size.width, closeTo(62, 0.01), reason: '$key width');
      expect(size.height, closeTo(52, 0.01), reason: '$key height');
      expect(tester.getCenter(pill).dx, closeTo(35, 0.01), reason: '$key horizontal center');
    }
    for (final group in [
      ['rail-transfers', 'rail-search', 'rail-rss', 'rail-log'],
      ['rail-create', 'rail-stats', 'rail-cookies'],
      ['rail-options', 'rail-about'],
    ]) {
      final ys = group.map((key) => tester.getCenter(find.byKey(ValueKey(key))).dy).toList();
      for (var i = 1; i < ys.length; i++) {
        expect(ys[i] - ys[i - 1], closeTo(56, 0.01), reason: '${group[i]} vertical rhythm');
      }
    }

    // Menu triggers use the same neutral Material/InkWell as the other
    // controls and open under their anchor buttons.
    await tester.tap(find.byKey(const ValueKey('toolbar-columns')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Save path'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Save path'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('toolbar-more')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Manage categories…'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Manage categories…'), findsNothing);

    await tester.tap(find.text('Home server'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Manage connections…'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Manage connections…'), findsNothing);

    // Sidebar filters by category, search narrows the list and clear restores it.
    // The header height and first filter row position must not move when the
    // Clear action appears.
    final filterHeader = find.byKey(const ValueKey('sidebar-filter-header'));
    final allRowTop = tester.getTopLeft(find.text('All')).dy;
    expect(tester.getSize(filterHeader).height, closeTo(34, 0.01));
    expect(find.byKey(const ValueKey('sidebar-clear-filters')), findsNothing);

    // Categories, Tags and Trackers start collapsed; Statuses is expanded.
    expect(find.byKey(const ValueKey('filter-section-categories')), findsOneWidget);
    expect(find.byKey(const ValueKey('filter-section-tags')), findsOneWidget);
    expect(find.byKey(const ValueKey('filter-section-trackers')), findsOneWidget);
    expect(find.byKey(const ValueKey('filter-category-Linux')), findsNothing);
    expect(find.byKey(const ValueKey('filter-tag-software')), findsNothing);
    expect(find.byKey(const ValueKey('filter-tracker-linux')), findsNothing);

    // Expanding Categories reveals its items and selecting one filters.
    await tester.tap(find.byKey(const ValueKey('filter-section-categories')));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byKey(const ValueKey('filter-category-Linux')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('filter-category-Linux')));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('debian-13.1.0-amd64-netinst.iso'), findsOneWidget);
    expect(find.text('Dune.Part.Two.2024.2160p.WEB-DL.DDP5.1.Atmos.DV.HDR.H.265-FLUX'), findsNothing);
    expect(find.byKey(const ValueKey('sidebar-clear-filters')), findsOneWidget);
    expect(tester.getSize(filterHeader).height, closeTo(34, 0.01));
    expect(tester.getTopLeft(find.text('All')).dy, closeTo(allRowTop, 0.01));

    // Collapsing Categories keeps the filter active and shows the summary.
    await tester.tap(find.byKey(const ValueKey('filter-section-categories')));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byKey(const ValueKey('filter-category-Linux')), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('filter-section-categories')), matching: find.text('Linux')), findsOneWidget);

    // The whole sidebar collapses to a 36px strip and expands again; filters survive.
    final expandedSidebarWidth = tester.getSize(find.byKey(const ValueKey('filter-sidebar'))).width;
    final tableWidthExpanded = tester.getSize(find.byKey(const ValueKey('transfers-table'))).width;
    await tester.tap(find.byKey(const ValueKey('collapse-filters-button')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('filter-sidebar-collapsed')), findsOneWidget);
    expect(tester.getSize(find.byKey(const ValueKey('filter-sidebar'))).width, closeTo(36, 0.01));
    expect(tester.getSize(find.byKey(const ValueKey('transfers-table'))).width, greaterThan(tableWidthExpanded + 100));
    expect(find.text('debian-13.1.0-amd64-netinst.iso'), findsOneWidget);
    expect(find.text('Dune.Part.Two.2024.2160p.WEB-DL.DDP5.1.Atmos.DV.HDR.H.265-FLUX'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('expand-filters-button')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('filter-sidebar-collapsed')), findsNothing);
    expect(tester.getSize(find.byKey(const ValueKey('filter-sidebar'))).width, closeTo(expandedSidebarWidth, 0.5));
    expect(find.byKey(const ValueKey('sidebar-clear-filters')), findsOneWidget);

    // Dragging the sidebar handle resizes and persists; double-click resets to 14%.
    final container = ProviderScope.containerOf(tester.element(find.byType(VTorrentApp)), listen: false);
    final filterHandle = find.byKey(const ValueKey('filter-resize-handle'));
    await tester.drag(filterHandle, const Offset(160, 0));
    await tester.pump(const Duration(milliseconds: 200));
    final resized = container.read(settingsProvider).filterSidebarFraction;
    expect(resized, greaterThan(0.18));
    expect(resized, lessThanOrEqualTo(0.32));
    expect(tester.getSize(find.byKey(const ValueKey('filter-sidebar'))).width, closeTo(1370 * resized, 1.0));
    await tester.tap(filterHandle);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(filterHandle);
    await tester.pump(const Duration(milliseconds: 250));
    expect(container.read(settingsProvider).filterSidebarFraction, closeTo(0.14, 0.001));
    expect(tester.getSize(find.byKey(const ValueKey('filter-sidebar'))).width, closeTo(expandedSidebarWidth, 0.5));

    final searchField = find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == 'Search torrents…');
    await tester.enterText(searchField, 'ubuntu');
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('ubuntu-24.04.3-desktop-amd64.iso'), findsOneWidget);
    expect(find.text('debian-13.1.0-amd64-netinst.iso'), findsNothing);
    expect(tester.getSize(filterHeader).height, closeTo(34, 0.01));
    expect(tester.getTopLeft(find.text('All')).dy, closeTo(allRowTop, 0.01));

    await tester.tap(find.byKey(const ValueKey('sidebar-clear-filters')));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Dune.Part.Two.2024.2160p.WEB-DL.DDP5.1.Atmos.DV.HDR.H.265-FLUX'), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar-clear-filters')), findsNothing);
    expect(tester.getTopLeft(find.text('All')).dy, closeTo(allRowTop, 0.01));

    // Open the details panel with a double click and browse its tabs.
    await tester.tap(find.text('ubuntu-24.04.3-desktop-amd64.iso'));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(find.text('ubuntu-24.04.3-desktop-amd64.iso'));
    await _pumpFor(tester, const Duration(milliseconds: 800));
    expect(find.text('Piece map'), findsOneWidget);
    expect(find.text('Trackers'), findsOneWidget);

    // Pieces include the downloaded piece count; clicking an info hash copies it.
    expect(find.textContaining('(have '), findsOneWidget);
    expect(find.textContaining('256 × '), findsOneWidget);
    final ubuntuTorrent = container.read(sessionProvider).sync.torrents.values.firstWhere((t) => t.name == 'ubuntu-24.04.3-desktop-amd64.iso');
    await tester.tap(find.byKey(const ValueKey('infohash-v1')));
    await tester.pump(const Duration(milliseconds: 150));
    expect(copiedText, ubuntuTorrent.infohashV1);
    expect(find.text('Info hash copied'), findsOneWidget);

    // Every torrent-detail header action (including Copy magnet link) uses the
    // regular 34×34 icon button and shares the same vertical center.
    double? detailActionsCenterY;
    for (final tooltip in ['Stop torrent', 'Copy magnet link', 'Export .torrent file', 'Reload details', 'Close details']) {
      final action = find.byTooltip(tooltip);
      expect(action, findsOneWidget, reason: tooltip);
      final size = tester.getSize(action);
      expect(size.width, closeTo(34, 0.01), reason: '$tooltip width');
      expect(size.height, closeTo(34, 0.01), reason: '$tooltip height');
      final centerY = tester.getCenter(action).dy;
      detailActionsCenterY ??= centerY;
      expect(centerY, closeTo(detailActionsCenterY, 0.01), reason: '$tooltip vertical center');
    }

    // The details drawer overlays the table at 50% of the Transfers page width
    // (page = 1440 window − 70 rail). Dragging clamps between 30% and 80%, and
    // double-clicking the handle resets to 50%.
    const pageWidth = 1440.0 - 70.0;
    double overlayWidth() => tester.getSize(find.byKey(const ValueKey('details-overlay'))).width;

    // Details uses neutral ghost chrome when active: a tiny accent dot, never a
    // filled/blue button, including while the pointer hovers it.
    final detailsButton = find.byKey(const ValueKey('toolbar-details'));
    final detailsMaterial = find.descendant(of: detailsButton, matching: find.byType(Material));
    expect(tester.widget<Material>(detailsMaterial).color, Colors.transparent);
    expect(find.byKey(const ValueKey('toolbar-active-indicator')), findsOneWidget);
    // The details panel is flat: no elevation shadow, only its left border.
    final detailsPanel = tester.widget<Container>(find.byKey(const ValueKey('details-panel')));
    final detailsPanelDecoration = detailsPanel.decoration! as BoxDecoration;
    expect(detailsPanelDecoration.boxShadow, isNull);
    expect(detailsPanelDecoration.border, isNotNull);
    final detailsCenter = tester.getCenter(detailsButton);
    final hover = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await hover.addPointer(location: detailsCenter);
    addTearDown(hover.removePointer);
    await hover.moveTo(detailsCenter);
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.widget<Material>(detailsMaterial).color, Colors.transparent);
    expect(find.byKey(const ValueKey('toolbar-active-indicator')), findsOneWidget);
    await hover.moveTo(const Offset(6, 860));
    await tester.pump(const Duration(milliseconds: 120));
    expect(overlayWidth(), closeTo(pageWidth * 0.50, 0.6));
    final handle = find.byKey(const ValueKey('details-resize-handle'));
    await tester.drag(handle, const Offset(-900, 0));
    await tester.pump(const Duration(milliseconds: 150));
    expect(overlayWidth(), closeTo(pageWidth * 0.80, 0.6));
    expect(container.read(settingsProvider).detailsWidthFraction, closeTo(0.80, 0.0001));
    await tester.drag(handle, const Offset(900, 0));
    await tester.pump(const Duration(milliseconds: 150));
    expect(overlayWidth(), closeTo(pageWidth * 0.30, 0.6));
    expect(container.read(settingsProvider).detailsWidthFraction, closeTo(0.30, 0.0001));
    await tester.tap(handle);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(handle);
    await tester.pump(const Duration(milliseconds: 200));
    expect(overlayWidth(), closeTo(pageWidth * 0.50, 0.6));
    expect(container.read(settingsProvider).detailsWidthFraction, closeTo(0.50, 0.0001));

    await tester.tap(find.byKey(const ValueKey('details-tab-files')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Normal'), findsOneWidget);

    // Trackers are shown as a sortable table without selection checkboxes.
    await tester.tap(find.byKey(const ValueKey('details-tab-trackers')));
    await tester.pump(const Duration(milliseconds: 200));
    final trackersTable = find.byKey(const ValueKey('trackers-table'));
    expect(trackersTable, findsOneWidget);
    expect(find.textContaining('** [DHT] **'), findsOneWidget);
    for (final label in ['Status', 'Tracker', 'Tier', 'Seeds', 'Peers', 'Leeches']) {
      expect(find.descendant(of: trackersTable, matching: find.text(label)), findsOneWidget, reason: 'tracker header $label');
    }
    expect(find.descendant(of: trackersTable, matching: find.byType(Checkbox)), findsNothing);
    expect(tester.getSize(find.byKey(const ValueKey('trackers-header'))).height, closeTo(32, 0.01));
    expect(tester.getSize(find.byKey(const ValueKey('trackers-row-0'))).height, closeTo(36, 0.01));
    void expectRowValuesUseNormalWeight(Finder table, String tableId) {
      final rows = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('$tableId-row-'));
      final texts = tester.widgetList<Text>(find.descendant(of: rows, matching: find.byType(Text)));
      expect(texts, isNotEmpty, reason: '$tableId row values');
      for (final text in texts) {
        expect(text.style?.fontWeight ?? FontWeight.w400, FontWeight.w400, reason: '$tableId value "${text.data}"');
      }
    }
    expectRowValuesUseNormalWeight(trackersTable, 'trackers');
    void expectSpecialsPinned() {
      const specials = [(0, '** [DHT] **'), (1, '** [PeX] **'), (2, '** [LSD] **')];
      for (final entry in specials) {
        expect(
          find.descendant(of: find.byKey(ValueKey('trackers-row-${entry.$1}')), matching: find.textContaining(entry.$2)),
          findsOneWidget,
          reason: 'special tracker ${entry.$2} pinned at row ${entry.$1}',
        );
      }
    }
    expectSpecialsPinned();
    // Special trackers use the real working state instead of a "Special" label.
    expect(find.text('Special'), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('trackers-row-0')), matching: find.text('Working')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('trackers-row-1')), matching: find.text('Working')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('trackers-row-2')), matching: find.text('Working')), findsOneWidget);
    // Optional columns appear when the drawer is widened to 80%, then disappear
    // again at the default 50%.
    await tester.drag(handle, const Offset(-900, 0));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const ValueKey('trackers-header-message')), findsOneWidget);
    expect(find.byKey(const ValueKey('trackers-header-downloaded')), findsOneWidget);
    await tester.tap(handle);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(handle);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const ValueKey('trackers-header-message')), findsNothing);
    expect(overlayWidth(), closeTo(pageWidth * 0.50, 0.6));
    // Clicking a header sorts the table.
    await tester.tap(find.byKey(const ValueKey('trackers-header-seeds')));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.descendant(of: trackersTable, matching: find.byIcon(Icons.arrow_upward_rounded)), findsOneWidget);
    // DHT/PeX/LSD stay pinned at the top while normal trackers sort.
    expectSpecialsPinned();
    await tester.tap(find.byKey(const ValueKey('trackers-header-tier')));
    await _pumpFor(tester, const Duration(milliseconds: 200));
    expectSpecialsPinned();

    // Tracker actions live in the right-click menu, not in table buttons.
    // Rows 0–2 are the pinned special trackers, so row 3 is a normal tracker.
    expect(find.byTooltip('Edit tracker'), findsNothing);
    expect(find.byTooltip('Remove tracker'), findsNothing);
    await _rightClick(tester, find.byKey(const ValueKey('trackers-row-3')));
    expect(find.text('Edit tracker…'), findsOneWidget);
    expect(find.text('Remove tracker…'), findsOneWidget);
    expect(find.text('Copy tracker URL'), findsOneWidget);
    await tester.tap(find.text('Edit tracker…'));
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(find.text('Tracker URL'), findsOneWidget);
    await tester.tap(find.text('Cancel').last);
    await _pumpFor(tester, const Duration(milliseconds: 250));
    // Special trackers have no context menu and no Copy URL action.
    await _rightClick(tester, find.byKey(const ValueKey('trackers-row-0')));
    expect(find.byKey(const ValueKey('app-context-menu')), findsNothing);
    expect(find.text('Copy tracker URL'), findsNothing);
    expect(find.text('Edit tracker…'), findsNothing);
    expect(find.text('Remove tracker…'), findsNothing);

    // Peers are shown as a sortable table without selection checkboxes.
    await tester.tap(find.byKey(const ValueKey('details-tab-peers')));
    await tester.pump(const Duration(milliseconds: 200));
    final peersTable = find.byKey(const ValueKey('peers-table'));
    expect(peersTable, findsOneWidget);
    expect(find.textContaining('qBittorrent/5.3.1'), findsWidgets);
    const peerColumnOrder = ['country', 'address', 'port', 'connection', 'flags', 'client', 'progress', 'dl', 'up', 'downloaded', 'uploaded', 'relevance', 'files'];
    const peerHeaderLabels = ['Country', 'Address', 'Port', 'Connection', 'Flags', 'Client', 'Progress', 'Download', 'Upload', 'Downloaded', 'Uploaded', 'Relevance', 'Files'];
    for (var i = 0; i < peerColumnOrder.length; i++) {
      final id = peerColumnOrder[i];
      final header = find.byKey(ValueKey('peers-header-$id'));
      expect(header, findsOneWidget, reason: 'peer column $id');
      expect(find.descendant(of: header, matching: find.text(peerHeaderLabels[i])), findsOneWidget, reason: 'peer header ${peerHeaderLabels[i]}');
      if (i > 0) {
        expect(
          tester.getTopLeft(header).dx,
          greaterThan(tester.getTopLeft(find.byKey(ValueKey('peers-header-${peerColumnOrder[i - 1]}'))).dx),
          reason: 'peer column $id follows ${peerColumnOrder[i - 1]}',
        );
      }
    }
    expectRowValuesUseNormalWeight(peersTable, 'peers');
    // New metadata columns render their values.
    final firstPeerRow = find.byKey(const ValueKey('peers-row-0'));
    expect(find.descendant(of: firstPeerRow, matching: find.text('51413')), findsOneWidget);
    expect(find.descendant(of: firstPeerRow, matching: find.text('uTP')), findsOneWidget);
    expect(find.descendant(of: firstPeerRow, matching: find.text('12')), findsOneWidget);
    final tcpPeerRow = find.byKey(const ValueKey('peers-row-2'));
    expect(find.descendant(of: tcpPeerRow, matching: find.text('6881')), findsOneWidget);
    expect(find.descendant(of: tcpPeerRow, matching: find.text('TCP')), findsOneWidget);
    expect(find.descendant(of: tcpPeerRow, matching: find.text('3')), findsOneWidget);
    // Progress is plain text with no progress bar.
    expect(find.descendant(of: peersTable, matching: find.byType(LinearProgressIndicator)), findsNothing);
    expect(find.descendant(of: peersTable, matching: find.text('77%')), findsOneWidget);
    // New peer metadata cells: downloaded/uploaded bytes, relevance and country.
    expect(find.descendant(of: peersTable, matching: find.text('90%')), findsOneWidget);
    expect(find.descendant(of: peersTable, matching: find.textContaining('🇺🇸')), findsOneWidget);
    expect(find.descendant(of: peersTable, matching: find.textContaining('MiB')), findsWidgets);
    expect(find.descendant(of: peersTable, matching: find.byType(Checkbox)), findsNothing);
    expect(tester.getSize(find.byKey(const ValueKey('peers-header'))).height, closeTo(32, 0.01));
    expect(tester.getSize(find.byKey(const ValueKey('peers-row-0'))).height, closeTo(36, 0.01));
    // Peer addresses use normal font weight (not bold).
    final peerAddressText = find.descendant(
      of: peersTable,
      matching: find.byWidgetPredicate((w) => w is Text && (w.data ?? '').contains('203.0.113.') && (w.data ?? '').contains(':')),
    );
    expect(peerAddressText, findsWidgets);
    expect(tester.widget<Text>(peerAddressText.first).style?.fontWeight, FontWeight.w400);
    expect(tester.widget<Text>(peerAddressText.first).style?.fontFamily, 'Menlo');
    // Peer actions live in the right-click menu; multi-selection is inherited
    // from the shared table and offers a bulk ban entry.
    expect(find.byTooltip('Ban this peer on the server'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('peers-row-0')));
    await tester.pump(const Duration(milliseconds: 100));
    await _tapWithModifier(tester, find.byKey(const ValueKey('peers-row-1')), LogicalKeyboardKey.shiftLeft, PhysicalKeyboardKey.shiftLeft);
    await _rightClick(tester, find.byKey(const ValueKey('peers-row-1')));
    expect(find.byKey(const ValueKey('app-context-menu')), findsOneWidget);
    expect(find.text('Copy address'), findsOneWidget);
    expect(find.textContaining('Ban 2 selected peers'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _pumpFor(tester, const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('app-context-menu')), findsNothing);

    // Right-clicking another entry while the menu is open switches menus in
    // one click instead of being swallowed by a modal barrier.
    await tester.tap(find.byKey(const ValueKey('peers-row-1')));
    await tester.pump(const Duration(milliseconds: 100));
    await _rightClick(tester, find.byKey(const ValueKey('peers-row-1')));
    final menuFinder = find.byKey(const ValueKey('app-context-menu'));
    expect(menuFinder, findsOneWidget);
    expect(find.text('Ban peer…'), findsOneWidget);
    final menuTopBefore = tester.getTopLeft(menuFinder).dy;
    await _rightClick(tester, find.byKey(const ValueKey('peers-row-0')));
    expect(menuFinder, findsOneWidget);
    expect(find.text('Ban peer…'), findsOneWidget);
    expect(tester.getTopLeft(menuFinder).dy, lessThan(menuTopBefore - 10));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _pumpFor(tester, const Duration(milliseconds: 200));
    expect(menuFinder, findsNothing);

    // Sorting works on the Port column.
    await tester.tap(find.byKey(const ValueKey('peers-header-port')));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.descendant(of: peersTable, matching: find.byIcon(Icons.arrow_upward_rounded)), findsOneWidget);
    expect(find.byKey(const ValueKey('peers-header-port')), findsOneWidget);
    // All peer columns are built; the wider table scrolls horizontally.
    expect(find.byKey(const ValueKey('peers-header-files')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('details-tab-web-seeds')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('No web seeds'), findsOneWidget);

    // Close details, select a torrent and stop it via the toolbar.
    await tester.tap(find.byTooltip('Close details'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Piece map'), findsNothing);
    expect(find.byKey(const ValueKey('toolbar-active-indicator')), findsNothing);
    expect(tester.widget<Material>(detailsMaterial).color, Colors.transparent);

    // Reopen with a double click, then verify Esc dismisses the overlay.
    await tester.tap(find.text('ubuntu-24.04.3-desktop-amd64.iso'));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.text('ubuntu-24.04.3-desktop-amd64.iso'));
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('details-overlay')), findsOneWidget);
    expect(find.byKey(const ValueKey('toolbar-active-indicator')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byKey(const ValueKey('details-overlay')), findsNothing);
    expect(find.byKey(const ValueKey('toolbar-active-indicator')), findsNothing);

    // Double-clicking the same selected torrent again closes the details
    // drawer; double-clicking a different torrent switches to it instead.
    const ubuntuName = 'ubuntu-24.04.3-desktop-amd64.iso';
    const debianName = 'debian-13.1.0-amd64-netinst.iso';
    Future<void> doubleClick(String name) async {
      final row = find.descendant(of: find.byKey(const ValueKey('transfers-table')), matching: find.text(name));
      await tester.tap(row);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(row);
      await _pumpFor(tester, const Duration(milliseconds: 400));
    }
    await doubleClick(ubuntuName);
    expect(find.byKey(const ValueKey('details-overlay')), findsOneWidget);
    await doubleClick(ubuntuName);
    expect(find.byKey(const ValueKey('details-overlay')), findsNothing);
    expect(find.byKey(const ValueKey('toolbar-active-indicator')), findsNothing);
    expect(container.read(sessionProvider).focusedTorrent?.name, ubuntuName);

    await doubleClick(ubuntuName);
    expect(find.byKey(const ValueKey('details-overlay')), findsOneWidget);
    await doubleClick(debianName);
    expect(find.byKey(const ValueKey('details-overlay')), findsOneWidget);
    expect(container.read(sessionProvider).focusedTorrent?.name, debianName);
    await doubleClick(debianName);
    expect(find.byKey(const ValueKey('details-overlay')), findsNothing);
    expect(container.read(sessionProvider).focusedTorrent?.name, debianName);

    await tester.tap(find.text('ubuntu-24.04.3-desktop-amd64.iso'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Stop'));
    await _pumpFor(tester, const Duration(milliseconds: 2200));
    final inspector = QbtClient(profile: profile, secret: const SecretBundle(password: 'adminadmin'));
    Map<String, dynamic> state = {};
    await tester.runAsync(() async {
      await inspector.login();
      await inspector.fetchCapabilities();
      state = await inspector.syncMainData(0);
    });
    var torrent = (state['torrents'] as Map).values.whereType<Map>().firstWhere((t) => t['name'] == 'ubuntu-24.04.3-desktop-amd64.iso');
    expect(torrent['state'], 'stoppedDL');

    // Add a magnet through the dialog.
    await tester.tap(find.text('Add torrent'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Add torrents'), findsOneWidget);
    final magnetField = find.byWidgetPredicate((w) => w is TextField && (w.decoration?.hintText ?? '').contains('magnet:?xt=urn:btih'));
    await tester.enterText(magnetField, 'magnet:?xt=urn:btih:abcdefabcdefabcdefabcdefabcdefabcdefabcd&dn=Widget%20Magnet');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Add to qBittorrent'));
    await _pumpFor(tester, const Duration(milliseconds: 2200));
    expect(find.text('Add torrents'), findsNothing);
    expect(find.text('Widget Magnet'), findsOneWidget);
    expect(find.textContaining('Torrents: added 1'), findsOneWidget);

    // Remove that torrent (without deleting files) through the confirmation dialog.
    await tester.tap(find.text('Widget Magnet'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Remove'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Remove this torrent?'), findsOneWidget);
    await tester.tap(find.text('Remove torrent'));
    await _pumpFor(tester, const Duration(milliseconds: 2200));
    expect(find.text('Widget Magnet'), findsNothing);
    await tester.runAsync(() async {
      final fresh = await inspector.syncMainData(0);
      final names = (fresh['torrents'] as Map).values.whereType<Map>().map((t) => t['name']).toList();
      expect(names, isNot(contains('Widget Magnet')));
      await inspector.logout();
      inspector.close();
    });

    // Pause and resume the whole session (Web API 2.16+).
    await tester.tap(find.byTooltip('Pause session (all transfers)'));
    await _pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('Pause qBittorrent session?'), findsOneWidget);
    await tester.tap(find.text('Pause session'));
    await _pumpFor(tester, const Duration(milliseconds: 1700));
    expect(find.byTooltip('Resume session'), findsOneWidget);
    await tester.tap(find.byTooltip('Resume session'));
    await _pumpFor(tester, const Duration(milliseconds: 1700));
    expect(find.byTooltip('Pause session (all transfers)'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpFor(tester, const Duration(seconds: 2));
  });

  testWidgets('secondary pages: search, RSS, logs, preferences and tool dialogs', (tester) async {
    _setDesktopSurface(tester);

    final profile = Profile(id: 'home', name: 'Home server', baseUrl: 'http://127.0.0.1:$port', username: 'admin');
    final secrets = MemorySecretStore();
    await secrets.write(profile.id, const SecretBundle(password: 'adminadmin'));
    final boot = await _bootstrap([profile], AppSettings(lastProfileId: profile.id), secrets);

    await tester.pumpWidget(ProviderScope(overrides: [bootstrapProvider.overrideWithValue(boot)], child: const VTorrentApp()));
    await _pumpUntil(tester, find.text('ubuntu-24.04.3-desktop-amd64.iso'));
    await _pumpFor(tester, const Duration(milliseconds: 300));

    // Search page: run a search, see results, and send one to qBittorrent.
    await tester.tap(find.byIcon(Icons.manage_search_rounded).first);
    await _pumpUntil(tester, find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == 'Search for a torrent…'));
    final searchInput = find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == 'Search for a torrent…');
    await tester.enterText(searchInput, 'ubuntu');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Search').last);
    await _pumpFor(tester, const Duration(milliseconds: 3500));
    expect(find.text('ubuntu-24.04.3-desktop-amd64.iso'), findsOneWidget);
    expect(find.text('Demo Tracker'), findsWidgets);
    await tester.tap(find.byTooltip('Send to qBittorrent').first);
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(find.textContaining('Sent to qBittorrent'), findsOneWidget);

    // RSS page: feed tree, articles and auto-download rules.
    await tester.tap(find.byIcon(Icons.rss_feed_rounded).first);
    await _pumpUntil(tester, find.text('Linux Releases'));
    await _pumpFor(tester, const Duration(milliseconds: 400));
    expect(find.text('Tech'), findsOneWidget);
    expect(find.text('Ubuntu 24.04.3 LTS point release images'), findsOneWidget);
    await tester.tap(find.text('Auto-download rules'));
    await _pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('Ubuntu ISOs'), findsOneWidget);
    expect(find.text('4K Movies'), findsOneWidget);

    // Execution log page.
    await tester.tap(find.byIcon(Icons.receipt_long_outlined).first);
    await _pumpUntil(tester, find.text('qBittorrent v5.3.1 started'));
    expect(find.textContaining('qBittorrent is trying to listen'), findsOneWidget);
    await tester.tap(find.text('Blocked IPs'));
    await _pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('198.51.100.100'), findsOneWidget);

    // Preferences page: loads server values and saves a changed scalar.
    await tester.tap(find.text('Options'));
    await _pumpUntil(tester, find.text('Default save path'));
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(find.text('Add torrents in stopped state'), findsWidgets);
    // Switch to the Speed tab and edit a field, then save.
    await tester.tap(find.text('Speed'));
    await _pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('Use alternative limits on a schedule'), findsOneWidget);
    final speedFields = find.byType(TextField);
    expect(speedFields, findsWidgets);
    // Toggle the scheduler switch (first switch on the Speed tab).
    await tester.tap(find.byType(Switch).first);
    await _pumpFor(tester, const Duration(milliseconds: 200));
    expect(find.textContaining('unsaved change'), findsOneWidget);
    await tester.tap(find.textContaining('Save 1 change'));
    await _pumpFor(tester, const Duration(milliseconds: 1200));
    expect(find.textContaining('Saved 1 preference'), findsOneWidget);

    // vTorrent settings live in Options as a separate local tab. The Behavior
    // tab link jumps straight to it, and saving preserves structural settings.
    final container = ProviderScope.containerOf(tester.element(find.byType(VTorrentApp)), listen: false);
    container.read(settingsProvider.notifier).patch((s) => s.copyWith(detailsWidthFraction: 0.65, columnWidths: {'name': 300}));
    await tester.tap(find.byKey(const ValueKey('options-tab-behavior')));
    await _pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('Open vTorrent settings'), findsOneWidget);
    await tester.tap(find.text('Open vTorrent settings'));
    await _pumpFor(tester, const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('options-tab-app')), findsOneWidget);
    expect(find.text('Alternate row colors'), findsOneWidget);
    expect(find.text('Confirm before removing torrents'), findsOneWidget);
    expect(find.text('vTorrent'), findsWidgets);

    // Every vTorrent setting uses the server-style label-left / control-right
    // row: all controls occupy the same 250 px right-hand column.
    const controlKeys = [
      'app-setting-theme-control',
      'app-setting-alt-rows-control',
      'app-setting-compact-rows-control',
      'app-setting-double-click-control',
      'app-setting-hide-empty-control',
      'app-setting-external-ip-control',
      'app-setting-confirm-delete-control',
      'app-setting-confirm-recheck-control',
      'app-setting-confirm-shutdown-control',
      'app-setting-refresh-control',
    ];
    double? controlRight;
    for (final key in controlKeys) {
      final finder = find.byKey(ValueKey(key));
      final size = tester.getSize(finder);
      expect(size.width, closeTo(250, 0.01), reason: '$key width');
      final right = tester.getTopRight(finder).dx;
      controlRight ??= right;
      expect(right, closeTo(controlRight, 0.01), reason: '$key right alignment');
    }
    expect(find.text('Choose light, dark or follow the system appearance.'), findsOneWidget);
    expect(find.text('Choose what happens when a torrent is double-clicked in the transfer list.'), findsOneWidget);

    await tester.tap(find.text('Compact rows'));
    await _pumpFor(tester, const Duration(milliseconds: 200));
    expect(find.text('1 unsaved change'), findsOneWidget);
    await tester.tap(find.text('Save 1 change'));
    await _pumpFor(tester, const Duration(milliseconds: 400));
    expect(find.text('vTorrent settings saved'), findsOneWidget);
    final savedApp = container.read(settingsProvider);
    expect(savedApp.compactRows, isTrue);
    expect(savedApp.detailsWidthFraction, closeTo(0.65, 0.0001));
    expect(savedApp.columnWidths['name'], closeTo(300, 0.01));
    expect(savedApp.lastProfileId, profile.id);

    // No App button remains in the rail; Options is the single settings home.
    expect(find.byKey(const ValueKey('rail-app')), findsNothing);

    // Tool dialogs from the rail.
    await tester.tap(find.byIcon(Icons.query_stats_rounded).first);
    await _pumpFor(tester, const Duration(milliseconds: 400));
    expect(find.text('Statistics'), findsOneWidget);
    expect(find.text('Transfer speed'), findsOneWidget);
    await tester.tap(find.text('Close').last);
    await _pumpFor(tester, const Duration(milliseconds: 300));

    await tester.tap(find.byIcon(Icons.cookie_outlined).first);
    await _pumpFor(tester, const Duration(milliseconds: 600));
    expect(find.text('Download cookies'), findsOneWidget);
    expect(find.text('tracker.example'), findsWidgets);
    await tester.tap(find.text('Close').last);
    await _pumpFor(tester, const Duration(milliseconds: 300));

    await tester.tap(find.byIcon(Icons.add_box_outlined).first);
    await _pumpFor(tester, const Duration(milliseconds: 600));
    expect(find.text('Torrent Creator'), findsWidgets);
    await tester.tap(find.text('Close').last);
    await _pumpFor(tester, const Duration(milliseconds: 300));

    await tester.tap(find.byIcon(Icons.info_outline_rounded).first);
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(find.text('About vTorrent'), findsOneWidget);
    expect(find.textContaining('qBittorrent'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });
  testWidgets('Cmd+, opens Options on the vTorrent tab', (tester) async {
    _setDesktopSurface(tester);
    final profile = Profile(id: 'home', name: 'Home server', baseUrl: 'http://127.0.0.1:$port', username: 'admin');
    final secrets = MemorySecretStore();
    await secrets.write(profile.id, const SecretBundle(password: 'adminadmin'));
    final boot = await _bootstrap([profile], AppSettings(lastProfileId: profile.id), secrets);

    await tester.pumpWidget(ProviderScope(overrides: [bootstrapProvider.overrideWithValue(boot)], child: const VTorrentApp()));
    await _pumpUntil(tester, find.text('ubuntu-24.04.3-desktop-amd64.iso'));
    await _pumpFor(tester, const Duration(milliseconds: 300));

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft, physicalKey: PhysicalKeyboardKey.metaLeft);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.comma, physicalKey: PhysicalKeyboardKey.comma);
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.comma);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await _pumpFor(tester, const Duration(milliseconds: 500));

    final container = ProviderScope.containerOf(tester.element(find.byType(VTorrentApp)), listen: false);
    expect(container.read(optionsTabProvider), 'app');
    expect(find.byKey(const ValueKey('options-tab-app')), findsOneWidget);
    expect(find.text('Alternate row colors'), findsOneWidget);
    expect(find.text('Confirm before shutting down qBittorrent'), findsOneWidget);

    // Reset defaults only edits the draft; structural settings are kept and
    // nothing is applied until Save.
    container.read(settingsProvider.notifier).patch((s) => s.copyWith(detailsWidthFraction: 0.7));
    await tester.tap(find.text('Reset defaults'));
    await _pumpFor(tester, const Duration(milliseconds: 250));
    expect(container.read(settingsProvider).detailsWidthFraction, closeTo(0.7, 0.0001));
    expect(find.textContaining('Save'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpFor(tester, const Duration(seconds: 2));
  });

  testWidgets('transfer table: no checkboxes, multi-select, keyboard navigation and drag-reorder', (tester) async {
    _setDesktopSurface(tester);
    final profile = Profile(id: 'home', name: 'Home server', baseUrl: 'http://127.0.0.1:$port', username: 'admin');
    final secrets = MemorySecretStore();
    await secrets.write(profile.id, const SecretBundle(password: 'adminadmin'));
    final boot = await _bootstrap([profile], AppSettings(lastProfileId: profile.id), secrets);

    await tester.pumpWidget(ProviderScope(overrides: [bootstrapProvider.overrideWithValue(boot)], child: const VTorrentApp()));
    await _pumpUntil(tester, find.text('ubuntu-24.04.3-desktop-amd64.iso'));
    await _pumpFor(tester, const Duration(milliseconds: 300));

    const ubuntu = 'ubuntu-24.04.3-desktop-amd64.iso';
    const debian = 'debian-13.1.0-amd64-netinst.iso';
    const fedora = 'Fedora-Workstation-Live-42-1.4.x86_64.iso';
    const dune = 'Dune.Part.Two.2024.2160p.WEB-DL.DDP5.1.Atmos.DV.HDR.H.265-FLUX';
    const oppenheimer = 'Oppenheimer.2023.1080p.BluRay.x264-SPARKS';
    const lastRow = 'Live.At.Pompeii.1972.Remaster.24bit.FLAC';

    final container = ProviderScope.containerOf(tester.element(find.byType(VTorrentApp)), listen: false);
    Set<String> selectedNames() {
      final session = container.read(sessionProvider);
      return session.selected.map((hash) => session.sync.torrents[hash]!.name).toSet();
    }

    String? focusedName() {
      final session = container.read(sessionProvider);
      return session.focusedHash == null ? null : session.sync.torrents[session.focusedHash]!.name;
    }

    // No checkbox column exists in the transfer list any more.
    final table = find.byKey(const ValueKey('transfers-table'));
    expect(table, findsOneWidget);
    expect(find.descendant(of: table, matching: find.byType(Checkbox)), findsNothing);
    expect(find.byKey(const ValueKey('transfers-header-name')), findsOneWidget);
    expect(tester.getSize(find.byKey(const ValueKey('transfers-row-0'))).height, closeTo(42, 0.01));
    // Every transfer-list value uses the same normal font weight.
    final transferRows = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('transfers-row-'));
    final transferTexts = tester.widgetList<Text>(find.descendant(of: transferRows, matching: find.byType(Text)));
    expect(transferTexts, isNotEmpty);
    for (final text in transferTexts) {
      expect(text.style?.fontWeight ?? FontWeight.w400, FontWeight.w400, reason: 'transfer value "${text.data}"');
    }

    // Single click selects one row.
    await tester.tap(find.text(ubuntu));
    await _pumpFor(tester, const Duration(milliseconds: 150));
    expect(selectedNames(), {ubuntu});
    expect(focusedName(), ubuntu);

    // Cmd-click toggles another row into the selection.
    await _tapWithModifier(tester, find.text(debian), LogicalKeyboardKey.metaLeft, PhysicalKeyboardKey.metaLeft);
    expect(selectedNames(), {ubuntu, debian});
    expect(focusedName(), debian);
    await _tapWithModifier(tester, find.text(ubuntu), LogicalKeyboardKey.metaLeft, PhysicalKeyboardKey.metaLeft);
    expect(selectedNames(), {debian});
    expect(focusedName(), ubuntu);

    // Shift-click selects the contiguous range from the anchor.
    await tester.tap(find.text(fedora));
    await _pumpFor(tester, const Duration(milliseconds: 120));
    await _tapWithModifier(tester, find.text(dune), LogicalKeyboardKey.shiftLeft, PhysicalKeyboardKey.shiftLeft);
    expect(selectedNames(), {fedora, dune});
    expect(focusedName(), dune);

    // Arrow keys move the single selection; Shift+Arrow extends from the anchor.
    await tester.tap(find.text(fedora));
    await _pumpFor(tester, const Duration(milliseconds: 120));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await _pumpFor(tester, const Duration(milliseconds: 120));
    expect(selectedNames(), {dune});
    expect(focusedName(), dune);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft, physicalKey: PhysicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft, physicalKey: PhysicalKeyboardKey.shiftLeft);
    await _pumpFor(tester, const Duration(milliseconds: 100));
    expect(selectedNames(), {dune, oppenheimer});
    expect(focusedName(), oppenheimer);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await _pumpFor(tester, const Duration(milliseconds: 100));
    expect(selectedNames(), {dune});
    expect(focusedName(), dune);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft, physicalKey: PhysicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft, physicalKey: PhysicalKeyboardKey.shiftLeft);
    await _pumpFor(tester, const Duration(milliseconds: 100));
    expect(selectedNames(), {fedora, dune});
    expect(focusedName(), fedora);
    expect(find.textContaining('2 selected'), findsOneWidget);

    // End jumps to the last visible row and selects it.
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await _pumpFor(tester, const Duration(milliseconds: 200));
    expect(selectedNames(), {lastRow});
    expect(focusedName(), lastRow);

    // Cmd+A selects every visible torrent.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft, physicalKey: PhysicalKeyboardKey.metaLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA, physicalKey: PhysicalKeyboardKey.keyA);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA, physicalKey: PhysicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft, physicalKey: PhysicalKeyboardKey.metaLeft);
    await _pumpFor(tester, const Duration(milliseconds: 150));
    expect(selectedNames().length, 18);

    // Drag the Size header onto the left half of Name to reorder the columns.
    final nameHeader = find.byKey(const ValueKey('transfers-header-name'));
    final sizeHeader = find.byKey(const ValueKey('transfers-header-size'));
    expect(tester.getTopLeft(sizeHeader).dx, greaterThan(tester.getTopLeft(nameHeader).dx));
    await tester.drag(sizeHeader, const Offset(-240, 0));
    await _pumpFor(tester, const Duration(milliseconds: 250));
    expect(tester.getTopLeft(sizeHeader).dx, lessThan(tester.getTopLeft(nameHeader).dx));
    expect(container.read(settingsProvider).columnOrder['transfers']!.take(2).toList(), ['size', 'name']);

    // Clicking a header still sorts after the drag-reorder gesture exists.
    await tester.tap(nameHeader);
    await _pumpFor(tester, const Duration(milliseconds: 200));
    expect(container.read(settingsProvider).sortField, 'name');
    expect(container.read(settingsProvider).sortAscending, isTrue);
    expect(find.descendant(of: table, matching: find.byIcon(Icons.arrow_upward_rounded)), findsOneWidget);

    // Dragging the right-edge resize handle still resizes the column.
    final widthBefore = tester.getSize(sizeHeader).width;
    final sizeRect = tester.getRect(sizeHeader);
    await tester.dragFrom(Offset(sizeRect.right - 3, sizeRect.center.dy), const Offset(60, 0));
    await _pumpFor(tester, const Duration(milliseconds: 250));
    final widthAfter = tester.getSize(sizeHeader).width;
    expect(widthAfter, greaterThan(widthBefore + 20));
    expect(container.read(settingsProvider).columnWidths['size'], closeTo(widthAfter, 0.5));

    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpFor(tester, const Duration(milliseconds: 300));
  });

}
