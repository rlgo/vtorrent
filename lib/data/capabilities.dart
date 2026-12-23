/// Parsed Web API version, e.g. `2.16.2`.
class ApiVersion implements Comparable<ApiVersion> {
  const ApiVersion(this.major, this.minor, this.patch);
  final int major;
  final int minor;
  final int patch;

  static const zero = ApiVersion(0, 0, 0);

  static ApiVersion parse(String? value) {
    final match = RegExp(r'(\d+)\.(\d+)(?:\.(\d+))?').firstMatch(value ?? '');
    if (match == null) return zero;
    return ApiVersion(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.tryParse(match.group(3) ?? '0') ?? 0,
    );
  }

  bool atLeast(int major, [int minor = 0, int patch = 0]) {
    final other = ApiVersion(major, minor, patch);
    return compareTo(other) >= 0;
  }

  @override
  int compareTo(ApiVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    return patch.compareTo(other.patch);
  }

  @override
  String toString() => '$major.$minor.$patch';

  @override
  bool operator ==(Object other) =>
      other is ApiVersion && other.major == major && other.minor == minor && other.patch == patch;

  @override
  int get hashCode => Object.hash(major, minor, patch);
}

/// Feature flags derived from the server's Web API version. Older servers hide
/// or adapt newer functionality instead of receiving unsupported requests.
class Capabilities {
  const Capabilities({
    this.appVersion = '',
    this.webApiVersion = '',
    this.api = ApiVersion.zero,
    this.qt = '',
    this.libtorrent = '',
    this.boost = '',
    this.openssl = '',
    this.bitness = 0,
  });

  final String appVersion;
  final String webApiVersion;
  final ApiVersion api;
  final String qt;
  final String libtorrent;
  final String boost;
  final String openssl;
  final int bitness;

  bool get isSupported => api.atLeast(2, 8, 0);
  bool get useStartStop => api.atLeast(2, 11, 0);
  bool get supportsCookiesManager => api.atLeast(2, 11, 3);
  bool get supportsTrackerWarnings => api.atLeast(2, 11, 7);
  bool get supportsMetadataPreview => api.atLeast(2, 11, 9);
  bool get supportsShareLimitAction => api.atLeast(2, 12, 0);
  bool get supportsComment => api.atLeast(2, 12, 1);
  bool get supportsTrackerTier => api.atLeast(2, 13, 0);
  bool get supportsStructuredAddResponse => api.atLeast(2, 14, 0);
  bool get supportsApiKey => api.atLeast(2, 14, 1);
  bool get supportsProcessInfo => api.atLeast(2, 15, 1);
  bool get supportsPieceAvailability => api.atLeast(2, 15, 1);
  bool get supportsFreeSpaceAtPath => api.atLeast(2, 15, 2);
  bool get supportsShareLimitMode => api.atLeast(2, 15, 3);
  bool get supportsRssClone => api.atLeast(2, 15, 4);
  bool get supportsSpeedLimits => api.atLeast(2, 16, 0);
  bool get supportsSessionPause => api.atLeast(2, 16, 0);
  bool get supportsDownloadFile => api.atLeast(2, 16, 0);
  bool get supportsSearchDownloadPost => api.atLeast(2, 16, 0);
  bool get supportsSearchStatusDetails => api.atLeast(2, 16, 1);
  bool get supportsCategoryLimits => api.atLeast(2, 16, 2);
  bool get supportsRssImportExport => api.atLeast(2, 17, 0);
  bool get supportsTorrentCreator => api.atLeast(2, 11, 0);
  bool get supportsDirectoryBrowser => api.atLeast(2, 8, 0);
  bool get supportsRssRefreshIntervalSetting => api.atLeast(2, 8, 0);

  Capabilities copyWith({
    String? appVersion,
    String? webApiVersion,
    ApiVersion? api,
    String? qt,
    String? libtorrent,
    String? boost,
    String? openssl,
    int? bitness,
  }) {
    return Capabilities(
      appVersion: appVersion ?? this.appVersion,
      webApiVersion: webApiVersion ?? this.webApiVersion,
      api: api ?? this.api,
      qt: qt ?? this.qt,
      libtorrent: libtorrent ?? this.libtorrent,
      boost: boost ?? this.boost,
      openssl: openssl ?? this.openssl,
      bitness: bitness ?? this.bitness,
    );
  }
}
