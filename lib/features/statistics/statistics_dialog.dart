import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../state/app_providers.dart';
import '../../widgets/common.dart';
import '../../widgets/app_icons.dart';

Future<void> showStatisticsDialog(BuildContext context) {
  return showDialog<void>(context: context, builder: (_) => const _StatisticsDialog());
}

class _StatisticsDialog extends ConsumerWidget {
  const _StatisticsDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final state = session.sync.serverState;
    final history = session.speedHistory;
    final palette = context.palette;
    final cacheHitRate = state.readCacheHits; // ratio 0..1 in qBittorrent

    final main = <({String label, String value, String? hint})>[
      (label: 'All-time download', value: Fmt.bytes(state.alltimeDl), hint: null),
      (label: 'All-time upload', value: Fmt.bytes(state.alltimeUl), hint: null),
      (label: 'All-time ratio', value: Fmt.ratio(state.globalRatio), hint: null),
      (label: 'Session download', value: Fmt.bytes(state.dlInfoData), hint: 'Since qBittorrent started'),
      (label: 'Session upload', value: Fmt.bytes(state.upInfoData), hint: 'Since qBittorrent started'),
      (label: 'Free disk space', value: Fmt.bytes(state.freeSpaceOnDisk), hint: 'On the default save disk'),
      (label: 'Download speed', value: Fmt.speed(state.dlInfoSpeed), hint: 'Limit ${state.dlRateLimit > 0 ? Fmt.speed(state.dlRateLimit) : 'unlimited'}'),
      (label: 'Upload speed', value: Fmt.speed(state.upInfoSpeed), hint: 'Limit ${state.upRateLimit > 0 ? Fmt.speed(state.upRateLimit) : 'unlimited'}'),
      (label: 'Connection status', value: _connectionLabel(state.connectionStatus), hint: state.externalIpV4.isEmpty ? null : 'External ${state.externalIpV4}'),
      (label: 'DHT nodes', value: '${state.dhtNodes}', hint: null),
    ];

    final performance = <({String label, String value, String? hint})>[
      (label: 'Session waste', value: Fmt.bytes(state.totalWastedSession), hint: 'Discarded protocol data'),
      (label: 'Total queued size', value: Fmt.bytes(state.totalQueuedSize), hint: null),
      (label: 'Queued I/O jobs', value: '${state.queuedIoJobs}', hint: null),
      (label: 'Average queue time', value: '${state.averageTimeQueue} ms', hint: null),
      (label: 'Queued tracker announces', value: '${state.queuedTrackerAnnounces}', hint: null),
      (label: 'Request latency', value: '${state.requestLatency} ms', hint: 'Peer request to response'),
      (label: 'Read cache hits', value: '${(cacheHitRate * 100).toStringAsFixed(1)}%', hint: null),
      (label: 'Read cache overload', value: '${state.readCacheOverload}%', hint: null),
      (label: 'Write cache overload', value: '${state.writeCacheOverload}%', hint: null),
      (label: 'Buffered I/O', value: Fmt.bytes(state.totalBufferedIo), hint: null),
    ];

    return AppDialog(
      title: 'Statistics',
      icon: AppIcons.queryStats,
      width: 820,
      actions: [AppButton(label: 'Close', onPressed: () => Navigator.of(context).pop())],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            decoration: BoxDecoration(color: palette.panelAlt.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(11), border: Border.all(color: palette.border)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('Transfer speed', style: context.texts.titleSmall?.copyWith(fontSize: 13))),
                    Text('last ${history.length} samples', style: TextStyle(fontSize: 11, color: palette.muted)),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 14,
                  runSpacing: 4,
                  children: [
                    _Legend(color: palette.download, label: 'Download ${Fmt.speed(state.dlInfoSpeed)}'),
                    _Legend(color: palette.success, label: 'Upload ${Fmt.speed(state.upInfoSpeed)}'),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 150,
                  child: history.length < 2
                      ? Center(child: Text('Collecting samples…', style: TextStyle(fontSize: 12.5, color: palette.muted)))
                      : CustomPaint(painter: _SpeedChartPainter(history.map((e) => e.down.toDouble()).toList(), history.map((e) => e.up.toDouble()).toList(), palette.download, palette.success, palette.border)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const SectionLabel('Transfer & capacity'),
          _StatList(entries: main),
          const SizedBox(height: 16),
          const SectionLabel('Performance & cache'),
          _StatList(entries: performance),
        ],
      ),
    );
  }

  String _connectionLabel(String raw) {
    switch (raw.toLowerCase()) {
      case 'connected':
        return 'Connected';
      case 'firewalled':
        return 'Firewalled';
      case 'disconnected':
        return 'Disconnected';
      default:
        return raw.isEmpty ? '—' : raw;
    }
  }
}

class _StatList extends StatelessWidget {
  const _StatList({required this.entries});
  final List<({String label, String value, String? hint})> entries;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 560 ? 2 : 1;
        final rows = (entries.length / columns).ceil();
        final columnsWidgets = <Widget>[];
        for (var c = 0; c < columns; c++) {
          final start = c * rows;
          if (start >= entries.length) break;
          final slice = entries.sublist(start, math.min(start + rows, entries.length));
          if (c > 0) columnsWidgets.add(const SizedBox(width: 24));
          columnsWidgets.add(
            Expanded(
              child: Column(
                children: [
                  for (var i = 0; i < slice.length; i++) ...[
                    if (i > 0) Divider(height: 1, thickness: 1, color: palette.border.withValues(alpha: 0.55)),
                    _StatRow(entry: slice[i]),
                  ],
                ],
              ),
            ),
          );
        }
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: columnsWidgets);
      },
    );
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow({required this.entry});
  final ({String label, String value, String? hint}) entry;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(entry.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: palette.muted)),
          ),
          if (entry.hint != null) ...[
            const SizedBox(width: 8),
            Flexible(
              child: Text(entry.hint!, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: TextStyle(fontSize: 10.5, color: palette.muted.withValues(alpha: 0.85))),
            ),
          ],
          const SizedBox(width: 8),
          Text(
            entry.value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()]),
          ),
        ],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 14, height: 3, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
        const SizedBox(width: 5),
        Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: context.palette.muted)),
      ],
    );
  }
}

class _SpeedChartPainter extends CustomPainter {
  _SpeedChartPainter(this.down, this.up, this.downColor, this.upColor, this.gridColor);
  final List<double> down;
  final List<double> up;
  final Color downColor;
  final Color upColor;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 6.0;
    const bottomPad = 16.0;
    final chartH = size.height - bottomPad;
    final chartW = size.width - leftPad * 2;
    if (chartW <= 0 || chartH <= 0) return;

    final gridPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.55)
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final y = chartH * i / 3;
      canvas.drawLine(Offset(leftPad, y), Offset(leftPad + chartW, y), gridPaint);
    }

    final maxValue = math.max(1024.0, [...down, ...up].fold<double>(0, math.max) * 1.15);
    List<Offset> points(List<double> values) {
      final n = values.length;
      return List.generate(n, (i) {
        final x = leftPad + chartW * (n == 1 ? 0 : i / (n - 1));
        final y = chartH - chartH * (values[i] / maxValue).clamp(0.0, 1.0);
        return Offset(x, y);
      });
    }

    void drawSeries(List<double> values, Color color) {
      final pts = points(values);
      if (pts.length < 2) return;
      final line = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (var i = 1; i < pts.length; i++) {
        final prev = pts[i - 1];
        final cur = pts[i];
        final cx = (prev.dx + cur.dx) / 2;
        line.cubicTo(cx, prev.dy, cx, cur.dy, cur.dx, cur.dy);
      }
      final fill = Path.from(line)
        ..lineTo(pts.last.dx, chartH)
        ..lineTo(pts.first.dx, chartH)
        ..close();
      final fillPaint = Paint()
        ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color.withValues(alpha: 0.24), color.withValues(alpha: 0.0)]).createShader(Rect.fromLTWH(0, 0, size.width, chartH));
      canvas.drawPath(fill, fillPaint);
      canvas.drawPath(
        line,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.9
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.drawCircle(pts.last, 3.2, Paint()..color = color);
    }

    drawSeries(up, upColor);
    drawSeries(down, downColor);

    // Peak label at the top-left and a zero baseline label at the bottom-right.
    _text(canvas, Fmt.speed(maxValue / 1.15), const Offset(leftPad + 2, 1), gridColor.withValues(alpha: 0.95));
    _text(canvas, 'now', Offset(size.width - leftPad - 22, chartH + 3), gridColor.withValues(alpha: 0.95));
  }

  void _text(Canvas canvas, String text, Offset offset, Color color) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: TextStyle(fontSize: 9.5, color: color, fontWeight: FontWeight.w600)),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(covariant _SpeedChartPainter oldDelegate) => oldDelegate.down.length != down.length || oldDelegate.down.lastOrNull != down.lastOrNull || oldDelegate.up.lastOrNull != up.lastOrNull;
}
