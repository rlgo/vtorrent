import '../models/torrent.dart';

/// Immutable portion of session state produced by `sync/maindata`.
class SyncSnapshot {
  const SyncSnapshot({
    this.rid = 0,
    this.torrents = const {},
    this.categories = const {},
    this.tags = const [],
    this.serverState = const ServerState(),
    this.isFull = true,
  });

  final int rid;
  final Map<String, Torrent> torrents;
  final Map<String, CategoryInfo> categories;
  final List<String> tags;
  final ServerState serverState;
  final bool isFull;

  SyncSnapshot copyWith({
    int? rid,
    Map<String, Torrent>? torrents,
    Map<String, CategoryInfo>? categories,
    List<String>? tags,
    ServerState? serverState,
    bool? isFull,
  }) {
    return SyncSnapshot(
      rid: rid ?? this.rid,
      torrents: torrents ?? this.torrents,
      categories: categories ?? this.categories,
      tags: tags ?? this.tags,
      serverState: serverState ?? this.serverState,
      isFull: isFull ?? this.isFull,
    );
  }
}

/// Applies a `sync/maindata` payload, handling both full snapshots and
/// incremental diffs.
SyncSnapshot applySyncDelta(SyncSnapshot current, Map<String, dynamic> delta) {
  final rid = (delta['rid'] as num?)?.toInt() ?? current.rid;
  final fullUpdate = delta['full_update'] == true || (current.rid == 0 && current.torrents.isEmpty);

  var torrents = fullUpdate ? <String, Torrent>{} : Map<String, Torrent>.from(current.torrents);
  final rawTorrents = delta['torrents'];
  if (rawTorrents is Map) {
    rawTorrents.forEach((key, value) {
      if (value is! Map) return;
      final hash = key.toString();
      final map = Map<String, dynamic>.from(value);
      if (!map.containsKey('hash')) map['hash'] = hash;
      if (fullUpdate) {
        torrents[hash] = Torrent(map);
      } else {
        final existing = torrents[hash];
        torrents[hash] = existing == null ? Torrent({...map, 'hash': hash}) : existing.merge(map);
      }
    });
  }
  final removed = delta['torrents_removed'];
  if (removed is List) {
    for (final hash in removed) {
      torrents.remove(hash.toString());
    }
  }

  var categories = fullUpdate ? <String, CategoryInfo>{} : Map<String, CategoryInfo>.from(current.categories);
  final rawCategories = delta['categories'];
  if (rawCategories is Map) {
    rawCategories.forEach((key, value) {
      if (value is Map) {
        categories[key.toString()] = CategoryInfo.fromJson(key.toString(), Map<String, dynamic>.from(value));
      }
    });
  }
  final removedCategories = delta['categories_removed'];
  if (removedCategories is List) {
    for (final name in removedCategories) {
      categories.remove(name.toString());
    }
  }

  var tags = List<String>.from(current.tags);
  final rawTags = delta['tags'];
  if (rawTags is List) {
    tags = rawTags.map((e) => e.toString()).toList();
  }
  final removedTags = delta['tags_removed'];
  if (removedTags is List) {
    final removedSet = removedTags.map((e) => e.toString()).toSet();
    tags = tags.where((t) => !removedSet.contains(t)).toList();
  }

  var serverState = current.serverState;
  final rawServer = delta['server_state'];
  if (rawServer is Map) {
    final serverMap = Map<String, dynamic>.from(rawServer);
    serverState = fullUpdate ? serverState.replace(serverMap) : serverState.merge(serverMap);
  }

  return SyncSnapshot(
    rid: rid,
    torrents: Map.unmodifiable(torrents),
    categories: Map.unmodifiable(categories),
    tags: List.unmodifiable(tags),
    serverState: serverState,
    isFull: fullUpdate,
  );
}
