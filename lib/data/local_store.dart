import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/profile.dart';

/// Preferences that belong to this desktop app (the equivalent of qBittorrent
/// WebUI's browser-local settings).
class AppSettings {
  const AppSettings({
    this.themeMode = 'dark',
    this.confirmDelete = true,
    this.confirmRecheck = true,
    this.confirmShutdown = true,
    this.useAltRowColors = true,
    this.hideZeroFilters = false,
    this.doubleClickAction = 'details',
    this.showExternalIp = true,
    this.pollingMs = 1500,
    this.lastProfileId,
    this.sortField = 'added_on',
    this.sortAscending = false,
    this.hiddenColumns = const {'added_on', 'completed_on', 'tracker', 'save_path'},
    this.columnWidths = const {},
    this.columnOrder = const {},
    this.detailColumnWidths = const {},
    this.visibleColumnsByTable = const {},
    this.compactRows = false,
    this.detailsWidthFraction = 0.5,
    this.filterSidebarFraction = 0.14,
    this.filterSidebarCollapsed = false,
  });

  final String themeMode;
  final bool confirmDelete;
  final bool confirmRecheck;
  final bool confirmShutdown;
  final bool useAltRowColors;
  final bool hideZeroFilters;
  final String doubleClickAction;
  final bool showExternalIp;
  final int pollingMs;
  final String? lastProfileId;
  final String sortField;
  final bool sortAscending;
  final Set<String> hiddenColumns;
  final Map<String, double> columnWidths;

  /// Column order per table id (transfers, trackers, peers). Missing entries
  /// fall back to each table's default column order.
  final Map<String, List<String>> columnOrder;

  /// Resized column widths for the details tables, keyed by table id then
  /// column id. Transfer widths live in [columnWidths].
  final Map<String, Map<String, double>> detailColumnWidths;

  /// Explicit visible column ids per table id (trackers, peers). Missing or
  /// empty entries fall back to each table's automatic default visibility.
  final Map<String, Set<String>> visibleColumnsByTable;
  final bool compactRows;

  /// Width of the torrent details overlay as a fraction of the Transfers page
  /// width. Clamped to the allowed drag range (30%–80%) by the UI.
  final double detailsWidthFraction;

  /// Width of the filter sidebar as a fraction of the Transfers page width
  /// while expanded. Clamped to 12%–32% by the UI.
  final double filterSidebarFraction;

  /// Whether the filter sidebar is collapsed to its narrow icon strip.
  final bool filterSidebarCollapsed;

  AppSettings copyWith({
    String? themeMode,
    bool? confirmDelete,
    bool? confirmRecheck,
    bool? confirmShutdown,
    bool? useAltRowColors,
    bool? hideZeroFilters,
    String? doubleClickAction,
    bool? showExternalIp,
    int? pollingMs,
    String? lastProfileId,
    bool clearLastProfile = false,
    String? sortField,
    bool? sortAscending,
    Set<String>? hiddenColumns,
    Map<String, double>? columnWidths,
    Map<String, List<String>>? columnOrder,
    Map<String, Map<String, double>>? detailColumnWidths,
    Map<String, Set<String>>? visibleColumnsByTable,
    bool? compactRows,
    double? detailsWidthFraction,
    double? filterSidebarFraction,
    bool? filterSidebarCollapsed,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      confirmDelete: confirmDelete ?? this.confirmDelete,
      confirmRecheck: confirmRecheck ?? this.confirmRecheck,
      confirmShutdown: confirmShutdown ?? this.confirmShutdown,
      useAltRowColors: useAltRowColors ?? this.useAltRowColors,
      hideZeroFilters: hideZeroFilters ?? this.hideZeroFilters,
      doubleClickAction: doubleClickAction ?? this.doubleClickAction,
      showExternalIp: showExternalIp ?? this.showExternalIp,
      pollingMs: pollingMs ?? this.pollingMs,
      lastProfileId: clearLastProfile ? null : (lastProfileId ?? this.lastProfileId),
      sortField: sortField ?? this.sortField,
      sortAscending: sortAscending ?? this.sortAscending,
      hiddenColumns: hiddenColumns ?? this.hiddenColumns,
      columnWidths: columnWidths ?? this.columnWidths,
      columnOrder: columnOrder ?? this.columnOrder,
      detailColumnWidths: detailColumnWidths ?? this.detailColumnWidths,
      visibleColumnsByTable: visibleColumnsByTable ?? this.visibleColumnsByTable,
      compactRows: compactRows ?? this.compactRows,
      detailsWidthFraction: detailsWidthFraction ?? this.detailsWidthFraction,
      filterSidebarFraction: filterSidebarFraction ?? this.filterSidebarFraction,
      filterSidebarCollapsed: filterSidebarCollapsed ?? this.filterSidebarCollapsed,
    );
  }

  Map<String, dynamic> toJson() => {
        'themeMode': themeMode,
        'confirmDelete': confirmDelete,
        'confirmRecheck': confirmRecheck,
        'confirmShutdown': confirmShutdown,
        'useAltRowColors': useAltRowColors,
        'hideZeroFilters': hideZeroFilters,
        'doubleClickAction': doubleClickAction,
        'showExternalIp': showExternalIp,
        'pollingMs': pollingMs,
        'lastProfileId': lastProfileId,
        'sortField': sortField,
        'sortAscending': sortAscending,
        'hiddenColumns': hiddenColumns.toList(),
        'columnWidths': columnWidths,
        'columnOrder': columnOrder,
        'detailColumnWidths': detailColumnWidths,
        'visibleColumnsByTable': {for (final e in visibleColumnsByTable.entries) e.key: e.value.toList()},
        'compactRows': compactRows,
        'detailsWidthFraction': detailsWidthFraction,
        'filterSidebarFraction': filterSidebarFraction,
        'filterSidebarCollapsed': filterSidebarCollapsed,
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final defaults = const AppSettings();
    return AppSettings(
      themeMode: json['themeMode'] as String? ?? defaults.themeMode,
      confirmDelete: json['confirmDelete'] as bool? ?? defaults.confirmDelete,
      confirmRecheck: json['confirmRecheck'] as bool? ?? defaults.confirmRecheck,
      confirmShutdown: json['confirmShutdown'] as bool? ?? defaults.confirmShutdown,
      useAltRowColors: json['useAltRowColors'] as bool? ?? defaults.useAltRowColors,
      hideZeroFilters: json['hideZeroFilters'] as bool? ?? defaults.hideZeroFilters,
      doubleClickAction: json['doubleClickAction'] as String? ?? defaults.doubleClickAction,
      showExternalIp: json['showExternalIp'] as bool? ?? defaults.showExternalIp,
      pollingMs: (json['pollingMs'] as num?)?.toInt() ?? defaults.pollingMs,
      lastProfileId: json['lastProfileId'] as String?,
      sortField: json['sortField'] as String? ?? defaults.sortField,
      sortAscending: json['sortAscending'] as bool? ?? defaults.sortAscending,
      hiddenColumns: (json['hiddenColumns'] as List?)?.map((e) => e.toString()).toSet() ?? defaults.hiddenColumns,
      columnWidths: (json['columnWidths'] as Map?)?.map((k, v) => MapEntry(k.toString(), (v as num).toDouble())) ?? const {},
      columnOrder: (json['columnOrder'] as Map?)?.map((k, v) => MapEntry(k.toString(), (v as List).map((e) => e.toString()).toList())) ?? const {},
      detailColumnWidths: (json['detailColumnWidths'] as Map?)?.map((k, v) => MapEntry(k.toString(), (v as Map).map((ck, cv) => MapEntry(ck.toString(), (cv as num).toDouble())))) ?? const {},
      visibleColumnsByTable: (json['visibleColumnsByTable'] as Map?)?.map((k, v) => MapEntry(k.toString(), (v as List).map((e) => e.toString()).toSet())) ?? const {},
      compactRows: json['compactRows'] as bool? ?? defaults.compactRows,
      detailsWidthFraction: ((json['detailsWidthFraction'] as num?)?.toDouble() ?? defaults.detailsWidthFraction).clamp(0.3, 0.8).toDouble(),
      filterSidebarFraction: ((json['filterSidebarFraction'] as num?)?.toDouble() ?? defaults.filterSidebarFraction).clamp(0.12, 0.32).toDouble(),
      filterSidebarCollapsed: json['filterSidebarCollapsed'] as bool? ?? defaults.filterSidebarCollapsed,
    );
  }
}

/// Persisted native window geometry and maximized state.
class WindowState {
  const WindowState({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.maximized,
  });

  final double x;
  final double y;
  final double width;
  final double height;
  final bool maximized;

  WindowState copyWith({
    double? x,
    double? y,
    double? width,
    double? height,
    bool? maximized,
  }) => WindowState(
    x: x ?? this.x,
    y: y ?? this.y,
    width: width ?? this.width,
    height: height ?? this.height,
    maximized: maximized ?? this.maximized,
  );

  Map<String, dynamic> toJson() => {
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'maximized': maximized,
  };

  static WindowState? fromJson(Map<String, dynamic> json) {
    final x = json['x'];
    final y = json['y'];
    final width = json['width'];
    final height = json['height'];
    if (x is! num || y is! num || width is! num || height is! num) return null;
    final xd = x.toDouble();
    final yd = y.toDouble();
    final wd = width.toDouble();
    final hd = height.toDouble();
    if (!xd.isFinite || !yd.isFinite || !wd.isFinite || !hd.isFinite) return null;
    if (wd <= 0 || hd <= 0) return null;
    return WindowState(
      x: xd,
      y: yd,
      width: wd,
      height: hd,
      maximized: json['maximized'] == true,
    );
  }
}

class LocalStore {
  LocalStore(this.directory);

  final Directory directory;

  File get _profilesFile => File('${directory.path}/profiles.json');
  File get _settingsFile => File('${directory.path}/settings.json');
  File get _windowStateFile => File('${directory.path}/window_state.json');

  Future<void> _ensureDir() async {
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
  }

  Future<List<Profile>> loadProfiles() async {
    try {
      if (!await _profilesFile.exists()) return const [];
      final decoded = jsonDecode(await _profilesFile.readAsString());
      if (decoded is! Map || decoded['profiles'] is! List) return const [];
      return (decoded['profiles'] as List)
          .whereType<Map>()
          .map((e) => Profile.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveProfiles(List<Profile> profiles) async {
    await _ensureDir();
    final payload = jsonEncode({'version': 1, 'profiles': profiles.map((p) => p.toJson()).toList()});
    await _atomicWrite(_profilesFile, payload);
  }

  Future<AppSettings> loadSettings() async {
    try {
      if (!await _settingsFile.exists()) return const AppSettings();
      final decoded = jsonDecode(await _settingsFile.readAsString());
      if (decoded is! Map) return const AppSettings();
      return AppSettings.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return const AppSettings();
    }
  }

  Future<void> saveSettings(AppSettings settings) async {
    await _ensureDir();
    await _atomicWrite(_settingsFile, jsonEncode({'version': 1, ...settings.toJson()}));
  }

  Future<WindowState?> loadWindowState() async {
    try {
      if (!await _windowStateFile.exists()) return null;
      final decoded = jsonDecode(await _windowStateFile.readAsString());
      if (decoded is! Map) return null;
      return WindowState.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  Future<void> saveWindowState(WindowState state) async {
    await _ensureDir();
    await _atomicWrite(_windowStateFile, jsonEncode({'version': 1, ...state.toJson()}));
  }

  static int _tmpCounter = 0;

  Future<void> _atomicWrite(File file, String contents) async {
    // Unique temp names keep unrelated concurrent writers (profiles vs.
    // settings, or two rapid saves) from colliding mid-rename.
    final tmp = File('${file.path}.${DateTime.now().microsecondsSinceEpoch}.${_tmpCounter++}.tmp');
    await tmp.writeAsString(contents, flush: true);
    await tmp.rename(file.path);
  }
}

class SecretStoreException implements Exception {
  SecretStoreException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Credentials never touch plaintext files. This abstraction also makes the
/// profile controller testable without a platform channel.
abstract class SecretStore {
  Future<SecretBundle> read(String profileId);
  Future<void> write(String profileId, SecretBundle secret);
  Future<void> delete(String profileId);
}

class KeychainSecretStore implements SecretStore {
  KeychainSecretStore([FlutterSecureStorage? storage])
      : _storage = storage ??
            (Platform.isMacOS ? const FlutterSecureStorage(mOptions: MacOsOptions(usesDataProtectionKeychain: false)) : const FlutterSecureStorage());

  final FlutterSecureStorage _storage;

  String _passwordKey(String id) => 'com.vtorrent.vtorrent3.profile.$id.password';
  String _apiKeyKey(String id) => 'com.vtorrent.vtorrent3.profile.$id.apiKey';

  @override
  Future<SecretBundle> read(String profileId) async {
    try {
      final password = await _storage.read(key: _passwordKey(profileId));
      final apiKey = await _storage.read(key: _apiKeyKey(profileId));
      return SecretBundle(password: password ?? '', apiKey: apiKey ?? '');
    } catch (e) {
      throw SecretStoreException('Could not read credentials from the system keychain: $e');
    }
  }

  @override
  Future<void> write(String profileId, SecretBundle secret) async {
    try {
      if (secret.password.isEmpty) {
        await _storage.delete(key: _passwordKey(profileId));
      } else {
        await _storage.write(key: _passwordKey(profileId), value: secret.password);
      }
      if (secret.apiKey.isEmpty) {
        await _storage.delete(key: _apiKeyKey(profileId));
      } else {
        await _storage.write(key: _apiKeyKey(profileId), value: secret.apiKey);
      }
    } catch (e) {
      throw SecretStoreException('Could not save credentials to the system keychain: $e');
    }
  }

  @override
  Future<void> delete(String profileId) async {
    try {
      await _storage.delete(key: _passwordKey(profileId));
      await _storage.delete(key: _apiKeyKey(profileId));
    } catch (_) {
      // Best effort: removing the profile must not fail because of keychain.
    }
  }
}

class MemorySecretStore implements SecretStore {
  final Map<String, SecretBundle> _secrets = {};

  @override
  Future<SecretBundle> read(String profileId) async => _secrets[profileId] ?? const SecretBundle();

  @override
  Future<void> write(String profileId, SecretBundle secret) async => _secrets[profileId] = secret;

  @override
  Future<void> delete(String profileId) async => _secrets.remove(profileId);
}
