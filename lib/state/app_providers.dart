import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../data/capabilities.dart';
import '../data/local_store.dart';
import '../data/qbt_client.dart';
import '../data/sync_merger.dart';
import '../models/profile.dart';
import '../models/torrent.dart';
import '../widgets/data_table.dart';

class AppBootstrap {
  const AppBootstrap({required this.store, required this.secrets, required this.profiles, required this.settings});
  final LocalStore store;
  final SecretStore secrets;
  final List<Profile> profiles;
  final AppSettings settings;
}

final bootstrapProvider = Provider<AppBootstrap>((ref) => throw UnimplementedError('Overridden in main()'));

// -----------------------------------------------------------------------------
// Local settings
// -----------------------------------------------------------------------------

/// Selected tab inside Options. Server preference tabs use their ids from
/// `kPrefTabs`; `app` selects the local vTorrent settings tab.
final optionsTabProvider = NotifierProvider<OptionsTabController, String>(OptionsTabController.new);

class OptionsTabController extends Notifier<String> {
  @override
  String build() => 'downloads';

  void select(String tab) => state = tab;
}

final settingsProvider = NotifierProvider<SettingsController, AppSettings>(SettingsController.new);

class SettingsController extends Notifier<AppSettings> {
  Future<void> _saveChain = Future<void>.value();

  @override
  AppSettings build() => ref.read(bootstrapProvider).settings;

  void update(AppSettings next) {
    state = next;
    // Serialise disk writes: rapid updates (dragging a panel, then sorting,
    // then double-click reset) must land on disk in order and must never race
    // on the same temporary file.
    final store = ref.read(bootstrapProvider).store;
    _saveChain = _saveChain.then((_) => store.saveSettings(next)).catchError((Object _) {});
  }

  void patch(AppSettings Function(AppSettings current) transform) => update(transform(state));
}

// -----------------------------------------------------------------------------
// Saved profiles + keychain secrets
// -----------------------------------------------------------------------------

final profilesProvider = NotifierProvider<ProfilesController, List<Profile>>(ProfilesController.new);

class ProfilesController extends Notifier<List<Profile>> {
  @override
  List<Profile> build() => ref.read(bootstrapProvider).profiles;

  AppBootstrap get _boot => ref.read(bootstrapProvider);

  Profile? byId(String? id) {
    if (id == null) return null;
    for (final profile in state) {
      if (profile.id == id) return profile;
    }
    return null;
  }

  Future<void> save(Profile profile, {SecretBundle? secret}) async {
    if (secret != null) {
      await _boot.secrets.write(profile.id, secret);
    }
    final exists = state.any((p) => p.id == profile.id);
    final next = exists ? state.map((p) => p.id == profile.id ? profile : p).toList() : [...state, profile];
    state = List.unmodifiable(next);
    await _boot.store.saveProfiles(state);
  }

  Future<void> delete(String id) async {
    await _boot.secrets.delete(id);
    state = List.unmodifiable(state.where((p) => p.id != id));
    await _boot.store.saveProfiles(state);
    final settings = ref.read(settingsProvider);
    if (settings.lastProfileId == id) {
      ref.read(settingsProvider.notifier).patch((s) => s.copyWith(clearLastProfile: true));
    }
  }
}

// -----------------------------------------------------------------------------
// Active session + live sync
// -----------------------------------------------------------------------------

enum SessionStatus { disconnected, connecting, connected, reconnecting, failed }

class SessionState {
  const SessionState({
    this.status = SessionStatus.disconnected,
    this.profile,
    this.client,
    this.capabilities,
    this.sync = const SyncSnapshot(),
    this.selected = const {},
    this.focusedHash,
    this.anchorHash,
    this.error,
    this.lastSync,
    this.speedHistory = const [],
    this.consecutiveFailures = 0,
  });

  final SessionStatus status;
  final Profile? profile;
  final QbtClient? client;
  final Capabilities? capabilities;
  final SyncSnapshot sync;
  final Set<String> selected;
  final String? focusedHash;
  final String? anchorHash;
  final String? error;
  final DateTime? lastSync;
  final List<SpeedSample> speedHistory;
  final int consecutiveFailures;

  bool get isConnected => status == SessionStatus.connected;
  bool get isBusy => status == SessionStatus.connecting;
  bool get hasData => client != null && capabilities != null;
  Torrent? get focusedTorrent => focusedHash == null ? null : sync.torrents[focusedHash];
  List<Torrent> get selectedTorrents => selected.map((h) => sync.torrents[h]).whereType<Torrent>().toList();

  SessionState copyWith({
    SessionStatus? status,
    Profile? profile,
    bool clearProfile = false,
    QbtClient? client,
    Capabilities? capabilities,
    SyncSnapshot? sync,
    Set<String>? selected,
    String? focusedHash,
    bool clearFocused = false,
    String? anchorHash,
    bool clearAnchor = false,
    String? error,
    bool clearError = false,
    DateTime? lastSync,
    List<SpeedSample>? speedHistory,
    int? consecutiveFailures,
  }) {
    return SessionState(
      status: status ?? this.status,
      profile: clearProfile ? null : (profile ?? this.profile),
      client: client ?? this.client,
      capabilities: capabilities ?? this.capabilities,
      sync: sync ?? this.sync,
      selected: selected ?? this.selected,
      focusedHash: clearFocused ? null : (focusedHash ?? this.focusedHash),
      anchorHash: clearAnchor ? null : (anchorHash ?? this.anchorHash),
      error: clearError ? null : (error ?? this.error),
      lastSync: lastSync ?? this.lastSync,
      speedHistory: speedHistory ?? this.speedHistory,
      consecutiveFailures: consecutiveFailures ?? this.consecutiveFailures,
    );
  }
}

final sessionProvider = NotifierProvider<SessionController, SessionState>(SessionController.new);

class SessionController extends Notifier<SessionState> {
  AppBootstrap get _boot => ref.read(bootstrapProvider);

  Timer? _timer;
  QbtClient? _activeClient;
  bool _polling = false;
  bool _pendingSync = false;
  int _generation = 0;

  @override
  SessionState build() {
    ref.onDispose(() {
      _timer?.cancel();
      _generation++;
      _activeClient?.close();
    });
    return const SessionState();
  }

  /// Called once at startup: reconnects to the last used profile, if any.
  Future<void> autoConnect() async {
    final boot = _boot;
    final lastId = boot.settings.lastProfileId;
    if (lastId == null || state.status != SessionStatus.disconnected) return;
    Profile? profile;
    for (final p in ref.read(profilesProvider)) {
      if (p.id == lastId) profile = p;
    }
    if (profile != null) {
      await connect(profile);
    }
  }

  Future<void> connect(Profile profile) async {
    final generation = ++_generation;
    _timer?.cancel();
    _polling = false;
    _pendingSync = false;
    final oldClient = _activeClient;
    if (oldClient != null) {
      unawaited(oldClient.logout().whenComplete(oldClient.close));
    }
    _activeClient = null;

    state = SessionState(status: SessionStatus.connecting, profile: profile);
    SecretBundle secret;
    try {
      secret = await _boot.secrets.read(profile.id);
    } catch (e) {
      if (generation == _generation) {
        state = SessionState(status: SessionStatus.failed, profile: profile, error: describeError(e));
      }
      return;
    }
    if (generation != _generation) return;

    final client = QbtClient(profile: profile, secret: secret);
    _activeClient = client;
    try {
      await client.login();
      final caps = await client.fetchCapabilities();
      if (!caps.isSupported) {
        throw QbtException(
          QbtErrorKind.unsupported,
          'This server reports qBittorrent ${caps.appVersion} (Web API ${caps.webApiVersion}). vTorrent requires qBittorrent 4.6 or newer.',
        );
      }
      final data = await client.syncMainData(0);
      if (generation != _generation) {
        client.close();
        return;
      }
      final sync = applySyncDelta(const SyncSnapshot(), data);
      final now = DateTime.now();
      state = SessionState(
        status: SessionStatus.connected,
        profile: profile,
        client: client,
        capabilities: caps,
        sync: sync,
        lastSync: now,
        speedHistory: [SpeedSample(now, sync.serverState.dlInfoSpeed, sync.serverState.upInfoSpeed)],
      );
      ref.read(settingsProvider.notifier).patch((s) => s.copyWith(lastProfileId: profile.id));
      _scheduleNext(_interval);
    } catch (e) {
      if (generation != _generation) return;
      unawaited(client.logout().whenComplete(client.close));
      if (identical(_activeClient, client)) _activeClient = null;
      state = SessionState(status: SessionStatus.failed, profile: profile, error: describeError(e));
    }
  }

  Duration get _interval => Duration(milliseconds: ref.read(settingsProvider).pollingMs.clamp(750, 10000));

  Future<void> reconnect() async {
    final profile = state.profile;
    if (profile != null) await connect(profile);
  }

  Future<void> disconnect({bool forget = true}) async {
    _generation++;
    _timer?.cancel();
    _polling = false;
    _pendingSync = false;
    final client = _activeClient;
    _activeClient = null;
    state = const SessionState();
    if (forget) {
      ref.read(settingsProvider.notifier).patch((s) => s.copyWith(clearLastProfile: true));
    }
    if (client != null) {
      await client.logout();
      client.close();
    }
  }

  void _scheduleNext(Duration delay) {
    _timer?.cancel();
    _timer = Timer(delay, () {
      if (_pendingSync) _pendingSync = false;
      unawaited(_pollOnce());
    });
  }

  /// Requests an out-of-band sync after a mutation or when the window regains
  /// focus. Safe to call at any time.
  void requestSync() {
    if (state.client == null) return;
    if (state.status != SessionStatus.connected && state.status != SessionStatus.reconnecting) return;
    if (_polling) {
      _pendingSync = true;
    } else {
      _timer?.cancel();
      _timer = Timer(Duration.zero, () => unawaited(_pollOnce()));
    }
  }

  Future<void> _pollOnce() async {
    final client = state.client;
    if (client == null || _polling) return;
    if (state.status != SessionStatus.connected && state.status != SessionStatus.reconnecting) return;
    final generation = _generation;
    _polling = true;
    try {
      final data = await client.syncMainData(state.sync.rid);
      if (generation != _generation) return;
      final previous = state.sync;
      final nextSync = applySyncDelta(previous, data);
      final now = DateTime.now();
      final history = [...state.speedHistory, SpeedSample(now, nextSync.serverState.dlInfoSpeed, nextSync.serverState.upInfoSpeed)];
      if (history.length > 180) history.removeRange(0, history.length - 180);
      final pruned = TableSelection(selected: state.selected, focusedKey: state.focusedHash, anchorKey: state.anchorHash).prune(nextSync.torrents.keys);
      final stateBefore = state;
      state = state.copyWith(
        status: SessionStatus.connected,
        sync: nextSync,
        lastSync: now,
        speedHistory: List.unmodifiable(history),
        selected: pruned.selected,
        focusedHash: pruned.focusedKey,
        clearFocused: pruned.focusedKey == null,
        anchorHash: pruned.anchorKey,
        clearAnchor: pruned.anchorKey == null,
        clearError: true,
        consecutiveFailures: 0,
      );
      // Profile metadata might have been edited while connected; keep it fresh.
      if (stateBefore.profile != null) {
        final latest = ref.read(profilesProvider).where((p) => p.id == stateBefore.profile!.id).firstOrNull;
        if (latest != null && latest != stateBefore.profile) {
          state = state.copyWith(profile: latest);
        }
      }
    } on QbtException catch (e) {
      if (generation != _generation) return;
      final authProblem = e.kind == QbtErrorKind.auth || e.kind == QbtErrorKind.banned || e.kind == QbtErrorKind.forbidden;
      final failures = state.consecutiveFailures + 1;
      if (authProblem) {
        state = state.copyWith(status: SessionStatus.failed, error: e.message, consecutiveFailures: failures);
        return;
      }
      state = state.copyWith(status: SessionStatus.reconnecting, error: e.message, consecutiveFailures: failures);
    } catch (e) {
      if (generation != _generation) return;
      final failures = state.consecutiveFailures + 1;
      state = state.copyWith(status: SessionStatus.reconnecting, error: describeError(e), consecutiveFailures: failures);
    } finally {
      if (generation == _generation) {
        _polling = false;
        if (state.status == SessionStatus.connected) {
          if (_pendingSync) {
            _pendingSync = false;
            _scheduleNext(Duration.zero);
          } else {
            _scheduleNext(_interval);
          }
        } else if (state.status == SessionStatus.reconnecting) {
          final failures = math.min(state.consecutiveFailures, 5);
          final delayMs = math.min(15000, _interval.inMilliseconds * (1 << failures));
          _scheduleNext(Duration(milliseconds: delayMs));
        }
      }
    }
  }

  /// Runs a mutation against the active client, then refreshes state promptly.
  /// Errors are rethrown so callers can surface them.
  Future<T> mutate<T>(Future<T> Function(QbtClient client) action) async {
    final client = state.client;
    if (client == null) {
      throw const QbtException(QbtErrorKind.network, 'Not connected to qBittorrent.');
    }
    final result = await action(client);
    requestSync();
    return result;
  }

  // ---------------------------------------------------------------------------
  // Selection
  // ---------------------------------------------------------------------------

  TableSelection get _selection => TableSelection(selected: state.selected, focusedKey: state.focusedHash, anchorKey: state.anchorHash);

  void _applySelection(TableSelection selection) {
    state = state.copyWith(
      selected: selection.selected,
      focusedHash: selection.focusedKey,
      clearFocused: selection.focusedKey == null,
      anchorHash: selection.anchorKey,
      clearAnchor: selection.anchorKey == null,
    );
  }

  void selectOnly(String hash) => _applySelection(TableSelection.empty.selectOnly(hash));

  void toggleSelected(String hash) => _applySelection(_selection.toggle(hash));

  void extendSelectionTo(String hash, List<String> orderedHashes) => _applySelection(_selection.extendTo(hash, orderedHashes));

  /// Arrow-key navigation in the visible (filtered + sorted) order. Shift
  /// extends the range from the anchor; without Shift only the destination is
  /// selected.
  void navigateSelection(int delta, List<String> orderedHashes, {required bool extend}) {
    if (orderedHashes.isEmpty) {
      clearSelection();
      return;
    }
    _applySelection(_selection.navigate(orderedHashes, delta, extend: extend));
  }

  void selectAll(List<String> orderedHashes) => _applySelection(_selection.selectAll(orderedHashes));

  /// Moves the focused row without changing the selection (used when the
  /// details drawer is opened for an already-selected torrent).
  void focus(String? hash) {
    state = hash == null ? state.copyWith(clearFocused: true) : state.copyWith(focusedHash: hash);
  }

  void clearSelection() {
    state = state.copyWith(selected: const {}, clearFocused: true, clearAnchor: true);
  }
}

/// Convenience selector for the active API client.
final clientProvider = Provider<QbtClient?>((ref) => ref.watch(sessionProvider.select((s) => s.client)));
