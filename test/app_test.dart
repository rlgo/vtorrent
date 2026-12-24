import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vtorrent3/app.dart';
import 'package:vtorrent3/core/theme.dart';
import 'package:vtorrent3/data/local_store.dart';
import 'package:vtorrent3/data/qbt_client.dart';
import 'package:vtorrent3/models/profile.dart';
import 'package:vtorrent3/state/app_providers.dart';
import 'package:vtorrent3/widgets/common.dart';
import 'package:vtorrent3/widgets/data_table.dart';
import 'package:vtorrent3/widgets/logo.dart';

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

Future<void> _rightClickAt(WidgetTester tester, Offset position) async {
  final gesture = await tester.startGesture(position, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
  await gesture.up();
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
}

Future<void> _rightClick(WidgetTester tester, Finder finder) => _rightClickAt(tester, tester.getCenter(finder));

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
    expect(find.text('Big.Buck.Bunny.2008.2160p.60fps.Blender.Open.Movie'), findsOneWidget);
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

    // Compact top bar: stats show values only with their labels as tooltips;
    // alt speed is icon-only; the server selector is a flat 28px ghost trigger.
    expect(tester.getSize(find.byKey(const ValueKey('top-bar'))).height, closeTo(42, 0.01));
    expect(find.byKey(const ValueKey('header-stat-free')), findsNothing);
    expect(find.byKey(const ValueKey('header-stat-external-ip')), findsNothing);
    for (final entry in {
      'header-stat-download': 'Download',
      'header-stat-upload': 'Upload',
    }.entries) {
      final stat = find.byKey(ValueKey(entry.key));
      expect(stat, findsOneWidget, reason: entry.key);
      final tooltip = find.descendant(of: stat, matching: find.byType(Tooltip));
      expect(tooltip, findsOneWidget, reason: entry.key);
      expect(tester.widget<Tooltip>(tooltip).message, entry.value);
      expect(find.descendant(of: stat, matching: find.text(entry.value)), findsNothing, reason: '${entry.key} hides its label');
      final statValue = tester.widget<Text>(find.descendant(of: stat, matching: find.byType(Text)));
      expect(statValue.style?.fontWeight, FontWeight.w500, reason: '${entry.key} matches filter row weight');
    }
    final topBar = find.byKey(const ValueKey('top-bar'));
    final topBarSearch = find.byKey(const ValueKey('top-bar-search'));
    expect(topBarSearch, findsOneWidget);
    expect(tester.getTopRight(topBarSearch).dx, closeTo(tester.getTopRight(topBar).dx - 12, 0.6));
    final altSpeed = find.byKey(const ValueKey('header-alt-speed'));
    expect(altSpeed, findsOneWidget);
    // The action icons sit to the left of the rightmost stats group.
    expect(tester.getTopRight(altSpeed).dx, lessThan(tester.getTopLeft(find.byKey(const ValueKey('header-stat-download'))).dx));
    expect(find.descendant(of: altSpeed, matching: find.text('Alt speed')), findsNothing);
    expect(find.descendant(of: altSpeed, matching: find.byIcon(Icons.speed_rounded)), findsOneWidget);
    Tooltip altTooltip() => tester.widget<Tooltip>(find.ancestor(of: altSpeed, matching: find.byType(Tooltip)));
    String statTooltip(String key) => tester.widget<Tooltip>(
          find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Tooltip)),
        ).message!;
    Finder statLimitChip(String key) => find.byKey(ValueKey('$key-limit'));
    bool statLimited(String key) => statLimitChip(key).evaluate().isNotEmpty;
    expect(altTooltip().message, contains('OFF'));
    expect(statLimited('header-stat-download'), isFalse);
    expect(statLimited('header-stat-upload'), isFalse);
    expect(statTooltip('header-stat-download'), 'Download');
    expect(statTooltip('header-stat-upload'), 'Upload');
    await tester.tap(altSpeed);
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(altTooltip().message, contains('ON'));
    // Fake server's alternative limits are 10240 KiB/s, so both speeds show
    // the warning-coloured limit indicator while alt mode is active.
    expect(statLimited('header-stat-download'), isTrue);
    expect(statLimited('header-stat-upload'), isTrue);
    expect(statTooltip('header-stat-download'), contains('Alternative limit 10 MiB/s'));
    expect(statTooltip('header-stat-download'), contains('Alt speed active'));
    expect(statTooltip('header-stat-upload'), contains('Alternative limit 10 MiB/s'));
    expect(find.descendant(of: statLimitChip('header-stat-download'), matching: find.text('limit 10 MiB/s')), findsOneWidget);
    expect(find.descendant(of: statLimitChip('header-stat-upload'), matching: find.text('limit 10 MiB/s')), findsOneWidget);
    await tester.tap(altSpeed);
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(altTooltip().message, contains('OFF'));
    expect(statLimited('header-stat-download'), isFalse);
    expect(statLimited('header-stat-upload'), isFalse);

    // Header order: title, server selector, then the left-aligned transfer
    // buttons, Pause/Resume after Remove, global controls, stats, search last.
    final pauseSession = find.byTooltip('Pause session (all transfers)');
    final speedLimitsButton = find.byTooltip('Speed limits');
    expect(pauseSession, findsOneWidget);
    expect(speedLimitsButton, findsOneWidget);
    final serverSelector = find.byKey(const ValueKey('server-selector'));
    expect(tester.getTopLeft(serverSelector).dx, lessThan(tester.getTopLeft(find.byKey(const ValueKey('toolbar-filters-toggle'))).dx));
    for (final pair in [
      ['toolbar-filters-toggle', 'toolbar-add'],
      ['toolbar-add', 'toolbar-start'],
      ['toolbar-start', 'toolbar-stop'],
      ['toolbar-stop', 'toolbar-remove'],
    ]) {
      expect(tester.getTopLeft(find.byKey(ValueKey(pair[0]))).dx, lessThan(tester.getTopLeft(find.byKey(ValueKey(pair[1]))).dx), reason: '${pair[0]} before ${pair[1]}');
    }
    expect(tester.getTopRight(find.byKey(const ValueKey('toolbar-remove'))).dx, lessThan(tester.getTopLeft(pauseSession).dx));
    expect(tester.getTopRight(pauseSession).dx, lessThan(tester.getTopLeft(altSpeed).dx));
    expect(tester.getTopLeft(altSpeed).dx, lessThan(tester.getTopLeft(speedLimitsButton).dx));
    expect(tester.getTopRight(speedLimitsButton).dx, lessThan(tester.getTopLeft(find.byKey(const ValueKey('header-stat-download'))).dx));
    expect(tester.getTopRight(find.byKey(const ValueKey('header-stat-upload'))).dx, lessThan(tester.getTopLeft(topBarSearch).dx));

    // Alt speed has the same visible hover treatment as the Pause/Resume icon
    // button (a local Material renders the InkWell hover above the top bar).
    final altInk = tester.widget<InkWell>(altSpeed);
    final pauseInk = tester.widget<InkWell>(find.descendant(of: pauseSession, matching: find.byType(InkWell)));
    expect(altInk.hoverColor, pauseInk.hoverColor);
    expect(altInk.hoverColor, isNot(Colors.transparent));
    expect(find.ancestor(of: altSpeed, matching: find.byType(Material)), findsWidgets);

    // Speed stats use a fixed outer slot, so polling changes do not shift the
    // stats or adjacent header actions.
    for (final key in ['header-stat-download', 'header-stat-upload']) {
      expect(find.byKey(ValueKey('$key-value')), findsOneWidget, reason: '$key value text');
    }
    final stableKeys = ['header-stat-download', 'header-stat-upload', 'header-alt-speed', 'top-bar-search'];
    final stableX = {for (final key in stableKeys) key: tester.getTopLeft(find.byKey(ValueKey(key))).dx};
    await _pumpFor(tester, const Duration(seconds: 3));
    for (final key in stableKeys) {
      expect(tester.getTopLeft(find.byKey(ValueKey(key))).dx, closeTo(stableX[key]!, 0.01), reason: '$key stays put when speeds change');
    }

    expect(serverSelector, findsOneWidget);
    expect(tester.getSize(serverSelector).height, closeTo(28, 0.01));
    final serverSelectorMaterial = tester.widget<Material>(find.descendant(of: serverSelector, matching: find.byType(Material)));
    expect(serverSelectorMaterial.color, Colors.transparent);
    expect((serverSelectorMaterial.shape! as RoundedRectangleBorder).side, BorderSide.none);

    // Speed limits dialog configures both global and alternative limits.
    await tester.tap(speedLimitsButton);
    await _pumpUntil(tester, find.byKey(const ValueKey('speed-limit-dl')));
    expect(find.text('Speed limits'), findsOneWidget);
    expect(find.text('GLOBAL LIMITS'), findsOneWidget);
    expect(find.text('ALTERNATIVE LIMITS'), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('speed-limit-alt-dl'))).controller!.text, '10240');
    expect(tester.widget<TextField>(find.byKey(const ValueKey('speed-limit-alt-up'))).controller!.text, '10240');
    await tester.enterText(find.byKey(const ValueKey('speed-limit-dl')), '2048');
    await tester.enterText(find.byKey(const ValueKey('speed-limit-up')), '512');
    await tester.enterText(find.byKey(const ValueKey('speed-limit-alt-dl')), '1024');
    await tester.enterText(find.byKey(const ValueKey('speed-limit-alt-up')), '256');
    await tester.tap(find.text('Apply limits'));
    await _pumpFor(tester, const Duration(milliseconds: 700));
    expect(find.byKey(const ValueKey('speed-limit-dl')), findsNothing);
    expect(statLimited('header-stat-download'), isTrue);
    expect(statLimited('header-stat-upload'), isTrue);
    expect(statTooltip('header-stat-download'), contains('Global limit 2.0 MiB/s'));
    expect(statTooltip('header-stat-upload'), contains('Global limit 512 KiB/s'));
    expect(find.descendant(of: statLimitChip('header-stat-download'), matching: find.text('limit 2.0 MiB/s')), findsOneWidget);
    expect(find.descendant(of: statLimitChip('header-stat-upload'), matching: find.text('limit 512 KiB/s')), findsOneWidget);
    // The limit chip hugs the actual speed text rather than the end of a fixed
    // value slot, and the fixed outer stat width keeps actions stable.
    for (final key in ['header-stat-download', 'header-stat-upload']) {
      final valueRight = tester.getTopRight(find.byKey(ValueKey('$key-value'))).dx;
      final chipLeft = tester.getTopLeft(statLimitChip(key)).dx;
      expect(chipLeft - valueRight, closeTo(6, 0.8), reason: '$key chip is adjacent to speed');
    }
    final limitedX = {for (final key in stableKeys) key: tester.getTopLeft(find.byKey(ValueKey(key))).dx};
    await _pumpFor(tester, const Duration(seconds: 2));
    for (final key in stableKeys) {
      expect(tester.getTopLeft(find.byKey(ValueKey(key))).dx, closeTo(limitedX[key]!, 0.01), reason: '$key stays put while limited');
    }

    // Switching alt mode swaps the indicators to the alternative limits.
    await tester.tap(altSpeed);
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(statLimited('header-stat-download'), isTrue);
    expect(statLimited('header-stat-upload'), isTrue);
    expect(statTooltip('header-stat-download'), contains('Alternative limit 1.0 MiB/s'));
    expect(statTooltip('header-stat-upload'), contains('Alternative limit 256 KiB/s'));
    expect(find.descendant(of: statLimitChip('header-stat-download'), matching: find.text('limit 1.0 MiB/s')), findsOneWidget);
    expect(find.descendant(of: statLimitChip('header-stat-upload'), matching: find.text('limit 256 KiB/s')), findsOneWidget);
    await tester.tap(altSpeed);
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(statTooltip('header-stat-download'), contains('Global limit 2.0 MiB/s'));

    // Reopening the dialog shows the saved values.
    await tester.tap(speedLimitsButton);
    await _pumpUntil(tester, find.byKey(const ValueKey('speed-limit-dl')));
    expect(tester.widget<TextField>(find.byKey(const ValueKey('speed-limit-dl'))).controller!.text, '2048');
    expect(tester.widget<TextField>(find.byKey(const ValueKey('speed-limit-up'))).controller!.text, '512');
    expect(tester.widget<TextField>(find.byKey(const ValueKey('speed-limit-alt-dl'))).controller!.text, '1024');
    expect(tester.widget<TextField>(find.byKey(const ValueKey('speed-limit-alt-up'))).controller!.text, '256');
    await tester.tap(find.text('Cancel'));
    await _pumpFor(tester, const Duration(milliseconds: 300));

    // The second top bar is merged into the main top bar; the transfer list
    // sits on the same panel surface as the Trackers / Peers tables.
    final topBarDecoration = tester.widget<Container>(find.byKey(const ValueKey('top-bar'))).decoration! as BoxDecoration;
    expect(find.byKey(const ValueKey('transfers-toolbar')), findsNothing);
    expect(find.ancestor(of: find.byKey(const ValueKey('toolbar-add')), matching: find.byKey(const ValueKey('top-bar'))), findsWidgets);
    expect(tester.widget<ColoredBox>(find.byKey(const ValueKey('transfers-table-surface'))).color, topBarDecoration.color);

    // Merged toolbar controls remain 28×28 icon-only with the sidebar toggle
    // first; Details / Filter / More / Columns buttons are gone.
    for (final key in ['toolbar-filters-toggle', 'toolbar-add', 'toolbar-start', 'toolbar-stop', 'toolbar-remove']) {
      final size = tester.getSize(find.byKey(ValueKey(key)));
      expect(size.width, closeTo(28, 0.01), reason: '$key width');
      expect(size.height, closeTo(28, 0.01), reason: '$key height');
      expect(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Text)), findsNothing, reason: '$key icon-only');
    }
    expect(find.byKey(const ValueKey('toolbar-details')), findsNothing);
    expect(find.byKey(const ValueKey('toolbar-more')), findsNothing);
    expect(find.byKey(const ValueKey('toolbar-columns')), findsNothing);
    final addCenterY = tester.getCenter(find.byKey(const ValueKey('toolbar-add'))).dy;
    for (final key in ['toolbar-filters-toggle', 'toolbar-start', 'toolbar-stop', 'toolbar-remove']) {
      expect(tester.getCenter(find.byKey(ValueKey(key))).dy, closeTo(addCenterY, 0.01), reason: '$key vertical alignment');
    }
    expect(tester.getTopLeft(find.byKey(const ValueKey('toolbar-filters-toggle'))).dx, lessThan(tester.getTopLeft(find.byKey(const ValueKey('toolbar-add'))).dx));
    final toolbarSearch = find.byKey(const ValueKey('top-bar-search'));
    final searchSize = tester.getSize(toolbarSearch);
    expect(searchSize.width, closeTo(200, 0.01));
    expect(searchSize.height, closeTo(30, 0.01));

    // Footer: versions are centred; sync icon + time, Free disk and External
    // IP are right-aligned, with External IP flush against the right padding.
    final footer = find.byKey(const ValueKey('transfers-footer'));
    final footerVersion = find.byKey(const ValueKey('footer-version-stats'));
    expect(footerVersion, findsOneWidget);
    final footerVersionText = tester.widget<Text>(footerVersion).data ?? '';
    expect(footerVersionText, contains('qBittorrent'));
    expect(footerVersionText, contains('Web API'));
    expect(tester.getCenter(footerVersion).dx, closeTo(tester.getCenter(footer).dx, 0.6));
    final footerSynced = find.byKey(const ValueKey('footer-synced'));
    expect(footerSynced, findsOneWidget);
    expect(find.descendant(of: footerSynced, matching: find.byIcon(Icons.sync_rounded)), findsOneWidget);
    final syncedTooltip = tester.widget<Tooltip>(find.ancestor(of: footerSynced, matching: find.byType(Tooltip)));
    expect(syncedTooltip.message, contains('Synced at'));
    expect(find.descendant(of: footer, matching: find.text('Synced')), findsNothing);
    final footerFree = find.byKey(const ValueKey('footer-free-disk'));
    final footerIp = find.byKey(const ValueKey('footer-external-ip'));
    expect(footerFree, findsOneWidget);
    expect(footerIp, findsOneWidget);
    expect(find.descendant(of: footerFree, matching: find.byIcon(Icons.storage_rounded)), findsOneWidget);
    expect(find.descendant(of: footerIp, matching: find.byIcon(Icons.public_rounded)), findsOneWidget);
    expect(find.descendant(of: footerIp, matching: find.text('203.0.113.42')), findsOneWidget);
    expect(tester.getTopRight(footerSynced).dx, lessThan(tester.getTopLeft(footerFree).dx));
    expect(tester.getTopRight(footerFree).dx, lessThan(tester.getTopLeft(footerIp).dx));
    expect(tester.getTopRight(footerIp).dx, closeTo(tester.getTopRight(footer).dx - 12, 0.6));

    // Left rail geometry: every item is an icon-only 38×38 pill centered in
    // the compact 46 px rail, with a 42 px vertical footprint (38 + 2×2 margins).
    const railItems = {
      'rail-transfers': ('Transfers', 'Transfers'),
      'rail-search': ('Search', 'Search'),
      'rail-rss': ('RSS', 'RSS'),
      'rail-log': ('Log', 'Log'),
      'rail-create': ('Create', 'Torrent Creator'),
      'rail-stats': ('Stats', 'Statistics'),
      'rail-cookies': ('Cookies', 'Manage download cookies'),
      'rail-options': ('Options', 'qBittorrent'),
      'rail-about': ('About', 'About vTorrent'),
    };
    for (final entry in railItems.entries) {
      final key = entry.key;
      final button = find.byKey(ValueKey(key));
      final pill = find.descendant(of: button, matching: find.byType(Material));
      final size = tester.getSize(pill);
      expect(size.width, closeTo(38, 0.01), reason: '$key width');
      expect(size.height, closeTo(38, 0.01), reason: '$key height');
      expect(tester.getCenter(pill).dx, closeTo(23, 0.01), reason: '$key horizontal center');
      // Tab labels are removed; names remain available through hover tooltips.
      expect(find.descendant(of: button, matching: find.text(entry.value.$1)), findsNothing, reason: '$key hides its label');
      final tooltip = tester.widget<Tooltip>(find.descendant(of: button, matching: find.byType(Tooltip)));
      expect(tooltip.message, contains(entry.value.$2), reason: '$key tooltip');
    }
    // The selected rail item is completely static on hover; inactive items get
    // a clearly visible neutral hover tint distinct from the active pill.
    expect(find.byKey(const ValueKey('rail-logo')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('rail-logo')), matching: find.byType(Image)), findsOneWidget);
    final activeRailInk = tester.widget<InkWell>(find.descendant(of: find.byKey(const ValueKey('rail-transfers')), matching: find.byType(InkWell)));
    expect(activeRailInk.hoverColor, Colors.transparent);
    expect(activeRailInk.splashColor, Colors.transparent);
    final inactiveRailInk = tester.widget<InkWell>(find.descendant(of: find.byKey(const ValueKey('rail-search')), matching: find.byType(InkWell)));
    expect(inactiveRailInk.hoverColor, isNotNull);
    expect(inactiveRailInk.hoverColor, isNot(Colors.transparent));
    expect(inactiveRailInk.hoverColor!.a, greaterThan(0.05));
    expect(inactiveRailInk.hoverColor, isNot(activeRailInk.hoverColor));
    for (final group in [
      ['rail-transfers', 'rail-search', 'rail-rss', 'rail-log'],
      ['rail-create', 'rail-stats', 'rail-cookies'],
      ['rail-options', 'rail-about'],
    ]) {
      final ys = group.map((key) => tester.getCenter(find.byKey(ValueKey(key))).dy).toList();
      for (var i = 1; i < ys.length; i++) {
        expect(ys[i] - ys[i - 1], closeTo(42, 0.01), reason: '${group[i]} vertical rhythm');
      }
    }

    // Right-clicking a transfer column header opens the checkbox column menu
    // with every column toggleable (not just the old optional columns).
    final settingsContainer = ProviderScope.containerOf(tester.element(find.byType(VTorrentApp)), listen: false);
    await _rightClick(tester, find.byKey(const ValueKey('transfers-header-size')));
    final columnMenu = find.byKey(const ValueKey('app-context-menu'));
    expect(columnMenu, findsOneWidget);
    for (final label in ['Name', 'Size', 'Progress', 'Status', 'Down', 'Up', 'Save path']) {
      expect(find.descendant(of: columnMenu, matching: find.text(label)), findsOneWidget, reason: 'column menu $label');
    }
    expect(find.descendant(of: columnMenu, matching: find.byIcon(Icons.check_box_rounded)), findsWidgets);
    expect(find.descendant(of: columnMenu, matching: find.byIcon(Icons.check_box_outline_blank_rounded)), findsWidgets);
    // Toggle a non-optional core column off, then restore it from another header.
    await tester.tap(find.descendant(of: columnMenu, matching: find.text('Size')));
    await _pumpFor(tester, const Duration(milliseconds: 200));
    expect(columnMenu, findsNothing);
    expect(find.byKey(const ValueKey('transfers-header-size')), findsNothing);
    expect(settingsContainer.read(settingsProvider).hiddenColumns, contains('size'));
    await _rightClick(tester, find.byKey(const ValueKey('transfers-header-name')));
    expect(columnMenu, findsOneWidget);
    await tester.tap(find.descendant(of: columnMenu, matching: find.text('Size')));
    await _pumpFor(tester, const Duration(milliseconds: 200));
    expect(columnMenu, findsNothing);
    expect(find.byKey(const ValueKey('transfers-header-size')), findsOneWidget);
    expect(settingsContainer.read(settingsProvider).hiddenColumns, isNot(contains('size')));
    // Right-clicking a header opens the column menu without changing sort.
    expect(settingsContainer.read(settingsProvider).sortField, 'added_on');
    expect(settingsContainer.read(settingsProvider).sortAscending, isFalse);

    await tester.tap(find.text('Home server'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Manage connections…'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Manage connections…'), findsNothing);

    // Sidebar filters by category, search narrows the list and clear restores it.
    // The FILTERS header is gone; the list starts directly with Statuses and
    // never shifts when Clear becomes available in the toolbar.
    final allRowTop = tester.getTopLeft(find.text('All')).dy;
    expect(find.byKey(const ValueKey('sidebar-filter-header')), findsNothing);
    expect(find.text('FILTERS'), findsNothing);
    expect(find.byKey(const ValueKey('toolbar-clear-filters')), findsNothing);

    // Transfer column headers use the same crisp font styling as the filter
    // status rows (All, Downloading, Seeding, …).
    final headerNameText = tester.widget<Text>(find.descendant(of: find.byKey(const ValueKey('transfers-header-size')), matching: find.byType(Text)));
    final statusRowText = tester.widget<Text>(find.descendant(of: find.byKey(const ValueKey('filter-status-downloading')), matching: find.text('Downloading')));
    expect(headerNameText.style?.fontSize, 12.5);
    expect(headerNameText.style?.fontSize, statusRowText.style?.fontSize);
    expect(headerNameText.style?.fontWeight, FontWeight.w500);
    expect(headerNameText.style?.fontWeight, statusRowText.style?.fontWeight);
    expect(headerNameText.style?.letterSpacing, isNull);
    expect(headerNameText.style?.color, statusRowText.style?.color);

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
    expect(find.text('Big.Buck.Bunny.2008.2160p.60fps.Blender.Open.Movie'), findsNothing);
    expect(find.byKey(const ValueKey('toolbar-clear-filters')), findsOneWidget);
    expect(tester.getTopLeft(find.text('All')).dy, closeTo(allRowTop, 0.01));

    // Collapsing Categories keeps the filter active and shows the summary.
    await tester.tap(find.byKey(const ValueKey('filter-section-categories')));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byKey(const ValueKey('filter-category-Linux')), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('filter-section-categories')), matching: find.text('Linux')), findsOneWidget);

    // The whole sidebar collapses completely (no strip) via the toolbar toggle
    // and expands again; filters survive both transitions.
    final expandedSidebarWidth = tester.getSize(find.byKey(const ValueKey('filter-sidebar'))).width;
    final tableWidthExpanded = tester.getSize(find.byKey(const ValueKey('transfers-table'))).width;
    // The sidebar toggle uses the active/selected styling while expanded.
    expect(tester.widget<AppIconButton>(find.byKey(const ValueKey('toolbar-filters-toggle'))).active, isTrue);
    await tester.tap(find.byKey(const ValueKey('toolbar-filters-toggle')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<AppIconButton>(find.byKey(const ValueKey('toolbar-filters-toggle'))).active, isFalse);
    expect(find.byKey(const ValueKey('filter-sidebar')), findsNothing);
    expect(find.byKey(const ValueKey('filter-sidebar-collapsed')), findsNothing);
    expect(tester.getSize(find.byKey(const ValueKey('transfers-table'))).width, greaterThan(tableWidthExpanded + 100));
    expect(find.text('debian-13.1.0-amd64-netinst.iso'), findsOneWidget);
    expect(find.text('Big.Buck.Bunny.2008.2160p.60fps.Blender.Open.Movie'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('toolbar-filters-toggle')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('filter-sidebar')), findsOneWidget);
    expect(tester.widget<AppIconButton>(find.byKey(const ValueKey('toolbar-filters-toggle'))).active, isTrue);
    expect(tester.getSize(find.byKey(const ValueKey('filter-sidebar'))).width, closeTo(expandedSidebarWidth, 0.5));
    expect(find.byKey(const ValueKey('toolbar-clear-filters')), findsOneWidget);

    // Dragging the sidebar handle resizes and persists; double-click resets to 14%.
    final container = ProviderScope.containerOf(tester.element(find.byType(VTorrentApp)), listen: false);
    final filterHandle = find.byKey(const ValueKey('filter-resize-handle'));
    await tester.drag(filterHandle, const Offset(160, 0));
    await tester.pump(const Duration(milliseconds: 200));
    final resized = container.read(settingsProvider).filterSidebarFraction;
    expect(resized, greaterThan(0.18));
    expect(resized, lessThanOrEqualTo(0.32));
    expect(tester.getSize(find.byKey(const ValueKey('filter-sidebar'))).width, closeTo(1394 * resized, 1.0));
    await tester.tap(filterHandle);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(filterHandle);
    await tester.pump(const Duration(milliseconds: 250));
    expect(container.read(settingsProvider).filterSidebarFraction, closeTo(0.14, 0.001));
    expect(tester.getSize(find.byKey(const ValueKey('filter-sidebar'))).width, closeTo(expandedSidebarWidth, 0.5));

    final searchField = find.byKey(const ValueKey('top-bar-search'));
    final searchKeycap = find.byKey(const ValueKey('top-bar-search-keycap'));
    expect(searchKeycap, findsOneWidget);
    expect(find.byKey(const ValueKey('top-bar-search-clear')), findsNothing);
    expect(find.byKey(const ValueKey('top-bar-search-hint')), findsOneWidget);
    expect(tester.getSize(searchKeycap).width, closeTo(16, 0.01));
    expect(tester.getSize(searchKeycap).height, closeTo(16, 0.01));
    final keycapFieldRect = tester.getRect(searchField);
    final keycapRect = tester.getRect(searchKeycap);
    expect(keycapRect.top, greaterThan(keycapFieldRect.top + 2));
    expect(keycapRect.bottom, lessThan(keycapFieldRect.bottom - 2));
    expect(keycapRect.right, lessThan(keycapFieldRect.right - 3));
    expect(keycapRect.left, greaterThan(keycapFieldRect.left));
    expect(find.descendant(of: searchKeycap, matching: find.text('/')), findsOneWidget);
    final slashText = tester.widget<Text>(find.descendant(of: searchKeycap, matching: find.text('/')));
    expect(slashText.style?.fontFamily, 'Menlo');
    expect(slashText.style?.fontStyle, FontStyle.italic);
    expect(find.textContaining('Type', findRichText: true), findsOneWidget);
    expect(find.textContaining('to search', findRichText: true), findsOneWidget);
    await tester.enterText(searchField, 'ubuntu');
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('ubuntu-24.04.3-desktop-amd64.iso'), findsOneWidget);
    expect(find.text('debian-13.1.0-amd64-netinst.iso'), findsNothing);
    expect(tester.getTopLeft(find.text('All')).dy, closeTo(allRowTop, 0.01));
    final searchClear = find.byKey(const ValueKey('top-bar-search-clear'));
    expect(searchClear, findsOneWidget);
    expect(tester.getSize(searchClear).width, closeTo(22, 0.01));
    expect(tester.getSize(searchClear).height, closeTo(22, 0.01));
    final searchRect = tester.getRect(searchField);
    final searchClearRect = tester.getRect(searchClear);
    expect(searchClearRect.top, greaterThan(searchRect.top + 2));
    expect(searchClearRect.bottom, lessThan(searchRect.bottom - 2));
    expect(searchClearRect.right, lessThan(searchRect.right - 2));
    expect(searchClearRect.left, greaterThan(searchRect.left));
    await tester.tap(searchClear);
    await tester.pump(const Duration(milliseconds: 150));
    expect(container.read(transfersUiProvider).query, isEmpty);
    expect(find.byKey(const ValueKey('top-bar-search-clear')), findsNothing);
    expect(find.byKey(const ValueKey('top-bar-search-keycap')), findsOneWidget);
    expect(find.text('debian-13.1.0-amd64-netinst.iso'), findsOneWidget);

    await tester.enterText(searchField, 'ubuntu');
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tap(find.byKey(const ValueKey('toolbar-clear-filters')));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Big.Buck.Bunny.2008.2160p.60fps.Blender.Open.Movie'), findsOneWidget);
    expect(find.byKey(const ValueKey('toolbar-clear-filters')), findsNothing);
    expect(tester.getTopLeft(find.text('All')).dy, closeTo(allRowTop, 0.01));

    // Open the details panel with a double click and browse its tabs.
    await tester.tap(find.text('ubuntu-24.04.3-desktop-amd64.iso'));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(find.text('ubuntu-24.04.3-desktop-amd64.iso'));
    await _pumpFor(tester, const Duration(milliseconds: 800));
    expect(find.text('Trackers'), findsOneWidget);

    // Pieces include the downloaded piece count; clicking an info hash copies it.
    final piecesFinder = find.textContaining(RegExp(r'\d+ × .* \(have \d+\)'));
    expect(piecesFinder, findsOneWidget);
    final ubuntuTorrent = container.read(sessionProvider).sync.torrents.values.firstWhere((t) => t.name == 'ubuntu-24.04.3-desktop-amd64.iso');
    await tester.tap(find.byKey(const ValueKey('infohash-v1')));
    await tester.pump(const Duration(milliseconds: 150));
    expect(copiedText, ubuntuTorrent.infohashV1);
    expect(find.text('Info hash v1 copied'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('infohash-v2')));
    await tester.pump(const Duration(milliseconds: 150));
    expect(copiedText, ubuntuTorrent.infohashV2);
    expect(find.text('Info hash v2 copied'), findsOneWidget);
    // General values and the Piece map heading use normal (unbold) weight.
    final piecesValueText = tester.widget<Text>(piecesFinder);
    expect(piecesValueText.style?.fontWeight, FontWeight.w400);
    final hashValueText = tester.widget<Text>(find.descendant(of: find.byKey(const ValueKey('infohash-v1')), matching: find.byType(Text)));
    expect(hashValueText.style?.fontWeight, FontWeight.w400);

    // The piece map now lives at the bottom of General as a grid of
    // individual squares.
    final generalScrollable = find.descendant(of: find.byKey(const ValueKey('details-panel')), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.byKey(const ValueKey('piece-map-section')), 300, scrollable: generalScrollable);
    await tester.pump(const Duration(milliseconds: 150));
    final pieceSection = find.byKey(const ValueKey('piece-map-section'));
    expect(pieceSection, findsOneWidget);
    expect(find.text('Piece map'), findsOneWidget);
    expect(tester.widget<Text>(find.text('Piece map')).style?.fontWeight, FontWeight.w400);
    for (final legend in ['Done', 'Downloading', 'Missing']) {
      expect(find.descendant(of: pieceSection, matching: find.text(legend)), findsOneWidget, reason: 'piece legend $legend');
    }
    final pieceGrid = find.byKey(const ValueKey('piece-map-grid'));
    expect(pieceGrid, findsOneWidget);
    final pieceGridSize = tester.getSize(pieceGrid);
    expect(pieceGridSize.height, greaterThan(40), reason: 'piece map is a multi-row grid');
    // Done and Downloading colours are slightly lightened only in the piece map.
    final palette = Theme.of(tester.element(pieceSection)).extension<AppPalette>()!;
    Color legendColor(String key) {
      final dot = find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Container));
      return (tester.widget<Container>(dot).decoration! as BoxDecoration).color!;
    }
    expect(legendColor('piece-legend-done'), Color.lerp(palette.success, Colors.white, 0.22));
    expect(legendColor('piece-legend-downloading'), Color.lerp(palette.download, Colors.white, 0.22));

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
    // Copy magnet link uses the same link icon as the row context menu entry.
    expect(find.descendant(of: find.byTooltip('Copy magnet link'), matching: find.byIcon(Icons.link_rounded)), findsOneWidget);

    // The details drawer overlays the table at 50% of the Transfers page width
    // (page = 1440 window − 46 rail). Dragging clamps between 30% and 80%, and
    // double-clicking the handle resets to 50%.
    const pageWidth = 1440.0 - 46.0;
    double overlayWidth() => tester.getSize(find.byKey(const ValueKey('details-overlay'))).width;

    // The details panel is flat: no elevation shadow, only its left border.
    final detailsPanel = tester.widget<Container>(find.byKey(const ValueKey('details-panel')));
    final detailsPanelDecoration = detailsPanel.decoration! as BoxDecoration;
    expect(detailsPanelDecoration.boxShadow, isNull);
    expect(detailsPanelDecoration.border, isNotNull);
    expect(tester.widget<ColoredBox>(find.byKey(const ValueKey('transfers-table-surface'))).color, detailsPanelDecoration.color);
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
        expect(text.style?.fontFamily, isNull, reason: '$tableId value "${text.data}" uses the default font family');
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

    // Right-clicking a tracker header opens the checkbox column menu with all
    // tracker columns, including the width-hidden Message / Downloaded columns.
    await _rightClick(tester, find.byKey(const ValueKey('trackers-header-status')));
    final trackerColumnMenu = find.byKey(const ValueKey('app-context-menu'));
    expect(trackerColumnMenu, findsOneWidget);
    for (final label in ['Status', 'Tracker', 'Message', 'Tier', 'Seeds', 'Peers', 'Leeches', 'Downloaded']) {
      expect(find.descendant(of: trackerColumnMenu, matching: find.text(label)), findsOneWidget, reason: 'tracker column menu $label');
    }
    expect(find.descendant(of: trackerColumnMenu, matching: find.byIcon(Icons.check_box_rounded)), findsWidgets);
    expect(find.descendant(of: trackerColumnMenu, matching: find.byIcon(Icons.check_box_outline_blank_rounded)), findsWidgets);
    // Enable Message manually at the default 50% width, then hide it again.
    await tester.tap(find.descendant(of: trackerColumnMenu, matching: find.text('Message')));
    await _pumpFor(tester, const Duration(milliseconds: 250));
    expect(trackerColumnMenu, findsNothing);
    expect(find.byKey(const ValueKey('trackers-header-message')), findsOneWidget);
    expect(container.read(settingsProvider).visibleColumnsByTable['trackers'], contains('message'));
    await _rightClick(tester, find.byKey(const ValueKey('trackers-header-message')));
    expect(trackerColumnMenu, findsOneWidget);
    await tester.tap(find.descendant(of: trackerColumnMenu, matching: find.text('Message')));
    await _pumpFor(tester, const Duration(milliseconds: 250));
    expect(find.byKey(const ValueKey('trackers-header-message')), findsNothing);
    expect(container.read(settingsProvider).visibleColumnsByTable['trackers'], isNot(contains('message')));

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
    expect(find.text('Add tracker…'), findsOneWidget);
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

    // The inline add-tracker row is gone; right-clicking blank table space
    // opens the add-tracker context menu and dialog.
    expect(find.text('Add tracker URLs (one per line)'), findsNothing);
    final trackersRect = tester.getRect(trackersTable);
    await _rightClickAt(tester, Offset(trackersRect.center.dx, trackersRect.bottom - 40));
    final trackerBlankMenu = find.byKey(const ValueKey('app-context-menu'));
    expect(trackerBlankMenu, findsOneWidget);
    expect(find.descendant(of: trackerBlankMenu, matching: find.text('Add tracker…')), findsOneWidget);
    await tester.tap(find.descendant(of: trackerBlankMenu, matching: find.text('Add tracker…')));
    await _pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('Add trackers'), findsWidgets);
    expect(find.text('Tracker URLs'), findsOneWidget);
    await tester.tap(find.text('Cancel').last);
    await _pumpFor(tester, const Duration(milliseconds: 250));

    // Peers are shown as a sortable table without selection checkboxes.
    await tester.tap(find.byKey(const ValueKey('details-tab-peers')));
    await tester.pump(const Duration(milliseconds: 200));
    final peersTable = find.byKey(const ValueKey('peers-table'));
    expect(peersTable, findsOneWidget);
    expect(find.textContaining('qBittorrent/5.3.1'), findsWidgets);
    // Peer list has no header row: no count, Add button or refresh button.
    expect(find.textContaining('peers connected'), findsNothing);
    expect(find.byTooltip('Refresh peers'), findsNothing);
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
    expect(tester.widget<Text>(peerAddressText.first).style?.fontFamily, isNull);

    // Right-clicking a peer header opens the checkbox column menu; every peer
    // column can be toggled and the change persists.
    await _rightClick(tester, find.byKey(const ValueKey('peers-header-port')));
    final peerColumnMenu = find.byKey(const ValueKey('app-context-menu'));
    expect(peerColumnMenu, findsOneWidget);
    for (final label in peerHeaderLabels) {
      expect(find.descendant(of: peerColumnMenu, matching: find.text(label)), findsOneWidget, reason: 'peer column menu $label');
    }
    expect(find.descendant(of: peerColumnMenu, matching: find.byIcon(Icons.check_box_rounded)), findsWidgets);
    await tester.tap(find.descendant(of: peerColumnMenu, matching: find.text('Client')));
    await _pumpFor(tester, const Duration(milliseconds: 250));
    expect(peerColumnMenu, findsNothing);
    expect(find.byKey(const ValueKey('peers-header-client')), findsNothing);
    expect(container.read(settingsProvider).visibleColumnsByTable['peers'], isNot(contains('client')));
    await _rightClick(tester, find.byKey(const ValueKey('peers-header-country')));
    expect(peerColumnMenu, findsOneWidget);
    await tester.tap(find.descendant(of: peerColumnMenu, matching: find.text('Client')));
    await _pumpFor(tester, const Duration(milliseconds: 250));
    expect(find.byKey(const ValueKey('peers-header-client')), findsOneWidget);
    expect(container.read(settingsProvider).visibleColumnsByTable['peers'], contains('client'));

    // Peer actions live in the right-click menu; multi-selection is inherited
    // from the shared table and offers a bulk ban entry.
    expect(find.byTooltip('Ban this peer on the server'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('peers-row-0')));
    await tester.pump(const Duration(milliseconds: 100));
    await _tapWithModifier(tester, find.byKey(const ValueKey('peers-row-1')), LogicalKeyboardKey.shiftLeft, PhysicalKeyboardKey.shiftLeft);
    await _rightClick(tester, find.byKey(const ValueKey('peers-row-1')));
    expect(find.byKey(const ValueKey('app-context-menu')), findsOneWidget);
    expect(find.text('Copy address'), findsOneWidget);
    expect(find.text('Add peers…'), findsOneWidget);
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

    // Right-clicking blank space below the peer rows opens the Add peers menu.
    final peersRect = tester.getRect(peersTable);
    await _rightClickAt(tester, Offset(peersRect.center.dx, peersRect.bottom - 40));
    expect(menuFinder, findsOneWidget);
    expect(find.descendant(of: menuFinder, matching: find.text('Add peers…')), findsOneWidget);
    await tester.tap(find.descendant(of: menuFinder, matching: find.text('Add peers…')));
    await _pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('Peer addresses'), findsOneWidget);
    await tester.tap(find.text('Cancel').last);
    await _pumpFor(tester, const Duration(milliseconds: 250));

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
    // Web seeds use the shared table without an inline add row; the empty area
    // is right-clickable to add web seeds.
    expect(find.text('Add web seed URLs (http:// or https://)'), findsNothing);
    expect(find.byKey(const ValueKey('web-seeds-table')), findsOneWidget);
    final webSeedsRect = tester.getRect(find.byKey(const ValueKey('web-seeds-table')));
    await _rightClickAt(tester, webSeedsRect.center);
    final webSeedMenu = find.byKey(const ValueKey('app-context-menu'));
    expect(webSeedMenu, findsOneWidget);
    expect(find.descendant(of: webSeedMenu, matching: find.text('Add web seed…')), findsOneWidget);
    await tester.tap(find.descendant(of: webSeedMenu, matching: find.text('Add web seed…')));
    await _pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('Add web seeds'), findsWidgets);
    expect(find.text('Web seed URLs'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'https://mirror.example/ubuntu.iso');
    await tester.tap(find.text('Add web seeds').last);
    await _pumpFor(tester, const Duration(milliseconds: 600));
    expect(find.text('No web seeds'), findsNothing);
    expect(find.text('https://mirror.example/ubuntu.iso'), findsOneWidget);
    // Row context menu offers Copy URL, Add web seed… and Remove web seed.
    await _rightClick(tester, find.byKey(const ValueKey('web-seeds-row-0')));
    expect(find.descendant(of: webSeedMenu, matching: find.text('Copy URL')), findsOneWidget);
    expect(find.descendant(of: webSeedMenu, matching: find.text('Add web seed…')), findsOneWidget);
    expect(find.descendant(of: webSeedMenu, matching: find.text('Remove web seed')), findsOneWidget);
    await tester.tap(find.descendant(of: webSeedMenu, matching: find.text('Remove web seed')));
    await _pumpFor(tester, const Duration(milliseconds: 600));
    expect(find.text('No web seeds'), findsOneWidget);

    // Close details, select a torrent and stop it via the toolbar.
    await tester.tap(find.byTooltip('Close details'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Piece map'), findsNothing);

    // Reopen with a double click, then verify Esc dismisses the overlay.
    await tester.tap(find.text('ubuntu-24.04.3-desktop-amd64.iso'));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.text('ubuntu-24.04.3-desktop-amd64.iso'));
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('details-overlay')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byKey(const ValueKey('details-overlay')), findsNothing);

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
    await tester.tap(find.byKey(const ValueKey('toolbar-stop')));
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
    await tester.tap(find.byKey(const ValueKey('toolbar-add')));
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
    await tester.tap(find.byKey(const ValueKey('toolbar-remove')));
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
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const ValueKey('toolbar-add')), findsNothing);
    expect(find.byKey(const ValueKey('toolbar-filters-toggle')), findsNothing);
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
    // Execution log uses the shared AppDataTable with sortable headers.
    final logTable = find.byKey(const ValueKey('log-table'));
    expect(logTable, findsOneWidget);
    for (final id in ['time', 'level', 'message']) {
      expect(find.byKey(ValueKey('log-main-header-$id')), findsOneWidget, reason: 'log header $id');
    }
    expect(tester.getSize(find.byKey(const ValueKey('log-main-row-0'))).height, closeTo(32, 0.01));
    expect(find.descendant(of: logTable, matching: find.byIcon(Icons.arrow_downward_rounded)), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('log-main-header-level')));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.descendant(of: logTable, matching: find.byIcon(Icons.arrow_upward_rounded)), findsOneWidget);
    final logRows = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('log-main-row-'));
    final logTexts = tester.widgetList<Text>(find.descendant(of: logRows, matching: find.byType(Text)));
    expect(logTexts, isNotEmpty);
    for (final text in logTexts) {
      expect(text.style?.fontWeight ?? FontWeight.w400, FontWeight.w400, reason: 'log value "${text.data}"');
    }
    await tester.tap(find.text('Blocked IPs'));
    await _pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('198.51.100.100'), findsOneWidget);
    final peerLogTable = find.byKey(const ValueKey('log-peers-table'));
    expect(peerLogTable, findsOneWidget);
    for (final id in ['time', 'ip', 'reason']) {
      expect(find.byKey(ValueKey('log-peers-header-$id')), findsOneWidget, reason: 'blocked peer header $id');
    }
    expect(tester.getSize(find.byKey(const ValueKey('log-peers-row-0'))).height, closeTo(32, 0.01));
    final blockedIpText = tester.widget<Text>(find.descendant(of: peerLogTable, matching: find.text('198.51.100.100')));
    expect(blockedIpText.style?.fontWeight, FontWeight.w400);
    final peerLogRows = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('log-peers-row-'));
    final peerLogTexts = tester.widgetList<Text>(find.descendant(of: peerLogRows, matching: find.byType(Text)));
    expect(peerLogTexts, isNotEmpty);
    for (final text in peerLogTexts) {
      expect(text.style?.fontWeight ?? FontWeight.w400, FontWeight.w400, reason: 'blocked peer value "${text.data}"');
    }

    // Preferences page: loads server values and saves a changed scalar.
    await tester.tap(find.byKey(const ValueKey('rail-options')));
    await _pumpUntil(tester, find.text('Default save path'));
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(find.text('Add torrents in stopped state'), findsWidgets);
    // Setting counts are removed from both the tab sidebars and content headers.
    expect(find.byWidgetPredicate((w) => w is Text && RegExp(r'^\d+ settings$').hasMatch(w.data ?? '')), findsNothing);
    final behaviorTab = find.byKey(const ValueKey('options-tab-behavior'));
    expect(find.descendant(of: behaviorTab, matching: find.byWidgetPredicate((w) => w is Text && RegExp(r'^\d+$').hasMatch(w.data ?? ''))), findsNothing);
    final appSidebarTab = find.byKey(const ValueKey('options-tab-app'));
    expect(find.descendant(of: appSidebarTab, matching: find.text('Local')), findsNothing);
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
    expect(find.byKey(const ValueKey('options-vtorrent-logo')), findsOneWidget);
    expect(find.descendant(of: appSidebarTab, matching: find.byType(VTorrentLogo)), findsOneWidget);
    // The vTorrent tab keeps its content pill but uses OS-agnostic wording.
    expect(find.text('Local · this machine'), findsOneWidget);
    expect(find.textContaining('stored on this machine'), findsOneWidget);
    expect(find.textContaining('this Mac'), findsNothing);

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
    expect(find.byKey(const ValueKey('about-dialog-logo')), findsOneWidget);
    expect(find.byKey(const ValueKey('about-logo')), findsOneWidget);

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
    const dune = 'Big.Buck.Bunny.2008.2160p.60fps.Blender.Open.Movie';
    const oppenheimer = 'Tears.of.Steel.2012.1080p.Blender.Open.Movie';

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
    final lastVisible = focusedName();
    expect(lastVisible, isNotNull);
    expect(selectedNames(), {lastVisible});

    // Cmd+A selects every visible torrent.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft, physicalKey: PhysicalKeyboardKey.metaLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA, physicalKey: PhysicalKeyboardKey.keyA);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA, physicalKey: PhysicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft, physicalKey: PhysicalKeyboardKey.metaLeft);
    await _pumpFor(tester, const Duration(milliseconds: 150));
    expect(selectedNames().length, 1000);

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
    final activeNameText = tester.widget<Text>(find.descendant(of: nameHeader, matching: find.byType(Text)));
    expect(activeNameText.style?.fontSize, 12.5);
    expect(activeNameText.style?.fontWeight, FontWeight.w600);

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

  testWidgets('files tab: folder tree, skip checkboxes, search and context menu', (tester) async {
    _setDesktopSurface(tester);
    final profile = Profile(id: 'home', name: 'Home server', baseUrl: 'http://127.0.0.1:$port', username: 'admin');
    final secrets = MemorySecretStore();
    await secrets.write(profile.id, const SecretBundle(password: 'adminadmin'));
    final boot = await _bootstrap([profile], AppSettings(lastProfileId: profile.id), secrets);

    await tester.pumpWidget(ProviderScope(overrides: [bootstrapProvider.overrideWithValue(boot)], child: const VTorrentApp()));
    await _pumpUntil(tester, find.text('ubuntu-24.04.3-desktop-amd64.iso'));
    await _pumpFor(tester, const Duration(milliseconds: 400));

    const dune = 'Big.Buck.Bunny.2008.2160p.60fps.Blender.Open.Movie';
    final duneRow = find.descendant(of: find.byKey(const ValueKey('transfers-table')), matching: find.text(dune));
    await tester.tap(duneRow);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(duneRow);
    await _pumpFor(tester, const Duration(milliseconds: 800));
    await tester.tap(find.byKey(const ValueKey('details-tab-files')));
    await _pumpFor(tester, const Duration(milliseconds: 900));

    final filesTable = find.byKey(const ValueKey('files-table'));
    expect(filesTable, findsOneWidget);
    for (final id in ['skip', 'name', 'size', 'progress', 'priority']) {
      expect(find.byKey(ValueKey('files-header-$id')), findsOneWidget, reason: 'files header $id');
    }
    expect(find.byTooltip('Reload files'), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('details-panel')), matching: find.textContaining('·')), findsNothing); // no total-size suffix in the files header
    expect(find.byKey(const ValueKey('file-search')), findsOneWidget);
    expect(tester.getSize(find.byKey(const ValueKey('files-row-0'))).height, closeTo(40, 0.01));

    // Folder and child files are rendered as a tree.
    final folderPath = dune;
    expect(find.text('Audio'), findsOneWidget);
    expect(find.text('Director.Commentary.flac'), findsOneWidget);
    final expandFolder = find.byKey(ValueKey('file-expand-$folderPath'));
    expect(expandFolder, findsOneWidget);
    await tester.tap(expandFolder);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Director.Commentary.flac'), findsNothing);
    await tester.tap(expandFolder);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Director.Commentary.flac'), findsOneWidget);

    // Folder checkbox skips / includes all descendants; a mixed selection shows
    // the indeterminate checkbox on the folder.
    final folderCheck = find.byKey(ValueKey('file-check-$folderPath'));
    expect(find.descendant(of: folderCheck, matching: find.byIcon(Icons.check_box_rounded)), findsOneWidget);
    await tester.tap(folderCheck);
    await _pumpFor(tester, const Duration(milliseconds: 800));
    expect(find.descendant(of: find.byKey(ValueKey('file-check-$folderPath')), matching: find.byIcon(Icons.check_box_outline_blank_rounded)), findsOneWidget);
    expect(find.text('Skip'), findsWidgets);
    await tester.tap(find.byKey(ValueKey('file-check-$folderPath')));
    await _pumpFor(tester, const Duration(milliseconds: 800));
    expect(find.descendant(of: find.byKey(ValueKey('file-check-$folderPath')), matching: find.byIcon(Icons.check_box_rounded)), findsOneWidget);
    final videoCheck = find.byKey(ValueKey('file-check-$folderPath/Audio/Commentary/Director.Commentary.flac'));
    expect(videoCheck, findsOneWidget);
    await tester.tap(videoCheck);
    await _pumpFor(tester, const Duration(milliseconds: 800));
    expect(find.descendant(of: find.byKey(ValueKey('file-check-$folderPath')), matching: find.byIcon(Icons.indeterminate_check_box_rounded)), findsOneWidget);

    // File context menu: priority check-items, download, rename.
    await _rightClick(tester, find.text('Director.Commentary.flac'));
    final fileMenu = find.byKey(const ValueKey('app-context-menu'));
    expect(fileMenu, findsOneWidget);
    for (final label in ['Skip', 'Normal', 'High', 'Maximum', 'Download completed file…', 'Rename file…']) {
      expect(find.descendant(of: fileMenu, matching: find.text(label)), findsOneWidget, reason: 'file menu $label');
    }
    await tester.tap(find.descendant(of: fileMenu, matching: find.text('High')));
    await _pumpFor(tester, const Duration(milliseconds: 800));
    expect(find.text('High'), findsWidgets);

    // Folder context menu offers Rename folder… and priority items.
    await _rightClick(tester, find.text(dune).last);
    final folderMenu = find.byKey(const ValueKey('app-context-menu'));
    expect(folderMenu, findsOneWidget);
    expect(find.descendant(of: folderMenu, matching: find.text('Rename folder…')), findsOneWidget);
    expect(find.descendant(of: folderMenu, matching: find.text('Download completed file…')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _pumpFor(tester, const Duration(milliseconds: 200));

    // File search filters the tree while keeping ancestor folders; count updates.
    await tester.enterText(find.byKey(const ValueKey('file-search')), 'feature');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('feature.mkv'), findsOneWidget);
    expect(find.text('Director.Commentary.flac'), findsNothing);
    expect(find.descendant(of: filesTable, matching: find.text(dune)), findsOneWidget);
    expect(find.text('1 file'), findsOneWidget);
    // The clear button is a compact 22×22 control inset inside the 30px
    // search field so its hover overlay never touches the field border.
    final clearSearch = find.byKey(const ValueKey('file-search-clear'));
    expect(clearSearch, findsOneWidget);
    expect(tester.getSize(clearSearch).width, closeTo(22, 0.01));
    expect(tester.getSize(clearSearch).height, closeTo(22, 0.01));
    final searchRect = tester.getRect(find.byKey(const ValueKey('file-search')));
    final clearRect = tester.getRect(clearSearch);
    expect(clearRect.top, greaterThan(searchRect.top + 2));
    expect(clearRect.bottom, lessThan(searchRect.bottom - 2));
    expect(clearRect.right, lessThan(searchRect.right - 2));
    expect(clearRect.left, greaterThan(searchRect.left));
    await tester.tap(clearSearch);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Director.Commentary.flac'), findsOneWidget);

    // Rename file dialog can be opened from the context menu.
    await _rightClick(tester, find.text('Director.Commentary.flac'));
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('app-context-menu')), matching: find.text('Rename file…')));
    await _pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('Rename file'), findsOneWidget);
    await tester.tap(find.text('Cancel').last);
    await _pumpFor(tester, const Duration(milliseconds: 250));

    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpFor(tester, const Duration(milliseconds: 300));
  });

  testWidgets('transfer keyboard shortcuts: Enter toggles details and / focuses search', (tester) async {
    _setDesktopSurface(tester);
    final profile = Profile(id: 'home', name: 'Home server', baseUrl: 'http://127.0.0.1:$port', username: 'admin');
    final secrets = MemorySecretStore();
    await secrets.write(profile.id, const SecretBundle(password: 'adminadmin'));
    final boot = await _bootstrap([profile], AppSettings(lastProfileId: profile.id), secrets);
    await tester.pumpWidget(ProviderScope(overrides: [bootstrapProvider.overrideWithValue(boot)], child: const VTorrentApp()));
    await _pumpUntil(tester, find.text('ubuntu-24.04.3-desktop-amd64.iso'));
    await _pumpFor(tester, const Duration(milliseconds: 400));

    // Clicking a row focuses the table; Enter opens details for the focused
    // torrent and Enter again closes the drawer.
    await tester.tap(find.text('ubuntu-24.04.3-desktop-amd64.iso'));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('details-overlay')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byKey(const ValueKey('details-overlay')), findsNothing);

    // `/` moves focus to the header search field unless already typing there.
    final searchField = find.byKey(const ValueKey('top-bar-search'));
    expect(tester.widget<TextField>(searchField).focusNode?.hasFocus, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.slash);
    await tester.pump(const Duration(milliseconds: 150));
    expect(tester.widget<TextField>(searchField).focusNode?.hasFocus, isTrue);
    await tester.enterText(searchField, 'ubuntu');
    await tester.pump(const Duration(milliseconds: 150));
    final container = ProviderScope.containerOf(tester.element(find.byType(VTorrentApp)), listen: false);
    expect(container.read(transfersUiProvider).query, 'ubuntu');
    await tester.sendKeyEvent(LogicalKeyboardKey.slash);
    await tester.pump(const Duration(milliseconds: 150));
    expect(tester.widget<TextField>(searchField).focusNode?.hasFocus, isTrue);

    // Esc defocuses the search field without clearing the query.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 150));
    expect(tester.widget<TextField>(searchField).focusNode?.hasFocus, isFalse);
    expect(container.read(transfersUiProvider).query, 'ubuntu');
    expect(find.text('ubuntu-24.04.3-desktop-amd64.iso'), findsOneWidget);

    // Clear the query, open details, focus search, then press Esc: the first
    // Esc only defocuses search and the second closes details.
    await tester.tap(find.byKey(const ValueKey('top-bar-search-clear')));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tap(find.text('ubuntu-24.04.3-desktop-amd64.iso'));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('details-overlay')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.slash);
    await tester.pump(const Duration(milliseconds: 150));
    expect(tester.widget<TextField>(searchField).focusNode?.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 150));
    expect(tester.widget<TextField>(searchField).focusNode?.hasFocus, isFalse);
    expect(find.byKey(const ValueKey('details-overlay')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byKey(const ValueKey('details-overlay')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpFor(tester, const Duration(milliseconds: 300));
  });

  testWidgets('transfer context menu renders above the open details drawer', (tester) async {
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

    // Open the details drawer on a torrent.
    await tester.tap(find.text('ubuntu-24.04.3-desktop-amd64.iso'));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.text('ubuntu-24.04.3-desktop-amd64.iso'));
    await _pumpFor(tester, const Duration(milliseconds: 800));
    final details = find.byKey(const ValueKey('details-overlay'));
    expect(details, findsOneWidget);
    final detailsRect = tester.getRect(details);

    // Right-click a row just left of the drawer so the menu extends under it.
    final rowRect = tester.getRect(find.byKey(const ValueKey('transfers-row-0')));
    await _rightClickAt(tester, Offset(detailsRect.left - 8, rowRect.center.dy));
    final menu = find.byKey(const ValueKey('app-context-menu'));
    expect(menu, findsOneWidget);
    final menuRect = tester.getRect(menu);
    expect(menuRect.right, greaterThan(detailsRect.left + 40), reason: 'menu overlaps the details drawer');

    // The overlapping menu item must be clickable above the drawer.
    await tester.tap(find.descendant(of: menu, matching: find.text('Copy name')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(menu, findsNothing);
    final container = ProviderScope.containerOf(tester.element(find.byType(VTorrentApp)), listen: false);
    final selectedName = container.read(sessionProvider).selectedTorrents.first.name;
    expect(copiedText, selectedName);
    expect(details, findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpFor(tester, const Duration(milliseconds: 300));
  });


  testWidgets('tables keep the vertical scrollbar pinned to the viewport when horizontally scrollable', (tester) async {
    Widget buildTable({required int rowCount}) {
      final rows = List<int>.generate(rowCount, (i) => i);
      final columns = List<AppTableColumn<int>>.generate(
        6,
        (i) => AppTableColumn<int>(
          id: 'c$i',
          label: 'Column $i',
          width: 150,
          sortValue: (item) => item,
          cell: (context, item) => Text('r${item}c$i'),
        ),
      );
      return MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              key: const ValueKey('scroll-table-host'),
              width: 420,
              height: 260,
              child: AppDataTable<int>(
                tableId: 'scroll-test',
                rows: rows,
                columns: columns,
                rowKey: (item) => '$item',
                sortId: 'c0',
                sortAscending: true,
                onSort: (_) {},
              ),
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(buildTable(rowCount: 40));
    await tester.pump();

    final verticalBar = find.byWidgetPredicate(
      (w) => w is RawScrollbar && w.scrollbarOrientation == ScrollbarOrientation.right,
    );
    expect(verticalBar, findsOneWidget);
    final vertical = tester.widget<RawScrollbar>(verticalBar);
    final controller = vertical.controller!;
    expect(controller.position.maxScrollExtent, greaterThan(0));

    // The vertical scrollbar wraps the viewport, not the horizontally scrolled
    // content, so it stays pinned to the visible right edge.
    final hostRect = tester.getRect(find.byKey(const ValueKey('scroll-table-host')));
    final barRect = tester.getRect(verticalBar);
    expect(barRect.width, closeTo(hostRect.width, 0.01));
    expect(barRect.right, closeTo(hostRect.right, 0.01));
    expect(
      find.descendant(
        of: find.byType(SingleChildScrollView),
        matching: verticalBar,
      ),
      findsNothing,
    );

    final horizontal = tester
        .widgetList<SingleChildScrollView>(find.byType(SingleChildScrollView))
        .first;
    final horizontalController = horizontal.controller!;
    expect(horizontalController.position.maxScrollExtent, greaterThan(0));

    // Horizontal scrolling keeps the vertical scrollbar anchored to the viewport.
    horizontalController.jumpTo(200);
    await tester.pump();
    expect(horizontalController.offset, closeTo(200, 0.01));
    expect(tester.getRect(verticalBar), barRect);

    // Vertical scrolling drives the same built-in scrollbar controller and
    // keeps it anchored to the viewport edge.
    controller.jumpTo(120);
    await tester.pump();
    expect(controller.offset, closeTo(120, 0.01));
    expect(tester.getRect(verticalBar), barRect);

    // Short tables without overflow have no scrollable vertical extent.
    await tester.pumpWidget(buildTable(rowCount: 3));
    await tester.pump();
    final shortVertical = tester.widget<RawScrollbar>(verticalBar);
    expect(shortVertical.controller!.position.maxScrollExtent, 0);
  });
}
