import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../state/app_providers.dart';
import '../../widgets/common.dart';

Future<void> showCookiesDialog(BuildContext context) {
  return showDialog<void>(context: context, builder: (_) => const _CookiesDialog());
}

class _CookiesDialog extends ConsumerStatefulWidget {
  const _CookiesDialog();

  @override
  ConsumerState<_CookiesDialog> createState() => _CookiesDialogState();
}

class _CookiesDialogState extends ConsumerState<_CookiesDialog> {
  List<Map<String, dynamic>> _cookies = const [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final client = ref.read(clientProvider);
    if (client == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await client.getCookies();
      if (!mounted) return;
      setState(() {
        _cookies = raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = describeError(e);
      });
    }
  }

  Future<void> _save(List<Map<String, dynamic>> next) async {
    final client = ref.read(clientProvider);
    if (client == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await client.setCookies(next);
      if (!mounted) return;
      setState(() {
        _cookies = next;
        _busy = false;
      });
      showAppSnack(context, 'Download cookies updated');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = describeError(e);
      });
    }
  }

  Future<void> _edit({Map<String, dynamic>? existing, int? index}) async {
    final result = await showDialog<Map<String, dynamic>>(context: context, builder: (_) => _CookieEditorDialog(existing: existing));
    if (result == null || !mounted) return;
    final next = _cookies.map((e) => Map<String, dynamic>.from(e)).toList();
    if (index == null) {
      next.add(result);
    } else {
      next[index] = result;
    }
    await _save(next);
  }

  Future<void> _delete(int index) async {
    final cookie = _cookies[index];
    final ok = await showConfirmDialog(
      context,
      title: 'Remove cookie?',
      message: 'qBittorrent will no longer send the “${cookie['name']}” cookie for ${cookie['domain']} when downloading .torrent files.',
      confirmLabel: 'Remove cookie',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final next = _cookies.map((e) => Map<String, dynamic>.from(e)).toList()..removeAt(index);
    await _save(next);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AppDialog(
      title: 'Download cookies',
      subtitle: 'Cookies qBittorrent sends when fetching .torrent files from private trackers and other sites that require a session.',
      icon: Icons.cookie_outlined,
      width: 780,
      actions: [
        AppButton(label: 'Close', onPressed: () => Navigator.of(context).pop()),
        AppButton(label: 'Add cookie', icon: Icons.add_rounded, variant: AppButtonVariant.primary, onPressed: _busy ? null : () => _edit()),
      ],
      child: SizedBox(
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error != null) ...[InlineError(message: _error!), const SizedBox(height: 8)],
            Expanded(
              child: _loading
                  ? const LoadingView(label: 'Loading cookies…')
                  : _cookies.isEmpty
                      ? EmptyState(
                          icon: Icons.cookie_outlined,
                          title: 'No download cookies',
                          message: 'Add a cookie when a private site requires you to be signed in to download its .torrent files. This is separate from your qBittorrent login.',
                          action: AppButton(label: 'Add cookie', icon: Icons.add_rounded, variant: AppButtonVariant.primary, onPressed: () => _edit()),
                        )
                      : Container(
                          decoration: BoxDecoration(color: context.isDark ? const Color(0xFF0C121A) : Colors.white, borderRadius: BorderRadius.circular(9), border: Border.all(color: palette.border)),
                          child: Column(
                            children: [
                              Container(
                                height: 32,
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                decoration: BoxDecoration(color: palette.panelAlt, borderRadius: const BorderRadius.vertical(top: Radius.circular(8)), border: Border(bottom: BorderSide(color: palette.border))),
                                child: Row(
                                  children: [
                                    Expanded(flex: 3, child: Text('DOMAIN', style: _head(palette))),
                                    Expanded(flex: 2, child: Text('NAME', style: _head(palette))),
                                    Expanded(flex: 2, child: Text('VALUE', style: _head(palette))),
                                    SizedBox(width: 100, child: Text('EXPIRES', style: _head(palette))),
                                    const SizedBox(width: 60),
                                  ],
                                ),
                              ),
                              Expanded(
                                child: ListView.separated(
                                  itemCount: _cookies.length,
                                  separatorBuilder: (_, _) => Divider(height: 1, color: palette.border.withValues(alpha: 0.5)),
                                  itemBuilder: (context, i) {
                                    final c = _cookies[i];
                                    final exp = (c['expirationDate'] as num?)?.toInt() ?? 0;
                                    return Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      child: Row(
                                        children: [
                                          Expanded(flex: 3, child: Text((c['domain'] ?? '').toString(), overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontFamily: 'Menlo'))),
                                          Expanded(flex: 2, child: Text((c['name'] ?? '').toString(), overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontFamily: 'Menlo'))),
                                          Expanded(flex: 2, child: Text((c['value'] ?? '').toString(), overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontFamily: 'Menlo', color: palette.muted))),
                                          SizedBox(width: 100, child: Text(exp > 0 ? Fmt.dateTime(exp, withTime: false) : 'Session', style: TextStyle(fontSize: 12, color: palette.muted))),
                                          SizedBox(
                                            width: 60,
                                            child: Row(
                                              mainAxisAlignment: MainAxisAlignment.end,
                                              children: [
                                                AppIconButton(compact: true, icon: Icons.edit_outlined, tooltip: 'Edit cookie', onPressed: _busy ? null : () => _edit(existing: c, index: i)),
                                                AppIconButton(compact: true, icon: Icons.delete_outline_rounded, tooltip: 'Remove cookie', color: palette.danger, onPressed: _busy ? null : () => _delete(i)),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
            ),
            const SizedBox(height: 8),
            Text('Cookies are stored on the qBittorrent server, not on this Mac. Treat them like passwords.', style: TextStyle(fontSize: 11.5, color: palette.muted)),
          ],
        ),
      ),
    );
  }

  TextStyle _head(AppPalette palette) => TextStyle(fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.6, color: palette.muted);
}

class _CookieEditorDialog extends StatefulWidget {
  const _CookieEditorDialog({this.existing});
  final Map<String, dynamic>? existing;

  @override
  State<_CookieEditorDialog> createState() => _CookieEditorDialogState();
}

class _CookieEditorDialogState extends State<_CookieEditorDialog> {
  late final _name = TextEditingController(text: (widget.existing?['name'] ?? '').toString());
  late final _value = TextEditingController(text: (widget.existing?['value'] ?? '').toString());
  late final _domain = TextEditingController(text: (widget.existing?['domain'] ?? '').toString());
  late final _path = TextEditingController(text: (widget.existing?['path'] ?? '/').toString());
  late final _expiration = TextEditingController(text: ((widget.existing?['expirationDate'] as num?)?.toInt() ?? 0) > 0 ? (widget.existing!['expirationDate'] as num).toInt().toString() : '');
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _value.dispose();
    _domain.dispose();
    _path.dispose();
    _expiration.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    final domain = _domain.text.trim();
    final value = _value.text;
    if (name.isEmpty) return setState(() => _error = 'Enter the cookie name.');
    if (domain.isEmpty) return setState(() => _error = 'Enter the cookie domain (for example tracker.example).');
    var expiration = 0;
    final expText = _expiration.text.trim();
    if (expText.isNotEmpty) {
      final parsed = int.tryParse(expText);
      if (parsed == null || parsed < 0) return setState(() => _error = 'Expiration must be a Unix timestamp in seconds, or empty for a session cookie.');
      expiration = parsed;
    }
    Navigator.of(context).pop({
      'name': name,
      'value': value,
      'domain': domain,
      'path': _path.text.trim().isEmpty ? '/' : _path.text.trim(),
      'expirationDate': expiration,
    });
  }

  @override
  Widget build(BuildContext context) {
    return AppDialog(
      title: widget.existing == null ? 'Add cookie' : 'Edit cookie',
      subtitle: 'This cookie is sent by qBittorrent when it downloads .torrent files.',
      icon: Icons.cookie_outlined,
      width: 520,
      actions: [
        AppButton(label: 'Cancel', onPressed: () => Navigator.of(context).pop()),
        AppButton(label: 'Save cookie', variant: AppButtonVariant.primary, onPressed: _submit),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: TextField(controller: _name, autofocus: true, decoration: const InputDecoration(labelText: 'Name', hintText: 'session'))),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: _domain, decoration: const InputDecoration(labelText: 'Domain', hintText: 'tracker.example'))),
            ],
          ),
          const SizedBox(height: 12),
          TextField(controller: _value, decoration: const InputDecoration(labelText: 'Value', hintText: 'Cookie value', prefixIcon: Icon(Icons.key_rounded, size: 17))),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: TextField(controller: _path, decoration: const InputDecoration(labelText: 'Path', hintText: '/'))),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: _expiration, decoration: const InputDecoration(labelText: 'Expires (Unix seconds)', hintText: 'Session'))),
            ],
          ),
          const SizedBox(height: 10),
          Text('Leave “Expires” empty for a session cookie. Use a Unix timestamp in seconds for a persistent cookie.', style: TextStyle(fontSize: 11.5, color: context.palette.muted)),
          if (_error != null) ...[const SizedBox(height: 10), InlineError(message: _error!)],
        ],
      ),
    );
  }
}
