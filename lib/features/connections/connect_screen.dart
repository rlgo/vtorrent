import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/theme.dart';
import '../../data/local_store.dart';
import '../../data/qbt_client.dart';
import '../../models/profile.dart';
import '../../state/app_providers.dart';
import '../../widgets/common.dart';

class ConnectScreen extends ConsumerStatefulWidget {
  const ConnectScreen({super.key});

  @override
  ConsumerState<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends ConsumerState<ConnectScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _url = TextEditingController(text: 'http://localhost:8080');
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _apiKey = TextEditingController();
  final _fingerprint = TextEditingController();

  bool _useApiKey = false;
  bool _allowBadCert = false;
  bool _obscure = true;
  bool _showAdvanced = false;
  bool _testing = false;
  String? _editingId;
  String? _testMessage;
  bool _testOk = false;
  String? _formError;

  @override
  void dispose() {
    for (final c in [_name, _url, _username, _password, _apiKey, _fingerprint]) {
      c.dispose();
    }
    super.dispose();
  }

  void _loadForEdit(Profile? profile) {
    setState(() {
      _formError = null;
      _testMessage = null;
      _editingId = profile?.id;
      if (profile == null) {
        _name.clear();
        _url.text = 'http://localhost:8080';
        _username.clear();
        _password.clear();
        _apiKey.clear();
        _fingerprint.clear();
        _useApiKey = false;
        _allowBadCert = false;
        _showAdvanced = false;
      } else {
        _name.text = profile.name;
        _url.text = profile.baseUrl;
        _username.text = profile.username;
        _password.clear();
        _apiKey.clear();
        _fingerprint.text = profile.certFingerprint ?? '';
        _useApiKey = profile.useApiKey;
        _allowBadCert = profile.allowBadCert;
        _showAdvanced = profile.allowBadCert || (profile.certFingerprint ?? '').isNotEmpty;
      }
    });
  }

  String? _normalizedFingerprint() {
    final value = _fingerprint.text.toLowerCase().replaceAll(RegExp(r'[^a-f0-9]'), '');
    return value.isEmpty ? null : value;
  }

  Profile _profileFromForm({required String id}) {
    final baseUrl = Profile.normalizeBaseUrl(_url.text);
    final uri = Uri.tryParse(baseUrl);
    final name = _name.text.trim().isEmpty ? (uri?.host ?? 'qBittorrent') : _name.text.trim();
    return Profile(
      id: id,
      name: name,
      baseUrl: baseUrl,
      username: _useApiKey ? '' : _username.text.trim(),
      useApiKey: _useApiKey,
      allowBadCert: _allowBadCert,
      certFingerprint: _normalizedFingerprint(),
    );
  }

  Future<SecretBundle> _secretForSave(String id) async {
    final boot = ref.read(bootstrapProvider);
    if (_editingId == null) {
      return SecretBundle(password: _useApiKey ? '' : _password.text, apiKey: _useApiKey ? _apiKey.text.trim() : '');
    }
    SecretBundle existing;
    try {
      existing = await boot.secrets.read(id);
    } catch (e) {
      throw SecretStoreException(describeError(e));
    }
    final password = _password.text.isEmpty ? existing.password : _password.text;
    final apiKey = _apiKey.text.trim().isEmpty ? existing.apiKey : _apiKey.text.trim();
    return SecretBundle(password: password, apiKey: apiKey);
  }

  String? _validateForm() {
    final urlError = Profile.validateUrl(_url.text);
    if (urlError != null) return urlError;
    final fp = _normalizedFingerprint();
    if (fp != null && fp.length != 64) return 'The certificate fingerprint must be a 64-character SHA-256 hex string.';
    if (_useApiKey && _apiKey.text.trim().isEmpty && _editingId == null) return 'Enter the API key generated in qBittorrent.';
    if (!_useApiKey && _editingId == null && _username.text.trim().isEmpty && _password.text.isEmpty) {
      // Allowed for WebUI instances with authentication bypassed for this IP.
    }
    return null;
  }

  Future<void> _testConnection() async {
    final error = _validateForm();
    if (error != null) {
      setState(() {
        _formError = error;
        _testMessage = null;
      });
      return;
    }
    setState(() {
      _testing = true;
      _formError = null;
      _testMessage = null;
    });
    final id = _editingId ?? newId();
    final profile = _profileFromForm(id: id);
    QbtClient? client;
    try {
      SecretBundle secret;
      final boot = ref.read(bootstrapProvider);
      if (_editingId != null) {
        SecretBundle existing;
        try {
          existing = await boot.secrets.read(id);
        } catch (e) {
          throw SecretStoreException(describeError(e));
        }
        secret = SecretBundle(
          password: _password.text.isEmpty ? existing.password : _password.text,
          apiKey: _apiKey.text.trim().isEmpty ? existing.apiKey : _apiKey.text.trim(),
        );
      } else {
        secret = SecretBundle(password: _useApiKey ? '' : _password.text, apiKey: _useApiKey ? _apiKey.text.trim() : '');
      }
      client = QbtClient(profile: profile, secret: secret);
      await client.login();
      final caps = await client.fetchCapabilities();
      if (!mounted) return;
      setState(() {
        _testOk = true;
        _testMessage = 'Connected to qBittorrent ${caps.appVersion} · Web API ${caps.webApiVersion}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testOk = false;
        _testMessage = e is QbtException ? '${e.title}: ${e.message}' : describeError(e);
      });
    } finally {
      if (client != null) {
        await client.logout();
        client.close();
      }
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _saveAndConnect() async {
    final error = _validateForm();
    if (error != null) {
      setState(() => _formError = error);
      return;
    }
    setState(() {
      _formError = null;
      _testMessage = null;
    });
    final id = _editingId ?? newId();
    final profile = _profileFromForm(id: id);
    try {
      final secret = await _secretForSave(id);
      await ref.read(profilesProvider.notifier).save(profile, secret: secret);
      if (!mounted) return;
      setState(() => _editingId = null);
      await ref.read(sessionProvider.notifier).connect(profile);
    } catch (e) {
      if (!mounted) return;
      setState(() => _formError = describeError(e));
    }
  }

  Future<void> _deleteProfile(Profile profile) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Remove connection?',
      message: '“${profile.name}” and its saved credentials will be removed from this Mac. The qBittorrent server is not affected.',
      confirmLabel: 'Remove',
      destructive: true,
      icon: Icons.delete_outline_rounded,
    );
    if (!ok) return;
    await ref.read(profilesProvider.notifier).delete(profile.id);
    if (_editingId == profile.id) _loadForEdit(null);
  }

  @override
  Widget build(BuildContext context) {
    final profiles = ref.watch(profilesProvider);
    final session = ref.watch(sessionProvider);
    final connecting = session.status == SessionStatus.connecting;
    final failed = session.status == SessionStatus.failed;
    final isWide = MediaQuery.sizeOf(context).width >= 980;
    final brand = const _BrandPanel();
    final panel = _ConnectionPanelHost(child: _buildFormColumn(context, profiles, session, connecting, failed));
    return Scaffold(
      body: isWide
          ? Row(children: [const Expanded(flex: 5, child: _BrandPanel()), Expanded(flex: 6, child: panel)])
          : Column(children: [SizedBox(height: 180, child: brand), Expanded(child: panel)]),
    );
  }

  Widget _buildFormColumn(BuildContext context, List<Profile> profiles, SessionState session, bool connecting, bool failed) {
    final palette = context.palette;
    final activeProfileId = connecting || failed ? session.profile?.id : null;
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (profiles.isNotEmpty) ...[
            const SizedBox(height: 4),
            const SectionLabel('Saved connections'),
            ...profiles.map((profile) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _SavedProfileCard(
                    profile: profile,
                    busy: activeProfileId == profile.id && connecting,
                    disabled: connecting,
                    selected: _editingId == profile.id,
                    onConnect: connecting ? null : () => ref.read(sessionProvider.notifier).connect(profile),
                    onEdit: connecting ? null : () => _loadForEdit(profile),
                    onDelete: connecting ? null : () => _deleteProfile(profile),
                  ),
                )),
            const SizedBox(height: 14),
          ],
          Row(
            children: [
              Expanded(child: Text(_editingId == null ? 'Add a connection' : 'Edit connection', style: context.texts.titleMedium?.copyWith(fontSize: 15))),
              if (_editingId != null)
                AppButton(label: 'Cancel edit', variant: AppButtonVariant.ghost, dense: true, onPressed: connecting ? null : () => _loadForEdit(null)),
            ],
          ),
          const SizedBox(height: 12),
          if (connecting) ...[
            _StatusBanner(
              icon: Icons.sync_rounded,
              color: context.colors.primary,
              title: 'Connecting to ${session.profile?.name ?? 'qBittorrent'}…',
              message: 'Signing in and loading the transfer list.',
              trailing: const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            ),
            const SizedBox(height: 12),
          ] else if (failed && _editingId == null && session.error != null) ...[
            InlineError(message: session.error!, onRetry: session.profile == null ? null : () => ref.read(sessionProvider.notifier).reconnect(), retryLabel: 'Retry'),
            const SizedBox(height: 12),
          ],
          TextFormField(
            controller: _name,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(labelText: 'Display name (optional)', hintText: 'Home server'),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _url,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.next,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'WebUI address',
              hintText: 'http://localhost:8080 or https://qbt.example.com',
              helperText: 'The URL you use to open qBittorrent’s WebUI, including any reverse-proxy path.',
              prefixIcon: Icon(Icons.link_rounded, size: 18),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Text('Authentication', style: context.texts.titleSmall?.copyWith(fontSize: 13)),
              const Spacer(),
              _AuthModeToggle(useApiKey: _useApiKey, onChanged: connecting ? null : (v) => setState(() { _useApiKey = v; _testMessage = null; })),
            ],
          ),
          const SizedBox(height: 12),
          if (!_useApiKey) ...[
            TextFormField(
              controller: _username,
              textInputAction: TextInputAction.next,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'Username', hintText: 'admin', prefixIcon: Icon(Icons.person_outline_rounded, size: 18)),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _password,
              obscureText: _obscure,
              onFieldSubmitted: (_) => connecting ? null : _saveAndConnect(),
              decoration: InputDecoration(
                labelText: 'Password',
                hintText: _editingId == null ? 'WebUI password' : 'Leave blank to keep saved password',
                helperText: _editingId == null ? null : 'Saved securely in the macOS Keychain.',
                prefixIcon: const Icon(Icons.lock_outline_rounded, size: 18),
                suffixIcon: IconButton(
                  tooltip: _obscure ? 'Show password' : 'Hide password',
                  icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 17),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ),
          ] else
            TextFormField(
              controller: _apiKey,
              obscureText: _obscure,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'API key',
                hintText: _editingId == null ? 'Paste the WebUI API key' : 'Leave blank to keep saved API key',
                helperText: 'Available in qBittorrent 5.2+ under Preferences → WebUI → API Key. Stored in the Keychain.',
                prefixIcon: const Icon(Icons.key_rounded, size: 18),
                suffixIcon: IconButton(
                  tooltip: _obscure ? 'Show key' : 'Hide key',
                  icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 17),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ),
          const SizedBox(height: 8),
          AppInkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() => _showAdvanced = !_showAdvanced),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
              child: Row(
                children: [
                  Icon(_showAdvanced ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18, color: palette.muted),
                  const SizedBox(width: 6),
                  Text('TLS & certificate options', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: palette.muted)),
                  if (_allowBadCert || _fingerprint.text.isNotEmpty) ...[const SizedBox(width: 8), const Pill('Custom TLS', color: Color(0xFFF5B65C), dense: true)],
                ],
              ),
            ),
          ),
          if (_showAdvanced) ...[
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              decoration: BoxDecoration(color: palette.panel, borderRadius: BorderRadius.circular(10), border: Border.all(color: palette.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: _allowBadCert,
                    onChanged: connecting ? null : (v) => setState(() => _allowBadCert = v),
                    title: const Text('Allow self-signed certificate', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    subtitle: Text('Only for this connection. Required by many local qBittorrent HTTPS setups.', style: TextStyle(fontSize: 11.5, color: palette.muted)),
                  ),
                  const SizedBox(height: 4),
                  TextFormField(
                    controller: _fingerprint,
                    autocorrect: false,
                    style: const TextStyle(fontFamily: 'Menlo', fontSize: 11.5),
                    decoration: const InputDecoration(
                      labelText: 'Certificate fingerprint (optional pin)',
                      hintText: 'SHA-256 hex fingerprint',
                      helperText: 'When set, only this exact certificate is accepted — stronger than allowing any certificate.',
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (_formError != null) ...[
            const SizedBox(height: 10),
            InlineError(message: _formError!),
          ],
          if (_testMessage != null) ...[
            const SizedBox(height: 10),
            _StatusBanner(
              icon: _testOk ? Icons.check_circle_rounded : Icons.error_outline_rounded,
              color: _testOk ? palette.success : palette.danger,
              message: _testMessage!,
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: AppButton(
                  label: 'Test connection',
                  icon: Icons.wifi_tethering_rounded,
                  onPressed: _testing || connecting ? null : _testConnection,
                  busy: _testing,
                  expand: true,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: AppButton(
                  label: _editingId == null ? 'Save & connect' : 'Update & connect',
                  icon: Icons.arrow_forward_rounded,
                  variant: AppButtonVariant.primary,
                  onPressed: connecting ? null : _saveAndConnect,
                  busy: connecting,
                  expand: true,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Credentials are stored in the macOS Keychain and sent only to the server address above.',
            style: TextStyle(fontSize: 11.5, color: palette.muted, height: 1.4),
          ),
        ],
      ),
    );
  }
}

class _ConnectionPanelHost extends StatelessWidget {
  const _ConnectionPanelHost({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: context.colors.surface,
      child: Scrollbar(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 34),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Connect to qBittorrent', style: context.texts.headlineSmall?.copyWith(fontSize: 26)),
                  const SizedBox(height: 6),
                  Text('Manage one or many instances from a native desktop client.', style: TextStyle(fontSize: 13.5, color: context.palette.muted)),
                  const SizedBox(height: 26),
                  child,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AuthModeToggle extends StatelessWidget {
  const _AuthModeToggle({required this.useApiKey, required this.onChanged});
  final bool useApiKey;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    Widget option(String label, bool value) {
      final selected = useApiKey == value;
      return AppInkWell(
        onTap: onChanged == null ? null : () => onChanged!(value),
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: selected ? context.colors.primary.withValues(alpha: 0.16) : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: selected ? context.colors.primary : palette.muted)),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(color: palette.panelAlt, borderRadius: BorderRadius.circular(8), border: Border.all(color: palette.border)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [option('Password', false), option('API key', true)]),
    );
  }
}

class _SavedProfileCard extends StatefulWidget {
  const _SavedProfileCard({
    required this.profile,
    required this.busy,
    required this.disabled,
    required this.selected,
    this.onConnect,
    this.onEdit,
    this.onDelete,
  });

  final Profile profile;
  final bool busy;
  final bool disabled;
  final bool selected;
  final VoidCallback? onConnect;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  State<_SavedProfileCard> createState() => _SavedProfileCardState();
}

class _SavedProfileCardState extends State<_SavedProfileCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colors = context.colors;
    final p = widget.profile;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: BoxDecoration(
          color: widget.selected ? colors.primary.withValues(alpha: 0.08) : (_hover ? palette.hover : palette.panel),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: widget.selected ? colors.primary.withValues(alpha: 0.55) : palette.border),
        ),
        child: AppInkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: widget.onConnect,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(color: colors.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(9)),
                  alignment: Alignment.center,
                  child: Text(
                    p.name.trim().isEmpty ? '?' : p.name.trim().characters.first.toUpperCase(),
                    style: TextStyle(color: colors.primary, fontWeight: FontWeight.w700, fontSize: 15),
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(child: Text(p.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600))),
                          if (p.allowBadCert || (p.certFingerprint ?? '').isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Tooltip(message: 'Custom TLS settings', child: Icon(Icons.lock_open_rounded, size: 13, color: palette.warning)),
                          ],
                        ],
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '${p.hostLabel} · ${p.useApiKey ? 'API key' : (p.username.isEmpty ? 'No username' : p.username)}',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: palette.muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                AppButton(
                  label: widget.busy ? 'Connecting' : 'Connect',
                  variant: AppButtonVariant.primary,
                  dense: true,
                  busy: widget.busy,
                  onPressed: widget.onConnect,
                ),
                const SizedBox(width: 2),
                AppIconButton(compact: true, icon: Icons.edit_outlined, tooltip: 'Edit connection', onPressed: widget.onEdit),
                AppIconButton(compact: true, icon: Icons.delete_outline_rounded, tooltip: 'Remove connection', onPressed: widget.onDelete),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({required this.icon, required this.color, this.title, required this.message, this.trailing});
  final IconData icon;
  final Color color;
  final String? title;
  final String message;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.09), borderRadius: BorderRadius.circular(9), border: Border.all(color: color.withValues(alpha: 0.3))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, size: 17, color: color)),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null) Text(title!, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: context.colors.onSurface)),
                Text(message, style: TextStyle(fontSize: 12.5, height: 1.4, color: context.colors.onSurface.withValues(alpha: 0.88))),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
  }
}

class _BrandPanel extends StatelessWidget {
  const _BrandPanel();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF07121F), Color(0xFF0B2235), Color(0xFF0A2D3A)],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(top: -140, right: -120, child: _glow(420, const Color(0xFF2B7FFF), 0.16)),
          Positioned(bottom: -160, left: -120, child: _glow(460, const Color(0xFF23C79A), 0.11)),
          Positioned.fill(
            child: CustomPaint(painter: _GridPainter()),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 44, vertical: 40),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(colors: [Color(0xFF5AA9FF), Color(0xFF37D7B0)]),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.swap_vert_rounded, color: Color(0xFF04111F), size: 24),
                      ),
                      const SizedBox(width: 11),
                      const Text('vTorrent', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -0.3)),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(5), border: Border.all(color: Colors.white.withValues(alpha: 0.12))),
                        child: const Text('DESKTOP', style: TextStyle(color: Color(0xFFB9C8D9), fontSize: 9.5, fontWeight: FontWeight.w700, letterSpacing: 0.9)),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(20), border: Border.all(color: Colors.white.withValues(alpha: 0.1))),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.bolt_rounded, size: 14, color: Color(0xFF6FE7C0)),
                        SizedBox(width: 5),
                        Text('Native desktop control for qBittorrent', style: TextStyle(color: Color(0xFFC9E8DF), fontSize: 11.5, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'Your transfers.\nA faster command center.',
                    style: TextStyle(color: Colors.white, fontSize: 40, fontWeight: FontWeight.w700, height: 1.12, letterSpacing: -1.2),
                  ),
                  const SizedBox(height: 16),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 430),
                    child: const Text(
                      'A focused, native client for every qBittorrent instance you run — local or remote. No browser tab required.',
                      style: TextStyle(color: Color(0xFFA9B9CB), fontSize: 14.5, height: 1.55),
                    ),
                  ),
                  const SizedBox(height: 34),
                  const _Feature(icon: Icons.table_rows_rounded, title: 'Live transfer console', text: 'Filter, sort and act on thousands of torrents with instant feedback.'),
                  const _Feature(icon: Icons.tune_rounded, title: 'Complete server controls', text: 'Preferences, RSS, search, logs, torrent creation and statistics in one app.'),
                  const _Feature(icon: Icons.shield_outlined, title: 'Secrets stay in Keychain', text: 'Passwords and API keys never touch plaintext files or logs.'),
                  const _Feature(icon: Icons.devices_rounded, title: 'qBittorrent 4.6 → 5.3', text: 'Version-aware controls work with the Web API features your server supports.'),
                  const Spacer(),
                  Row(
                    children: [
                      Icon(Icons.lock_outline_rounded, size: 13, color: Colors.white.withValues(alpha: 0.35)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Connects directly to your server over its Web API v2. No cloud service in between.',
                          style: TextStyle(color: Colors.white.withValues(alpha: 0.42), fontSize: 11.5, height: 1.4),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _glow(double size, Color color, double opacity) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, gradient: RadialGradient(colors: [color.withValues(alpha: opacity), color.withValues(alpha: 0)])),
    );
  }
}

class _Feature extends StatelessWidget {
  const _Feature({required this.icon, required this.title, required this.text});
  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.07), borderRadius: BorderRadius.circular(9), border: Border.all(color: Colors.white.withValues(alpha: 0.08))),
            child: Icon(icon, color: const Color(0xFF7CC0FF), size: 17),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(text, style: const TextStyle(color: Color(0xFF91A4B9), fontSize: 12.5, height: 1.45)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.028)
      ..strokeWidth = 1;
    const step = 42.0;
    for (double x = step; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
