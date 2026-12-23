/// Lightweight wrapper around a raw qBittorrent torrent map.
///
/// `sync/maindata` returns partial deltas, so the canonical in-memory form is a
/// merged raw map. Keeping the raw map also preserves fields that only exist
/// on newer qBittorrent versions.
class Torrent {
  Torrent(Map<String, dynamic> raw) : raw = Map.unmodifiable(raw);

  final Map<String, dynamic> raw;

  Torrent merge(Map<String, dynamic> delta) => Torrent({...raw, ...delta});

  String get hash => (raw['hash'] ?? '').toString();
  String get name => (raw['name'] ?? hash).toString();
  int get size => _int('size');
  int get totalSize => _int('total_size') != 0 ? _int('total_size') : _int('size');
  double get progress => _double('progress').clamp(0.0, 1.0);
  int get dlspeed => _int('dlspeed');
  int get upspeed => _int('upspeed');
  String get state => (raw['state'] ?? 'unknown').toString();
  String get category => (raw['category'] ?? '').toString();

  List<String> get tags {
    final value = raw['tags'];
    if (value is List) return value.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
    if (value is String) {
      return value.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    }
    return const [];
  }

  String get savePath => (raw['save_path'] ?? '').toString();
  String get downloadPath => (raw['download_path'] ?? '').toString();
  int get addedOn => _int('added_on');
  int get completionOn => _int('completion_on');
  double get ratio => _double('ratio');
  int get numSeeds => _int('num_seeds');
  int get numComplete => _int('num_complete');
  int get numLeechers => _int('num_leechers');
  int get numIncomplete => _int('num_incomplete');
  int get eta => _int('eta');
  int get downloaded => _int('downloaded');
  int get uploaded => _int('uploaded');
  int get amountLeft => _int('amount_left');
  double get availability => _double('availability');
  int get dlLimit => _int('dl_limit');
  int get upLimit => _int('up_limit');
  int get priority => _int('priority');
  bool get seqDl => raw['seq_dl'] == true;
  bool get firstLastPiecePrio => raw['f_l_piece_prio'] == true;
  bool get autoTmm => raw['auto_tmm'] == true;
  bool get forceStart => raw['force_start'] == true;
  bool get superSeeding => raw['super_seeding'] == true;
  String get tracker => (raw['tracker'] ?? '').toString();
  String get comment => (raw['comment'] ?? '').toString();
  String get infohashV1 => (raw['infohash_v1'] ?? '').toString();
  String get infohashV2 => (raw['infohash_v2'] ?? '').toString();
  int get timeActive => _int('time_active');
  int get seedingTime => _int('seeding_time');
  double get ratioLimit => _double('ratio_limit');
  int get seedingTimeLimit => _int('seeding_time_limit');
  int get inactiveSeedingTimeLimit => _int('inactive_seeding_time_limit');
  String get shareLimitAction => (raw['share_limit_action'] ?? 'Default').toString();
  bool get hasTrackerWarning => raw['has_tracker_warning'] == true;
  bool get hasTrackerError => raw['has_tracker_error'] == true;
  String get errorDetail => (raw['error'] ?? '').toString();
  int get lastActivity => _int('last_activity');
  String get magnetUri {
    final existing = raw['magnet_uri'];
    if (existing is String && existing.isNotEmpty) return existing;
    final hashV1 = infohashV1;
    final hashV2 = infohashV2;
    final btih = hashV1.isNotEmpty ? hashV1 : hashV2;
    final params = <String>[
      'xt=urn:btih:$btih',
      'dn=${Uri.encodeComponent(name)}',
      if (tracker.isNotEmpty) 'tr=${Uri.encodeComponent(tracker)}',
    ];
    return 'magnet:?${params.join('&')}';
  }

  int _int(String key) {
    final value = raw[key];
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value) ?? 0;
    return 0;
  }

  double _double(String key) {
    final value = raw[key];
    if (value is double) return value;
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value) ?? 0;
    return 0;
  }

  bool get isStopped {
    final s = state.toLowerCase();
    return s.startsWith('paused') || s.startsWith('stopped');
  }

  bool get isErrored => state == 'error' || state == 'missingFiles';

  bool get isCompleted => progress >= 1.0 && !isErrored;

  bool get isDownloading {
    if (isStopped || isErrored || isCompleted) return false;
    final s = state.toLowerCase();
    return s.contains('dl') || s == 'downloading' || s == 'allocating' || s == 'metadl';
  }

  bool get isSeeding {
    if (isStopped || isErrored || !isCompleted) return false;
    final s = state.toLowerCase();
    return s.contains('up') || s.contains('seed') || s == 'uploading';
  }

  bool get isChecking {
    final s = state.toLowerCase();
    return s.contains('checking');
  }

  bool get isQueued => state.toLowerCase().startsWith('queued');

  bool get isStalled => state.toLowerCase().contains('stalled');

  bool get isMoving => state.toLowerCase() == 'moving';

  bool get isRunning => !isStopped;

  bool get isActive => dlspeed > 0 || upspeed > 0;

  String get stateLabel {
    switch (state) {
      case 'error':
        return 'Error';
      case 'missingFiles':
        return 'Missing files';
      case 'uploading':
      case 'seeding':
      case 'forcedUP':
      case 'forcedSeeding':
      case 'stalledUP':
        return 'Seeding';
      case 'pausedUP':
      case 'stoppedUP':
        return 'Completed';
      case 'queuedUP':
        return 'Queued';
      case 'checkingUP':
      case 'checkingDL':
      case 'checkingResumeData':
        return 'Checking';
      case 'downloading':
      case 'forcedDL':
        return 'Downloading';
      case 'metaDL':
      case 'forcedMetaDL':
        return 'Metadata';
      case 'pausedDL':
      case 'stoppedDL':
        return 'Stopped';
      case 'queuedDL':
        return 'Queued';
      case 'stalledDL':
        return 'Stalled';
      case 'allocating':
        return 'Allocating';
      case 'moving':
        return 'Moving';
      case 'unknown':
        return 'Unknown';
      default:
        if (isStopped) return 'Stopped';
        if (isErrored) return 'Error';
        if (isChecking) return 'Checking';
        if (isCompleted) return 'Completed';
        return state;
    }
  }

  /// Whether this torrent matches a WebUI-style status filter key.
  bool matchesStatus(String filter) {
    switch (filter) {
      case 'all':
        return true;
      case 'downloading':
        return isDownloading;
      case 'seeding':
        return isSeeding;
      case 'completed':
        return isCompleted;
      case 'stopped':
        return isStopped;
      case 'active':
        return isActive;
      case 'inactive':
        return !isActive;
      case 'running':
        return isRunning;
      case 'stalled':
        return isStalled;
      case 'errored':
        return isErrored;
      case 'checking':
        return isChecking;
      default:
        return true;
    }
  }
}

class ServerState {
  const ServerState([Map<String, dynamic>? raw]) : raw = raw ?? const {};

  final Map<String, dynamic> raw;

  ServerState merge(Map<String, dynamic> delta) => ServerState({...raw, ...delta});
  ServerState replace(Map<String, dynamic> next) => ServerState(next);

  int _int(String k) => _num(raw[k]).toInt();
  double _double(String k) => _num(raw[k]).toDouble();
  static num _num(dynamic v) => v is num ? v : (v is String ? (num.tryParse(v) ?? 0) : 0);

  int get dlInfoSpeed => _int('dl_info_speed');
  int get upInfoSpeed => _int('up_info_speed');
  int get dlInfoData => _int('dl_info_data');
  int get upInfoData => _int('up_info_data');
  int get dlRateLimit => _int('dl_rate_limit');
  int get upRateLimit => _int('up_rate_limit');
  int get freeSpaceOnDisk => _int('free_space_on_disk');
  bool get useAltSpeedLimits => raw['use_alt_speed_limits'] == true;
  String get connectionStatus => (raw['connection_status'] ?? 'unknown').toString();
  int get dhtNodes => _int('dht_nodes');
  bool get queueing => raw['queueing'] == true;
  String get externalIpV4 => (raw['last_external_address_v4'] ?? '').toString();
  String get externalIpV6 => (raw['last_external_address_v6'] ?? '').toString();
  int get alltimeDl => _int('alltime_dl');
  int get alltimeUl => _int('alltime_ul');
  double get globalRatio => _double('global_ratio');
  int get totalWastedSession => _int('total_wasted_session');
  int get totalQueuedSize => _int('total_queued_size');
  int get queuedIoJobs => _int('queued_io_jobs');
  int get averageTimeQueue => _int('average_time_queue');
  int get readCacheHits => _int('read_cache_hits');
  int get readCacheOverload => _int('read_cache_overload');
  int get writeCacheOverload => _int('write_cache_overload');
  int get totalBufferedIo => _int('total_buffered_io');
  int get queuedTrackerAnnounces => _int('queued_tracker_announces');
  int get requestLatency => _int('request_latency');
  bool get sessionState => raw['session_state'] != false;
  int get refreshInterval => _int('refresh_interval');
}

class SpeedSample {
  const SpeedSample(this.time, this.down, this.up);
  final DateTime time;
  final int down;
  final int up;
}

class CategoryInfo {
  const CategoryInfo({required this.name, this.savePath = '', this.ratioLimit = -2, this.seedingTimeLimit = -2, this.inactiveSeedingTimeLimit = -2, this.shareLimitsMode, this.shareLimitAction, this.raw = const {}});

  final String name;
  final String savePath;
  final double ratioLimit;
  final int seedingTimeLimit;
  final int inactiveSeedingTimeLimit;
  final String? shareLimitsMode;
  final String? shareLimitAction;
  final Map<String, dynamic> raw;

  factory CategoryInfo.fromJson(String name, Map<String, dynamic> json) {
    num n(String k, num fallback) => json[k] is num ? json[k] as num : fallback;
    return CategoryInfo(
      name: name,
      savePath: (json['savePath'] ?? '').toString(),
      ratioLimit: n('ratioLimit', -2).toDouble(),
      seedingTimeLimit: n('seedingTimeLimit', -2).toInt(),
      inactiveSeedingTimeLimit: n('inactiveSeedingTimeLimit', -2).toInt(),
      shareLimitsMode: json['shareLimitsMode'] as String?,
      shareLimitAction: json['shareLimitAction'] as String?,
      raw: Map<String, dynamic>.from(json),
    );
  }
}
