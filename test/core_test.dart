import 'package:flutter_test/flutter_test.dart';
import 'package:vtorrent3/core/formatters.dart';
import 'package:vtorrent3/data/capabilities.dart';
import 'package:vtorrent3/data/sync_merger.dart';
import 'package:vtorrent3/models/profile.dart';
import 'package:vtorrent3/models/torrent.dart';

void main() {
  group('Fmt', () {
    test('formats bytes and speeds', () {
      expect(Fmt.bytes(0), '0 B');
      expect(Fmt.bytes(1024), '1.0 KiB');
      expect(Fmt.bytes(5 * 1024 * 1024), '5.0 MiB');
      expect(Fmt.bytes(1536 * 1024 * 1024), '1.5 GiB');
      expect(Fmt.speed(2 * 1024 * 1024), '2.0 MiB/s');
      expect(Fmt.speed(0), '0 B/s');
    });

    test('formats eta and duration', () {
      expect(Fmt.eta(8640000), '∞');
      expect(Fmt.eta(-1), '∞');
      expect(Fmt.eta(95), '1m 35s');
      expect(Fmt.duration(3661), '1h 1m 1s');
      expect(Fmt.duration(90061), '1d 1h 1m 1s');
    });

    test('extracts tracker host', () {
      expect(Fmt.hostFromUrl('https://tracker.example.com:443/announce'), 'tracker.example.com');
      expect(Fmt.hostFromUrl('udp://tracker.example:1337/announce'), 'tracker.example:1337');
      expect(Fmt.hostFromUrl(''), '');
    });
  });

  group('ApiVersion & Capabilities', () {
    test('parses and compares versions', () {
      final v = ApiVersion.parse('2.16.2');
      expect(v, const ApiVersion(2, 16, 2));
      expect(v.atLeast(2, 11, 0), isTrue);
      expect(v.atLeast(2, 16, 3), isFalse);
      expect(v.compareTo(ApiVersion.parse('2.11.4')), greaterThan(0));
    });

    test('derives feature flags for 5.3.1 / API 2.16.2', () {
      final caps = Capabilities(appVersion: 'v5.3.1', webApiVersion: '2.16.2', api: ApiVersion.parse('2.16.2'));
      expect(caps.useStartStop, isTrue);
      expect(caps.supportsMetadataPreview, isTrue);
      expect(caps.supportsShareLimitMode, isTrue);
      expect(caps.supportsCategoryLimits, isTrue);
      expect(caps.supportsRssClone, isTrue);
      expect(caps.supportsRssImportExport, isFalse);
      expect(caps.supportsTorrentCreator, isTrue);
    });

    test('derives legacy flags for qBittorrent 4.6 / API 2.8.3', () {
      final caps = Capabilities(appVersion: 'v4.6.7', webApiVersion: '2.8.3', api: ApiVersion.parse('2.8.3'));
      expect(caps.isSupported, isTrue);
      expect(caps.useStartStop, isFalse);
      expect(caps.supportsMetadataPreview, isFalse);
      expect(caps.supportsShareLimitAction, isFalse);
      expect(caps.supportsTorrentCreator, isFalse);
      expect(caps.supportsCookiesManager, isFalse);
    });
  });

  group('Profile.normalizeBaseUrl', () {
    test('adds scheme and strips trailing slash and api path', () {
      expect(Profile.normalizeBaseUrl('localhost:8080/'), 'http://localhost:8080');
      expect(Profile.normalizeBaseUrl('https://qbt.example.com/qbt/api/v2/'), 'https://qbt.example.com/qbt');
      expect(Profile.normalizeBaseUrl('http://127.0.0.1:8080'), 'http://127.0.0.1:8080');
    });

    test('validation rejects invalid addresses', () {
      expect(Profile.validateUrl(''), isNotNull);
      expect(Profile.validateUrl('ftp://example.com'), isNotNull);
      expect(Profile.validateUrl('https://user:pass@example.com'), isNotNull);
      expect(Profile.validateUrl('https://example.com/qbt'), isNull);
    });
  });

  group('Sync merger', () {
    final full = {
      'rid': 5,
      'full_update': true,
      'torrents': {
        'aaa': {'hash': 'aaa', 'name': 'Alpha', 'state': 'downloading', 'progress': 0.5, 'dlspeed': 100},
        'bbb': {'hash': 'bbb', 'name': 'Beta', 'state': 'uploading', 'progress': 1.0},
      },
      'categories': {
        'Linux': {'savePath': '/linux'},
      },
      'tags': ['iso', 'linux'],
      'server_state': {'dl_info_speed': 100, 'up_info_speed': 5, 'free_space_on_disk': 1000},
    };

    test('applies full snapshot', () {
      final snap = applySyncDelta(const SyncSnapshot(), full);
      expect(snap.rid, 5);
      expect(snap.torrents.length, 2);
      expect(snap.torrents['aaa']!.name, 'Alpha');
      expect(snap.categories['Linux']!.savePath, '/linux');
      expect(snap.tags, ['iso', 'linux']);
      expect(snap.serverState.dlInfoSpeed, 100);
    });

    test('merges incremental deltas and removes entries', () {
      final initial = applySyncDelta(const SyncSnapshot(), full);
      final delta = {
        'rid': 6,
        'full_update': false,
        'torrents': {
          'aaa': {'progress': 0.75, 'dlspeed': 250},
          'ccc': {'name': 'Gamma', 'state': 'stalledDL', 'progress': 0.1},
        },
        'torrents_removed': ['bbb'],
        'categories': {
          'Movies': {'savePath': '/movies'},
        },
        'categories_removed': <String>[],
        'tags': ['iso', 'linux', 'movie'],
        'server_state': {'dl_info_speed': 250},
      };
      final next = applySyncDelta(initial, delta);
      expect(next.rid, 6);
      expect(next.torrents.keys, unorderedEquals(['aaa', 'ccc']));
      expect(next.torrents['aaa']!.name, 'Alpha');
      expect(next.torrents['aaa']!.progress, 0.75);
      expect(next.torrents['aaa']!.dlspeed, 250);
      expect(next.torrents['ccc']!.hash, 'ccc');
      expect(next.torrents['ccc']!.name, 'Gamma');
      expect(next.categories.keys, unorderedEquals(['Linux', 'Movies']));
      expect(next.tags, contains('movie'));
      expect(next.serverState.dlInfoSpeed, 250);
      expect(next.serverState.upInfoSpeed, 5);
      expect(next.serverState.freeSpaceOnDisk, 1000);
    });

    test('replaces state on full update', () {
      final initial = applySyncDelta(const SyncSnapshot(), full);
      final next = applySyncDelta(initial, {
        'rid': 1,
        'full_update': true,
        'torrents': {
          'zzz': {'name': 'Zeta', 'state': 'stoppedUP', 'progress': 1.0},
        },
        'categories': <String, dynamic>{},
        'tags': <String>[],
        'server_state': {'dl_info_speed': 0},
      });
      expect(next.torrents.keys, ['zzz']);
      expect(next.categories, isEmpty);
      expect(next.tags, isEmpty);
      expect(next.serverState.upInfoSpeed, 0);
    });
  });

  group('Torrent classification', () {
    test('understands qBittorrent 4 and 5 state names', () {
      final v5 = Torrent({'hash': 'a', 'state': 'stoppedUP', 'progress': 1.0});
      expect(v5.isStopped, isTrue);
      expect(v5.isCompleted, isTrue);
      expect(v5.stateLabel, 'Completed');

      final legacy = Torrent({'hash': 'b', 'state': 'pausedDL', 'progress': 0.2});
      expect(legacy.isStopped, isTrue);
      expect(legacy.isDownloading, isFalse);
      expect(legacy.matchesStatus('stopped'), isTrue);

      final seeding = Torrent({'hash': 'c', 'state': 'uploading', 'progress': 1.0, 'upspeed': 10});
      expect(seeding.isSeeding, isTrue);
      expect(seeding.isActive, isTrue);
      expect(seeding.matchesStatus('active'), isTrue);

      final legacySeed = Torrent({'hash': 'd', 'state': 'stalledUP', 'progress': 1.0});
      expect(legacySeed.isSeeding, isTrue);
      expect(legacySeed.isStalled, isTrue);

      final dl = Torrent({'hash': 'e', 'state': 'forcedDL', 'progress': 0.4, 'dlspeed': 50});
      expect(dl.isDownloading, isTrue);
      expect(dl.isActive, isTrue);
      expect(dl.matchesStatus('downloading'), isTrue);
      expect(dl.matchesStatus('running'), isTrue);
    });

    test('parses tags from comma-separated string or list', () {
      expect(Torrent({'tags': 'iso, linux,  verified'}).tags, ['iso', 'linux', 'verified']);
      expect(Torrent({'tags': ['a', 'b']}).tags, ['a', 'b']);
      expect(Torrent({'tags': ''}).tags, isEmpty);
    });
  });
}
