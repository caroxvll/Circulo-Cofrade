import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors/report_error.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/cofrade_confirm_dialog.dart';
import '../auth/auth_provider.dart';
import '../auth/data/auth_repository.dart';
import 'handle_suggest.dart';

/// Perfil → Cuentas vinculadas: entrar con email, Google o Apple a la MISMA
/// cuenta. Evita que alguien acabe con dos perfiles (p. ej. Apple con el email
/// oculto crea otra cuenta distinta si no se vincula).
class LinkedAccountsScreen extends ConsumerStatefulWidget {
  const LinkedAccountsScreen({super.key});

  @override
  ConsumerState<LinkedAccountsScreen> createState() => _LinkedAccountsScreenState();
}

class _LinkedAccountsScreenState extends ConsumerState<LinkedAccountsScreen> {
  List<UserIdentity>? _identities;
  bool _busy = false;
  String? _error;
  String? _notice;

  bool get _canLinkApple => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await ref.read(authRepositoryProvider).linkedIdentities();
      if (mounted) setState(() => _identities = list);
    } catch (_) {
      if (mounted) {
        setState(() {
          _identities = const [];
          _error = 'No se pudieron leer tus formas de entrar.';
        });
      }
    }
  }

  UserIdentity? _find(String provider) {
    for (final identity in _identities ?? const <UserIdentity>[]) {
      if (identity.provider == provider) return identity;
    }
    return null;
  }

  String? _identityEmail(UserIdentity identity) {
    final email = identity.identityData?['email'] as String?;
    if (email == null || email.isEmpty) return null;
    if (isApplePrivateRelayEmail(email)) return 'Email oculto por Apple';
    return email;
  }

  Future<void> _run(Future<void> Function() task, String okMessage) async {
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await task();
      await _load();
      if (mounted) setState(() => _notice = okMessage);
    } on GoogleSignInCancelled {
      // El usuario cerró la ventana.
    } on AppleSignInCancelled {
      // El usuario cerró la hoja de Apple.
    } on AuthUnavailableException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e, stack) {
      reportError(e, stack, where: 'linked_accounts');
      if (mounted) setState(() => _error = friendlyLinkErrorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unlink(UserIdentity identity, String label) async {
    if ((_identities?.length ?? 0) <= 1) {
      setState(() => _error = 'No puedes quitar tu única forma de entrar.');
      return;
    }
    final confirmed = await showCofradeConfirmDialog(
      context: context,
      title: 'Quitar $label',
      message: 'Ya no podrás entrar con $label en esta cuenta. '
          'Tu perfil y tus publicaciones no cambian.',
      cancelLabel: 'Cancelar',
      confirmLabel: 'Quitar',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    await _run(
      () => ref.read(authRepositoryProvider).unlinkIdentity(identity),
      '$label quitado.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(currentUserProvider);
    final identities = _identities;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          onPressed: () => context.pop(),
          icon: const Icon(Icons.chevron_left, color: AppColors.burgundy),
        ),
        title: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            'CUENTAS VINCULADAS',
            maxLines: 1,
            softWrap: false,
            style: AppTypography.screenAppBarTitle().copyWith(
              fontSize: 22,
              letterSpacing: 0.35,
            ),
          ),
        ),
        centerTitle: true,
        titleSpacing: 0,
      ),
      body: identities == null
          ? const Center(
              child: CircularProgressIndicator(color: AppColors.gold, strokeWidth: 2),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                Text(
                  'Une tus formas de entrar a una sola cuenta: así, entres con '
                  'Google, con Apple o con tu email, verás siempre el mismo '
                  'perfil, tus seguidos y tus publicaciones.',
                  style: AppTypography.bodyMedium(color: AppColors.textSecondary)
                      .copyWith(height: 1.45),
                ),
                if (user?.email case final email? when email.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    isApplePrivateRelayEmail(email)
                        ? 'Tu cuenta usa el email oculto de Apple.'
                        : 'Email de la cuenta: $email',
                    style: AppTypography.labelSmall(color: AppColors.textMuted),
                  ),
                ],
                const SizedBox(height: 16),
                if (_error != null) _Message(text: _error!, error: true),
                if (_notice != null) _Message(text: _notice!, error: false),
                _ProviderTile(
                  icon: Icons.mail_outline_rounded,
                  label: 'Email y contraseña',
                  identity: _find('email'),
                  detail: _find('email') == null ? null : _identityEmail(_find('email')!),
                  busy: _busy,
                  // El email no se vincula desde aquí: se crea al registrarse.
                  onLink: null,
                  onUnlink: _find('email') == null
                      ? null
                      : () => _unlink(_find('email')!, 'el email'),
                ),
                _ProviderTile(
                  icon: Icons.g_mobiledata_rounded,
                  label: 'Google',
                  identity: _find('google'),
                  detail: _find('google') == null ? null : _identityEmail(_find('google')!),
                  busy: _busy,
                  onLink: () => _run(
                    () => ref.read(authRepositoryProvider).linkGoogle(),
                    'Google vinculado. Ya puedes entrar con él.',
                  ),
                  onUnlink: _find('google') == null
                      ? null
                      : () => _unlink(_find('google')!, 'Google'),
                ),
                _ProviderTile(
                  icon: Icons.apple_rounded,
                  label: 'Apple',
                  identity: _find('apple'),
                  detail: _find('apple') == null ? null : _identityEmail(_find('apple')!),
                  busy: _busy,
                  onLink: _canLinkApple
                      ? () => _run(
                            () => ref.read(authRepositoryProvider).linkApple(),
                            'Apple vinculado. Ya puedes entrar con él.',
                          )
                      : null,
                  linkUnavailableHint: _canLinkApple ? null : 'Solo desde el iPhone',
                  onUnlink: _find('apple') == null
                      ? null
                      : () => _unlink(_find('apple')!, 'Apple'),
                ),
                const SizedBox(height: 18),
                Text(
                  '¿Tienes dos perfiles por haber entrado de formas distintas? '
                  'Entra en el que no uses, bórralo desde «Eliminar cuenta» y '
                  'después vincula aquí esa forma de entrar.',
                  style: AppTypography.labelSmall(color: AppColors.textMuted)
                      .copyWith(height: 1.4),
                ),
              ],
            ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, required this.error});

  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: error ? const Color(0xFFFFF1F1) : const Color(0xFFF2FBF2),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: error ? const Color(0xFFE2B4B4) : const Color(0xFFB9D7B9),
        ),
      ),
      child: Text(
        text,
        style: AppTypography.bodyMedium(
          color: error ? const Color(0xFF8D2020) : const Color(0xFF24572A),
        ).copyWith(fontSize: 13),
      ),
    );
  }
}

class _ProviderTile extends StatelessWidget {
  const _ProviderTile({
    required this.icon,
    required this.label,
    required this.identity,
    required this.detail,
    required this.busy,
    required this.onLink,
    required this.onUnlink,
    this.linkUnavailableHint,
  });

  final IconData icon;
  final String label;
  final UserIdentity? identity;
  final String? detail;
  final bool busy;
  final VoidCallback? onLink;
  final VoidCallback? onUnlink;
  final String? linkUnavailableHint;

  @override
  Widget build(BuildContext context) {
    final linked = identity != null;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: linked ? AppColors.gold.withValues(alpha: 0.55) : AppColors.border,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: const BoxDecoration(
              color: AppColors.surfaceAlt,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: AppColors.burgundy, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: AppTypography.titleLarge().copyWith(fontSize: 15),
                ),
                const SizedBox(height: 2),
                Text(
                  linked
                      ? (detail == null ? 'Vinculado' : 'Vinculado · $detail')
                      : (linkUnavailableHint ?? 'Sin vincular'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.labelSmall(
                    color: linked ? AppColors.liveGreen : AppColors.textMuted,
                  ).copyWith(fontSize: 12),
                ),
              ],
            ),
          ),
          if (linked && onUnlink != null)
            TextButton(
              onPressed: busy ? null : onUnlink,
              style: TextButton.styleFrom(foregroundColor: AppColors.textSecondary),
              child: const Text('Quitar'),
            )
          else if (!linked && onLink != null)
            FilledButton(
              onPressed: busy ? null : onLink,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.burgundy,
                foregroundColor: AppColors.textOnDark,
                shape: const StadiumBorder(),
              ),
              child: const Text('Vincular'),
            ),
        ],
      ),
    );
  }
}
