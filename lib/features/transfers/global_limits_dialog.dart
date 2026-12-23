import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../state/app_providers.dart';
import '../../widgets/common.dart';

Future<void> showGlobalLimitsDialog(BuildContext context) {
  return showDialog<void>(context: context, builder: (_) => const _GlobalLimitsDialog());
}

class _GlobalLimitsDialog extends ConsumerStatefulWidget {
  const _GlobalLimitsDialog();

  @override
  ConsumerState<_GlobalLimitsDialog> createState() => _GlobalLimitsDialogState();
}

class _GlobalLimitsDialogState extends ConsumerState<_GlobalLimitsDialog> {
  late final TextEditingController _down;
  late final TextEditingController _up;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final state = ref.read(sessionProvider).sync.serverState;
    _down = TextEditingController(text: state.dlRateLimit > 0 ? _toKiB(state.dlRateLimit) : '');
    _up = TextEditingController(text: state.upRateLimit > 0 ? _toKiB(state.upRateLimit) : '');
  }

  String _toKiB(int bytes) {
    final kib = bytes / 1024;
    return kib == kib.roundToDouble() ? kib.round().toString() : kib.toStringAsFixed(1);
  }

  @override
  void dispose() {
    _down.dispose();
    _up.dispose();
    super.dispose();
  }

  int? _parseKiB(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return 0;
    final value = double.tryParse(trimmed);
    if (value == null || value < 0) return null;
    return (value * 1024).round();
  }

  Future<void> _save() async {
    final down = _parseKiB(_down.text);
    final up = _parseKiB(_up.text);
    if (down == null || up == null) {
      setState(() => _error = 'Enter a positive number of KiB/s, or leave the field empty for unlimited.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider.notifier).mutate((client) async {
        await client.setGlobalDownloadLimit(down);
        await client.setGlobalUploadLimit(up);
      });
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AppDialog(
      title: 'Global speed limits',
      subtitle: 'Applied to all transfers on this qBittorrent instance.',
      icon: Icons.speed_rounded,
      width: 470,
      actions: [
        AppButton(label: 'Cancel', onPressed: _busy ? null : () => Navigator.of(context).pop()),
        AppButton(label: 'Apply limits', variant: AppButtonVariant.primary, busy: _busy, onPressed: _save),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _down,
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                  decoration: const InputDecoration(labelText: 'Download limit (KiB/s)', hintText: 'Unlimited', prefixIcon: Icon(Icons.south_rounded, size: 17)),
                  onSubmitted: (_) => _save(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _up,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                  decoration: const InputDecoration(labelText: 'Upload limit (KiB/s)', hintText: 'Unlimited', prefixIcon: Icon(Icons.north_rounded, size: 17)),
                  onSubmitted: (_) => _save(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text('Leave a field empty for unlimited. 1 KiB/s = 1,024 bytes/s.', style: TextStyle(fontSize: 11.5, color: palette.muted)),
          const SizedBox(height: 8),
          Text('Current: ↓ ${Fmt.speed(ref.read(sessionProvider).sync.serverState.dlRateLimit)}  ·  ↑ ${Fmt.speed(ref.read(sessionProvider).sync.serverState.upRateLimit)}', style: TextStyle(fontSize: 12, color: palette.muted)),
          if (_error != null) ...[const SizedBox(height: 12), InlineError(message: _error!)],
        ],
      ),
    );
  }
}
