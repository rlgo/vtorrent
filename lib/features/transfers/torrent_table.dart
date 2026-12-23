import 'package:flutter/material.dart';

import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../models/torrent.dart';
import '../../widgets/data_table.dart';

class TorrentColumnSpec {
  const TorrentColumnSpec({
    required this.id,
    required this.label,
    required this.defaultWidth,
    this.minWidth = 56,
    this.optional = false,
    this.numeric = false,
    this.tooltip,
  });

  final String id;
  final String label;
  final double defaultWidth;
  final double minWidth;
  final bool optional;
  final bool numeric;
  final String? tooltip;
}

const kTorrentColumns = <TorrentColumnSpec>[
  TorrentColumnSpec(id: 'name', label: 'Name', defaultWidth: 232, minWidth: 180),
  TorrentColumnSpec(id: 'size', label: 'Size', defaultWidth: 84, minWidth: 64, numeric: true),
  TorrentColumnSpec(id: 'progress', label: 'Progress', defaultWidth: 102, minWidth: 84),
  TorrentColumnSpec(id: 'state', label: 'Status', defaultWidth: 118, minWidth: 84),
  TorrentColumnSpec(id: 'num_seeds', label: 'Seeds', defaultWidth: 58, minWidth: 48, numeric: true, tooltip: 'Seeds you are connected to. The full swarm count is in the tooltip and details panel.'),
  TorrentColumnSpec(id: 'num_leechers', label: 'Peers', defaultWidth: 58, minWidth: 48, numeric: true, tooltip: 'Peers you are connected to. The full swarm count is in the tooltip and details panel.'),
  TorrentColumnSpec(id: 'dlspeed', label: 'Down', defaultWidth: 86, minWidth: 70, numeric: true),
  TorrentColumnSpec(id: 'upspeed', label: 'Up', defaultWidth: 86, minWidth: 70, numeric: true),
  TorrentColumnSpec(id: 'eta', label: 'ETA', defaultWidth: 72, minWidth: 56, numeric: true),
  TorrentColumnSpec(id: 'ratio', label: 'Ratio', defaultWidth: 48, minWidth: 46, numeric: true),
  TorrentColumnSpec(id: 'category', label: 'Category', defaultWidth: 104, minWidth: 74),
  TorrentColumnSpec(id: 'tags', label: 'Tags', defaultWidth: 94, minWidth: 66),
  TorrentColumnSpec(id: 'added_on', label: 'Added', defaultWidth: 88, minWidth: 80, numeric: true, optional: true),
  TorrentColumnSpec(id: 'completed_on', label: 'Completed', defaultWidth: 94, minWidth: 80, numeric: true, optional: true),
  TorrentColumnSpec(id: 'tracker', label: 'Tracker', defaultWidth: 150, minWidth: 90, optional: true),
  TorrentColumnSpec(id: 'save_path', label: 'Save path', defaultWidth: 200, minWidth: 110, optional: true),
];

Color torrentStatusColor(Torrent t, AppPalette palette) {
  if (t.isErrored) return palette.danger;
  if (t.isStopped) return t.isCompleted ? palette.success : palette.muted;
  if (t.isSeeding) return palette.success;
  if (t.isDownloading) return t.isStalled ? palette.warning : palette.download;
  if (t.isChecking || t.isQueued || t.isMoving) return palette.warning;
  return palette.muted;
}

IconData torrentStatusIcon(Torrent t) {
  if (t.isErrored) return Icons.error_outline_rounded;
  if (t.isStopped) return t.isCompleted ? Icons.check_circle_outline_rounded : Icons.pause_circle_outline_rounded;
  if (t.isSeeding) return Icons.north_rounded;
  if (t.isDownloading) return t.isStalled ? Icons.hourglass_bottom_rounded : Icons.south_rounded;
  if (t.isChecking) return Icons.fact_check_outlined;
  if (t.isQueued) return Icons.schedule_rounded;
  if (t.isMoving) return Icons.drive_file_move_outline;
  return Icons.circle_outlined;
}

/// Builds the columns for the shared [AppDataTable] from the ordered specs.
/// The Name column is flexible so it absorbs the space freed by removing the
/// old checkbox column and any other spare width; all other columns are fixed.
List<AppTableColumn<Torrent>> buildTorrentTableColumns(Iterable<TorrentColumnSpec> specs) {
  return [
    for (final spec in specs)
      AppTableColumn<Torrent>(
        id: spec.id,
        label: spec.label,
        width: spec.id == 'name' ? null : spec.defaultWidth,
        flex: spec.id == 'name' ? 1 : 0,
        minWidth: spec.minWidth,
        numeric: spec.numeric,
        tooltip: spec.tooltip,
        horizontalPadding: 9,
        sortValue: _sortValueFor(spec.id),
        cell: (context, torrent) => _torrentCell(context, spec.id, torrent),
      ),
  ];
}

Comparable<dynamic> Function(Torrent) _sortValueFor(String id) {
  return (Torrent t) => switch (id) {
        'name' => t.name.toLowerCase(),
        'size' => t.totalSize,
        'progress' => t.progress,
        'state' => t.stateLabel.toLowerCase(),
        'num_seeds' => t.numSeeds,
        'num_leechers' => t.numLeechers,
        'dlspeed' => t.dlspeed,
        'upspeed' => t.upspeed,
        'eta' => t.isCompleted ? 0 : t.eta,
        'ratio' => t.ratio,
        'category' => t.category.toLowerCase(),
        'tags' => t.tags.join(',').toLowerCase(),
        'added_on' => t.addedOn,
        'completed_on' => t.completionOn,
        'tracker' => Fmt.hostFromUrl(t.tracker).toLowerCase(),
        'save_path' => t.savePath.toLowerCase(),
        _ => t.addedOn,
      };
}

Widget _rightText(BuildContext context, String text, TextStyle style) {
  return Align(alignment: Alignment.centerRight, child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style));
}

Widget _torrentCell(BuildContext context, String id, Torrent t) {
  final palette = context.palette;
  final colors = context.colors;
  final muted = TextStyle(fontSize: 12.5, color: palette.muted);
  switch (id) {
    case 'name':
      return Tooltip(
        message: t.name,
        waitDuration: const Duration(milliseconds: 800),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            t.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w400, color: colors.onSurface),
          ),
        ),
      );
    case 'size':
      return _rightText(context, Fmt.bytes(t.totalSize), muted);
    case 'progress':
      final color = torrentStatusColor(t, palette);
      return Row(
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: t.progress,
                minHeight: 5,
                color: color,
                backgroundColor: colors.onSurface.withValues(alpha: 0.08),
              ),
            ),
          ),
          const SizedBox(width: 7),
          SizedBox(
            width: 36,
            child: Text(
              Fmt.percent(t.progress, decimals: 0),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w400, color: colors.onSurface.withValues(alpha: 0.9)),
            ),
          ),
        ],
      );
    case 'state':
      final color = torrentStatusColor(t, palette);
      return Tooltip(
        message: t.errorDetail.isNotEmpty ? '${t.stateLabel} — ${t.errorDetail}' : t.stateLabel,
        waitDuration: const Duration(milliseconds: 700),
        child: Row(
          children: [
            Icon(torrentStatusIcon(t), size: 14, color: color),
            const SizedBox(width: 5),
            Expanded(child: Text(t.stateLabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: color))),
            if (t.hasTrackerError || t.hasTrackerWarning)
              Padding(
                padding: const EdgeInsets.only(left: 3),
                child: Icon(Icons.warning_amber_rounded, size: 12, color: t.hasTrackerError ? palette.danger : palette.warning),
              ),
          ],
        ),
      );
    case 'num_seeds':
      return Tooltip(
        message: 'Connected seeds: ${t.numSeeds} · Swarm seeds: ${t.numComplete}',
        child: _rightText(context, '${t.numSeeds}', TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: t.numSeeds > 0 ? palette.success : palette.muted)),
      );
    case 'num_leechers':
      return Tooltip(
        message: 'Connected peers: ${t.numLeechers} · Swarm peers: ${t.numIncomplete}',
        child: _rightText(context, '${t.numLeechers}', TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: t.numLeechers > 0 ? palette.download : palette.muted)),
      );
    case 'dlspeed':
      return _rightText(context, t.dlspeed > 0 ? Fmt.speed(t.dlspeed) : '—', TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: t.dlspeed > 0 ? palette.download : palette.muted));
    case 'upspeed':
      return _rightText(context, t.upspeed > 0 ? Fmt.speed(t.upspeed) : '—', TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: t.upspeed > 0 ? palette.success : palette.muted));
    case 'eta':
      return _rightText(context, t.isCompleted || t.isStopped ? '—' : Fmt.eta(t.eta), muted);
    case 'ratio':
      return _rightText(context, Fmt.ratio(t.ratio), TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: t.ratio >= 1 ? palette.success : palette.muted));
    case 'category':
      return Align(
        alignment: Alignment.centerLeft,
        child: t.category.isEmpty
            ? Text('—', style: muted)
            : Text(t.category, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: colors.onSurface.withValues(alpha: 0.88))),
      );
    case 'tags':
      final tags = t.tags;
      return Tooltip(
        message: tags.isEmpty ? 'No tags' : tags.join(', '),
        waitDuration: const Duration(milliseconds: 700),
        child: Align(
          alignment: Alignment.centerLeft,
          child: tags.isEmpty
              ? Text('—', style: muted)
              : Text(tags.join(', '), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: colors.onSurface.withValues(alpha: 0.82))),
        ),
      );
    case 'added_on':
      return _rightText(context, Fmt.dateTime(t.addedOn, withTime: false), muted);
    case 'completed_on':
      return _rightText(context, t.completionOn > 0 ? Fmt.dateTime(t.completionOn, withTime: false) : '—', muted);
    case 'tracker':
      final host = Fmt.hostFromUrl(t.tracker);
      return Align(
        alignment: Alignment.centerLeft,
        child: Text(host.isEmpty ? '—' : host, maxLines: 1, overflow: TextOverflow.ellipsis, style: host.isEmpty ? muted : TextStyle(fontSize: 12, color: colors.onSurface.withValues(alpha: 0.82))),
      );
    case 'save_path':
      return Tooltip(
        message: t.savePath,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(t.savePath, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontFamily: 'Menlo', color: palette.muted)),
        ),
      );
    default:
      return const SizedBox.shrink();
  }
}
