import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/errors.dart';
import '../../models/torrent.dart';
import '../../state/app_providers.dart';
import '../../widgets/common.dart';
import 'add_torrent_dialog.dart';
import 'remote_directory_dialog.dart';
import 'speed_limits_dialog.dart';
import 'torrent_action_dialogs.dart';

Future<void> openAddTorrentDialog(
  BuildContext context,
  WidgetRef ref, {
  List<PickedTorrentFile> files = const [],
  String? links,
}) async {
  final result = await showAddTorrentDialog(context, initialFiles: files, initialLinks: links);
  if (result == null || !context.mounted) return;
  final parts = <String>[];
  if (result.added > 0) parts.add('added ${result.added}');
  if (result.pending > 0) parts.add('${result.pending} pending metadata');
  if (result.failed > 0) parts.add('${result.failed} failed');
  final message = parts.isEmpty ? 'Torrent submitted' : 'Torrents: ${parts.join(' · ')}';
  showAppSnack(context, message, error: result.added == 0 && result.pending == 0);
}

Future<void> _execute(BuildContext context, Future<void> Function() action, {String? success}) async {
  try {
    await action();
    if (context.mounted && success != null) showAppSnack(context, success);
  } catch (e) {
    if (context.mounted) showAppSnack(context, describeError(e), error: true);
  }
}

Future<void> exportTorrentToFile(BuildContext context, WidgetRef ref, Torrent torrent) async {
  final safe = torrent.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
  final location = await getSaveLocation(
    suggestedName: '${safe.isEmpty ? torrent.hash : safe}.torrent',
    acceptedTypeGroups: const [XTypeGroup(label: 'Torrent files', extensions: ['torrent'])],
  );
  if (location == null || !context.mounted) return;
  await _execute(context, () async {
    final client = ref.read(sessionProvider).client!;
    final bytes = await client.exportTorrent(torrent.hash);
    await File(location.path).writeAsBytes(bytes, flush: true);
  }, success: 'Saved ${p.basename(location.path)}');
}

Future<void> handleTransferAction(
  BuildContext context,
  WidgetRef ref,
  String action,
  List<String> hashes, {
  VoidCallback? onShowDetails,
}) async {
  final session = ref.read(sessionProvider);
  final notifier = ref.read(sessionProvider.notifier);
  final settings = ref.read(settingsProvider);
  final client = session.client;
  if (client == null) return;
  final torrents = hashes.map((h) => session.sync.torrents[h]).whereType<Torrent>().toList();
  final first = torrents.firstOrNull;
  final count = torrents.length;
  final noun = count == 1 ? 'torrent' : '$count torrents';

  switch (action) {
    case 'manageCategories':
      await showCategoryManagerDialog(context);
      return;
    case 'manageTags':
      await showTagsManagerDialog(context);
      return;
    case 'details':
      final hash = hashes.firstOrNull;
      if (hash == null) return;
      if (!session.selected.contains(hash)) {
        notifier.selectOnly(hash);
      } else {
        notifier.focus(hash);
      }
      onShowDetails?.call();
      return;
  }

  if (first == null) return;

  switch (action) {
    case 'start':
      await _execute(context, () => notifier.mutate((c) => c.startTorrents(hashes)), success: 'Started $noun');
    case 'stop':
      await _execute(context, () => notifier.mutate((c) => c.stopTorrents(hashes)), success: 'Stopped $noun');
    case 'force':
      final value = !first.forceStart;
      await _execute(context, () => notifier.mutate((c) => c.setForceStart(hashes, value)), success: value ? 'Force start enabled for $noun' : 'Force start disabled for $noun');
    case 'delete':
      var deleteFiles = false;
      if (settings.confirmDelete) {
        final choice = await showDeleteTorrentsDialog(context, count: count, totalSize: torrents.fold<int>(0, (sum, t) => sum + t.totalSize));
        if (choice == null || !context.mounted) return;
        deleteFiles = choice.deleteFiles;
      }
      // Without the confirmation dialog, files are never deleted implicitly.
      await _execute(
        context,
        () => notifier.mutate((c) => c.deleteTorrents(hashes, deleteFiles: deleteFiles)),
        success: deleteFiles ? 'Removed $noun and deleted files' : 'Removed $noun',
      );
    case 'recheck':
      if (settings.confirmRecheck) {
        final ok = await showConfirmDialog(
          context,
          title: 'Recheck $noun?',
          message: 'qBittorrent will verify all downloaded data on disk. Large torrents can take a long time and temporarily use more disk I/O.',
          confirmLabel: 'Recheck',
        );
        if (!ok || !context.mounted) return;
      }
      await _execute(context, () => notifier.mutate((c) => c.recheckTorrents(hashes)), success: 'Recheck queued for $noun');
    case 'reannounce':
      await _execute(context, () => notifier.mutate((c) => c.reannounceTorrents(hashes)), success: 'Reannounce requested for $noun');
    case 'prioUp':
      await _execute(context, () => notifier.mutate((c) => c.increasePriority(hashes)), success: 'Priority increased');
    case 'prioDown':
      await _execute(context, () => notifier.mutate((c) => c.decreasePriority(hashes)), success: 'Priority decreased');
    case 'prioTop':
      await _execute(context, () => notifier.mutate((c) => c.topPriority(hashes)), success: 'Moved to top of queue');
    case 'prioBottom':
      await _execute(context, () => notifier.mutate((c) => c.bottomPriority(hashes)), success: 'Moved to bottom of queue');
    case 'autoTmm':
      final value = !first.autoTmm;
      await _execute(context, () => notifier.mutate((c) => c.setAutoManagement(hashes, value)), success: value ? 'Automatic management enabled for $noun' : 'Automatic management disabled for $noun');
    case 'seq':
      await _execute(context, () => notifier.mutate((c) => c.toggleSequentialDownload(hashes)), success: 'Sequential download toggled for $noun');
    case 'flp':
      await _execute(context, () => notifier.mutate((c) => c.toggleFirstLastPiecePriority(hashes)), success: 'First/last piece priority toggled for $noun');
    case 'super':
      final value = !first.superSeeding;
      await _execute(context, () => notifier.mutate((c) => c.setSuperSeeding(hashes, value)), success: value ? 'Super seeding enabled for $noun' : 'Super seeding disabled for $noun');
    case 'location':
      final picked = await showSetLocationDialog(context, initialPath: first.savePath, count: count);
      if (picked == null || !context.mounted) return;
      await _execute(context, () => notifier.mutate((c) => c.setLocation(hashes, picked)), success: 'Location updated for $noun');
    case 'rename':
      final name = await showTextPrompt(
        context,
        title: 'Rename torrent',
        label: 'Torrent name',
        initial: first.name,
        helper: 'This changes the display name inside qBittorrent. Files on disk are not renamed.',
        validator: (value) => value.isEmpty ? 'Enter a name.' : null,
      );
      if (name == null || name == first.name || !context.mounted) return;
      await _execute(context, () => notifier.mutate((c) => c.renameTorrent(first.hash, name)), success: 'Torrent renamed');
    case 'category':
      final same = torrents.every((t) => t.category == first.category);
      final choice = await showSetCategoryDialog(context, initial: same ? first.category : null);
      if (choice == null || !context.mounted) return;
      await _execute(context, () => notifier.mutate((c) => c.setCategory(hashes, choice.category)), success: 'Category updated for $noun');
    case 'tags':
      final result = await showSetTagsDialog(context, allTags: session.sync.tags, initialTags: first.tags.toSet());
      if (result == null || !context.mounted) return;
      final allTags = session.sync.tags;
      await _execute(context, () async {
        await notifier.mutate((c) async {
          final newTags = result.where((t) => !allTags.contains(t)).toList();
          if (newTags.isNotEmpty) await c.createTags(newTags);
          for (final hash in hashes) {
            final t = session.sync.torrents[hash];
            if (t == null) continue;
            final current = t.tags.toSet();
            final toAdd = result.difference(current).toList();
            final toRemove = current.difference(result).toList();
            if (toAdd.isNotEmpty) await c.addTags([hash], toAdd);
            if (toRemove.isNotEmpty) await c.removeTags([hash], toRemove);
          }
        });
      }, success: 'Tags updated for $noun');
    case 'limits':
      final result = await showTorrentLimitsDialog(context, currentDown: first.dlLimit, currentUp: first.upLimit, count: count);
      if (result == null || !context.mounted) return;
      await _execute(
        context,
        () => notifier.mutate((c) async {
          await c.setTorrentDownloadLimit(hashes, result.downloadBytes);
          await c.setTorrentUploadLimit(hashes, result.uploadBytes);
        }),
        success: 'Speed limits updated for $noun',
      );
    case 'shareLimits':
      final caps = session.capabilities!;
      final result = await showShareLimitsDialog(
        context,
        first: first,
        supportsAction: caps.supportsShareLimitAction,
        supportsMode: caps.supportsShareLimitMode,
        count: count,
      );
      if (result == null || !context.mounted) return;
      await _execute(
        context,
        () => notifier.mutate((c) => c.setShareLimits(
              hashes,
              ratioLimit: result.ratioLimit,
              seedingTimeLimit: result.seedingTimeLimit,
              inactiveSeedingTimeLimit: result.inactiveSeedingTimeLimit,
              shareLimitAction: result.action,
              shareLimitsMode: result.mode,
              supportsAction: caps.supportsShareLimitAction,
              supportsMode: caps.supportsShareLimitMode,
            )),
        success: 'Share limits updated for $noun',
      );
    case 'comment':
      final comment = await showTextPrompt(
        context,
        title: 'Set comment',
        label: 'Comment',
        initial: first.comment,
        maxLines: 4,
        helper: 'An empty comment clears it. Comments are stored in the torrent metadata.',
        validator: (_) => null,
        confirmLabel: 'Save comment',
      );
      if (comment == null || !context.mounted) return;
      await _execute(context, () => notifier.mutate((c) => c.setComment(hashes, comment)), success: 'Comment updated');
    case 'copyMagnet':
      final links = torrents.map((t) => t.magnetUri).join('\n');
      copyToClipboard(context, links, message: count == 1 ? 'Magnet link copied' : '${count} magnet links copied');
    case 'export':
      await exportTorrentToFile(context, ref, first);
    case 'globalLimits':
      await showSpeedLimitsDialog(context);
    case 'copyName':
      copyToClipboard(context, torrents.map((t) => t.name).join('\n'), message: 'Name copied');
    case 'copyPath':
      copyToClipboard(context, first.savePath, message: 'Save path copied');
    case 'browseLocation':
      await showRemoteDirectoryDialog(context, initialPath: first.savePath, title: 'Torrent folder on server');
  }
}
