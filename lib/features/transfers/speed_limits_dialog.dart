import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/theme.dart';
import '../../state/app_providers.dart';
import '../../widgets/common.dart';
import '../../widgets/app_icons.dart';

Future<void> showSpeedLimitsDialog(BuildContext context) {
  return showDialog<void>(context: context, builder: (_) => const _SpeedLimitsDialog());
}

class _SpeedLimitsDialog extends ConsumerStatefulWidget {
  const _SpeedLimitsDialog();

  @override
  ConsumerState<_SpeedLimitsDialog> createState() => _SpeedLimitsDialogState();
}

class _SpeedLimitsDialogState extends ConsumerState<_SpeedLimitsDialog> {
  final _down = TextEditingController();
  final _up = TextEditingController();
  final _altDown = TextEditingController();
  final _altUp = TextEditingController();
  bool _busy = false;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _down.dispose();
    _up.dispose();
    _altDown.dispose();
    _altUp.dispose();
    super.dispose();
  }

  String _toKiB(int bytes) {
    final kib = bytes / 1024;
    return kib == kib.roundToDouble() ? kib.round().toString() : kib.toStringAsFixed(1);
  }

  void _applyToControllers(SpeedLimits limits) {
    _down.text = limits.dlLimit > 0 ? _toKiB(limits.dlLimit) : '';
    _up.text = limits.upLimit > 0 ? _toKiB(limits.upLimit) : '';
    _altDown.text = limits.altDlLimit > 0 ? _toKiB(limits.altDlLimit) : '';
    _altUp.text = limits.altUpLimit > 0 ? _toKiB(limits.altUpLimit) : '';
  }

  Future<void> _load() async {
    final client = ref.read(sessionProvider).client;
    final cached = ref.read(sessionProvider).speedLimits;
    if (client == null) {
      _applyToControllers(cached);
      if (mounted) setState(() => _loading = false);
      return;
    }
    try {
      final raw = await client.getSpeedLimits();
      final limits = SpeedLimits.fromApi(raw);
      if (!mounted) return;
      ref.read(sessionProvider.notifier).updateSpeedLimits(limits);
      _applyToControllers(limits);
      setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      _applyToControllers(cached);
      setState(() {
        _loading = false;
        _error = describeError(e);
      });
    }
  }

  int? _parseKiB(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return 0;
    final value = double.tryParse(trimmed);
    if (value == null || value < 0) return null;
    return (value * 1024).round();
  }

  Widget _field({
    required Key key,
    required TextEditingController controller,
    required String label,
    required IconData icon,
    bool autofocus = false,
  }) {
    return TextField(
      key: key,
      controller: controller,
      autofocus: autofocus,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
      decoration: InputDecoration(labelText: label, hintText: 'Unlimited', prefixIcon: Icon(icon, size: 17)),
      onSubmitted: (_) => _save(),
    );
  }

  Future<void> _save() async {
    final down = _parseKiB(_down.text);
    final up = _parseKiB(_up.text);
    final altDown = _parseKiB(_altDown.text);
    final altUp = _parseKiB(_altUp.text);
    if (down == null || up == null || altDown == null || altUp == null) {
      setState(() => _error = 'Enter a positive number of KiB/s, or leave the field empty for unlimited.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final limits = SpeedLimits(dlLimit: down, upLimit: up, altDlLimit: altDown, altUpLimit: altUp);
    try {
      await ref.read(sessionProvider.notifier).mutate(
            (client) => client.setSpeedLimits(dlLimit: down, upLimit: up, altDlLimit: altDown, altUpLimit: altUp),
          );
      ref.read(sessionProvider.notifier).updateSpeedLimits(limits);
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
    final server = ref.read(sessionProvider).sync.serverState;
    final altActive = server.useAltSpeedLimits;
    return AppDialog(
      title: 'Speed limits',
      subtitle: 'Set global limits and alternative limits used when Alt speed mode is enabled.',
      icon: AppIcons.speed,
      width: 560,
      actions: [
        AppButton(label: 'Cancel', onPressed: _busy ? null : () => Navigator.of(context).pop()),
        AppButton(label: 'Apply limits', variant: AppButtonVariant.primary, busy: _busy, onPressed: _loading || _busy ? null : _save),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_loading)
            const SizedBox(height: 130, child: Center(child: CircularProgressIndicator()))
          else ...[
            _SectionHeading(title: 'Global limits', active: !altActive, activeLabel: 'Active'),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _field(
                    key: const ValueKey('speed-limit-dl'),
                    controller: _down,
                    label: 'Download limit (KiB/s)',
                    icon: AppIcons.south,
                    autofocus: true,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _field(
                    key: const ValueKey('speed-limit-up'),
                    controller: _up,
                    label: 'Upload limit (KiB/s)',
                    icon: AppIcons.north,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _SectionHeading(title: 'Alternative limits', active: altActive, activeLabel: 'In use'),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _field(
                    key: const ValueKey('speed-limit-alt-dl'),
                    controller: _altDown,
                    label: 'Alternative download (KiB/s)',
                    icon: AppIcons.south,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _field(
                    key: const ValueKey('speed-limit-alt-up'),
                    controller: _altUp,
                    label: 'Alternative upload (KiB/s)',
                    icon: AppIcons.north,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'Leave a field empty for unlimited. 1 KiB/s = 1,024 bytes/s. '
              '${altActive ? 'Alt speed mode is ON, so alternative limits are currently applied.' : 'Alt speed mode is OFF, so global limits are currently applied.'}',
              style: TextStyle(fontSize: 11.5, color: palette.muted, height: 1.35),
            ),
          ],
          if (_error != null) ...[const SizedBox(height: 12), InlineError(message: _error!)],
        ],
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.title, required this.active, required this.activeLabel});
  final String title;
  final bool active;
  final String activeLabel;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colors = context.colors;
    return Row(
      children: [
        Expanded(
          child: Text(
            title.toUpperCase(),
            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 0.8, color: palette.muted),
          ),
        ),
        if (active)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(color: colors.primary.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(20)),
            child: Text(activeLabel, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: colors.primary)),
          ),
      ],
    );
  }
}
