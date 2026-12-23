import 'dart:math' as math;

/// Human-friendly formatting helpers used across every feature.
class Fmt {
  static const _units = ['B', 'KiB', 'MiB', 'GiB', 'TiB', 'PiB'];

  static String bytes(num? value, {int decimals = 1}) {
    if (value == null) return '—';
    final v = value.toDouble();
    if (v.isNaN) return '—';
    if (v.abs() < 1) return '0 B';
    var size = v.abs();
    var unit = 0;
    while (size >= 1024 && unit < _units.length - 1) {
      size /= 1024;
      unit++;
    }
    final digits = unit == 0 ? 0 : (size >= 100 ? 0 : (size >= 10 ? decimals - 1 : decimals));
    final body = size.toStringAsFixed(math.max(0, digits));
    return '${v < 0 ? '-' : ''}$body ${_units[unit]}';
  }

  static String speed(num? bytesPerSecond) {
    if (bytesPerSecond == null) return '—';
    if (bytesPerSecond <= 0) return '0 B/s';
    return '${bytes(bytesPerSecond)}/s';
  }

  static String percent(num? fraction, {int decimals = 1}) {
    if (fraction == null) return '—';
    final p = fraction.clamp(0.0, 1.0) * 100;
    return '${p.toStringAsFixed(decimals)}%';
  }

  static String ratio(num? value) {
    if (value == null) return '—';
    if (value.isInfinite) return '∞';
    if (value < 0) return '—';
    return value.toStringAsFixed(2);
  }

  static String eta(int? seconds) {
    if (seconds == null || seconds < 0) return '∞';
    if (seconds == 8640000) return '∞';
    return duration(seconds, compact: true);
  }

  static String duration(int? seconds, {bool compact = false}) {
    if (seconds == null || seconds < 0) return '—';
    final d = seconds ~/ 86400;
    final h = (seconds % 86400) ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    if (compact) {
      if (d > 0) return '${d}d ${h}h';
      if (h > 0) return '${h}h ${m}m';
      if (m > 0) return '${m}m ${s}s';
      return '${s}s';
    }
    final parts = <String>[];
    if (d > 0) parts.add('${d}d');
    if (h > 0 || d > 0) parts.add('${h}h');
    if (m > 0 || h > 0 || d > 0) parts.add('${m}m');
    parts.add('${s}s');
    return parts.join(' ');
  }

  static String dateTime(num? epochSeconds, {bool withTime = true}) {
    if (epochSeconds == null || epochSeconds <= 0) return '—';
    final dt = DateTime.fromMillisecondsSinceEpoch((epochSeconds * 1000).round());
    String two(int n) => n.toString().padLeft(2, '0');
    final date = '${dt.year}-${two(dt.month)}-${two(dt.day)}';
    if (!withTime) return date;
    return '$date ${two(dt.hour)}:${two(dt.minute)}';
  }

  static String time(num? epochSeconds) {
    if (epochSeconds == null || epochSeconds <= 0) return '—';
    final dt = DateTime.fromMillisecondsSinceEpoch((epochSeconds * 1000).round());
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}';
  }

  static String hostFromUrl(String? url) {
    if (url == null || url.isEmpty) return '';
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return url;
    return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
  }

  static String limitFromKiB(num? kib) {
    if (kib == null || kib <= 0) return 'Unlimited';
    return '${bytes(kib * 1024)}/s';
  }

  static String compactNumber(num? value) {
    if (value == null) return '—';
    final abs = value.abs();
    if (abs >= 1e9) return '${(value / 1e9).toStringAsFixed(1)}B';
    if (abs >= 1e6) return '${(value / 1e6).toStringAsFixed(1)}M';
    if (abs >= 1e3) return '${(value / 1e3).toStringAsFixed(1)}K';
    return value.toStringAsFixed(0);
  }
}

String humanizeKey(String key) {
  const replacements = {
    'dl': 'Download',
    'ul': 'Upload',
    'up': 'Upload',
    'down': 'Download',
    'tmm': 'TMM',
    'dht': 'DHT',
    'pex': 'PeX',
    'lsd': 'LSD',
    'upnp': 'UPnP',
    'nat': 'NAT',
    'i2p': 'I2P',
    'ssl': 'SSL',
    'https': 'HTTPS',
    'webui': 'WebUI',
    'web': 'Web',
    'ui': 'UI',
    'api': 'API',
    'ip': 'IP',
    'ips': 'IPs',
    'url': 'URL',
    'urls': 'URLs',
    'rss': 'RSS',
    'utp': 'uTP',
    'tcp': 'TCP',
    'udp': 'UDP',
    'io': 'I/O',
    'os': 'OS',
    'id': 'ID',
    'ttl': 'TTL',
    'max': 'Max',
    'min': 'Min',
    'kb': 'KB',
    'smtp': 'SMTP',
    'dns': 'DNS',
    'dyndns': 'DynDNS',
    'ssrf': 'SSRF',
    'dsl': 'DSCP',
  };
  final words = key.split(RegExp(r'[_\s]+')).where((w) => w.isNotEmpty).toList();
  final out = <String>[];
  for (var i = 0; i < words.length; i++) {
    final w = words[i].toLowerCase();
    final mapped = replacements[w];
    if (mapped != null) {
      out.add(mapped);
    } else if (w == 'kb' || w == 'kib') {
      out.add(w == 'kb' ? 'KB' : 'KiB');
    } else {
      out.add(w[0].toUpperCase() + w.substring(1));
    }
  }
  return out.join(' ');
}
