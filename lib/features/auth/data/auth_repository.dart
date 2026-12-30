import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart' show launchUrl;

import '../../../core/supabase/supabase_bootstrap.dart';

class AppleSignInCancelled implements Exception {
  const AppleSignInCancelled();
}

class GoogleSignInCancelled implements Exception {
  const GoogleSignInCancelled();
}

class AuthUnavailableException implements Exception {
  const AuthUnavailableException([
    this.message = 'Supabase no está configurado. Añade env.json.',
  ]);

  final String message;

  @override
  String toString() => message;
}

class AuthRepository {
  AuthRepository({SupabaseClient? client}) : _client = client;

  final SupabaseClient? _client;

  /// Se ejecuta con la sesión todavía abierta. PushScope lo usa para
  /// borrar el token FCM de este dispositivo antes de invalidar el JWT.
  Future<void> Function(String? userId)? beforeSignOut;

  bool get isAvailable => _client != null;

  Stream<AuthState> get authStateChanges {
    if (_client == null) {
      return Stream.value(
        AuthState(AuthChangeEvent.initialSession, null),
      );
    }
    return _client.auth.onAuthStateChange;
  }

  User? get currentUser => _client?.auth.currentUser;

  Session? get currentSession => _client?.auth.currentSession;

  Future<AuthResponse> signInWithEmail({
    required String email,
    required String password,
  }) async {
    _ensureAvailable();
    await _client!.auth.signInWithPassword(
      email: email.trim(),
      password: password,
    );
    // Tras confirmar el enlace, el JWT inicial puede no traer email_confirmed_at.
    await syncAuthUser();
    return AuthResponse(
      user: _client.auth.currentUser,
      session: _client.auth.currentSession,
    );
  }

  Future<AuthResponse> signUpWithEmail({
    required String email,
    required String password,
    required String displayName,
    required String handle,
  }) async {
    _ensureAvailable();
    final normalizedHandle = _normalizeHandle(handle);
    return _client!.auth.signUp(
      email: email.trim(),
      password: password,
      emailRedirectTo: _emailConfirmationRedirectUrl,
      data: {
        'display_name': displayName.trim(),
        'handle': normalizedHandle,
        'onboarding_completed': true,
      },
    );
  }

  Future<void> signInWithGoogle() async {
    _ensureAvailable();
    // Sin esto Google entra solo con la última cuenta del teléfono/Chrome.
    const accountPicker = {'prompt': 'select_account'};
    if (kIsWeb || !_usesSystemAuthSession) {
      await _client!.auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: _oauthRedirectUrl,
        authScreenLaunchMode: LaunchMode.platformDefault,
        queryParams: accountPicker,
      );
      return;
    }

    // Chrome/Safari abiertos con url_launcher no se cierran al volver a la
    // app (cofradeo://…). ASWebAuthenticationSession / Auth Tab sí.
    final res = await _client!.auth.getOAuthSignInUrl(
      provider: OAuthProvider.google,
      redirectTo: _mobileOAuthCallback,
      queryParams: accountPicker,
    );
    final String callback;
    try {
      callback = await FlutterWebAuth2.authenticate(
        url: res.url,
        callbackUrlScheme: 'cofradeo',
      );
    } on PlatformException catch (error) {
      if (_isAuthSessionCancelled(error)) {
        throw const GoogleSignInCancelled();
      }
      throw AuthException('No se pudo continuar con Google.');
    }

    await _client.auth.getSessionFromUrl(Uri.parse(callback));
  }

  /// Hoja nativa de Apple. La sesión queda en la app, sin pasar por el navegador.
  Future<void> signInWithApple() async {
    _ensureAvailable();
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      throw const AuthUnavailableException(
        'Continuar con Apple solo está disponible en el iPhone.',
      );
    }

    final rawNonce = _client!.auth.generateRawNonce();
    final hashedNonce = sha256.convert(utf8.encode(rawNonce)).toString();

    final AuthorizationCredentialAppleID credential;
    try {
      credential = await SignInWithApple.getAppleIDCredential(
        scopes: [
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
        nonce: hashedNonce,
      );
    } on SignInWithAppleAuthorizationException catch (error) {
      if (error.code == AuthorizationErrorCode.canceled) {
        throw const AppleSignInCancelled();
      }
      throw AuthException('No se pudo continuar con Apple.');
    }

    final idToken = credential.identityToken;
    if (idToken == null || idToken.isEmpty) {
      throw const AuthException('Apple no devolvió la sesión.');
    }

    await _client.auth.signInWithIdToken(
      provider: OAuthProvider.apple,
      idToken: idToken,
      nonce: rawNonce,
    );

    final given = credential.givenName?.trim() ?? '';
    final family = credential.familyName?.trim() ?? '';
    final fullName = [given, family].where((part) => part.isNotEmpty).join(' ');
    if (fullName.length >= 2) {
      final display = fullName.length > 40 ? fullName.substring(0, 40) : fullName;
      try {
        await _client.auth.updateUser(
          UserAttributes(data: {'display_name': display}),
        );
      } catch (_) {}
      // El perfil se crea antes de que Apple nos dé el nombre: si quedó
      // genérico («Cofrade» o el código del email oculto), lo ponemos ya.
      await _applyAppleNameToProfile(display);
    }
  }

  /// Apple solo da el nombre la primera vez. Se guarda en el perfil si el
  /// nombre visible sigue siendo el de relleno.
  Future<void> _applyAppleNameToProfile(String display) async {
    final user = _client?.auth.currentUser;
    if (user == null) return;
    try {
      final row = await _client!
          .from('profiles')
          .select('display_name')
          .eq('id', user.id)
          .maybeSingle();
      final current = (row?['display_name'] as String? ?? '').trim();
      final emailLocal = user.email?.split('@').first.toLowerCase() ?? '';
      final placeholder = current.isEmpty ||
          current.toLowerCase() == 'cofrade' ||
          current.toLowerCase() == emailLocal;
      if (!placeholder) return;
      await _client
          .from('profiles')
          .update({'display_name': display})
          .eq('id', user.id);
    } catch (_) {
      // No bloquea el login: lo pedirá «Completa tu perfil».
    }
  }

  Future<void> signOut() async {
    if (_client == null) return;
    final userId = _client.auth.currentUser?.id;
    final hook = beforeSignOut;
    if (hook != null) {
      try {
        await hook(userId);
      } catch (error, stack) {
        debugPrint(
          'No se pudo desvincular el dispositivo antes de salir: $error\n$stack',
        );
      }
    }
    await _client.auth.signOut();
  }

  /// Borra la cuenta del usuario autenticado (Auth + contenido propio).
  Future<void> deleteOwnAccount() async {
    _ensureAvailable();
    if (_client!.auth.currentUser == null) {
      throw AuthException('No hay sesión.');
    }

    final userId = _client.auth.currentUser?.id;
    final hook = beforeSignOut;
    if (hook != null) {
      try {
        await hook(userId);
      } catch (error, stack) {
        debugPrint(
          'No se pudo desvincular el dispositivo antes de borrar: $error\n$stack',
        );
      }
    }

    try {
      final response = await _client.functions.invoke('delete-own-account');
      final data = response.data;
      if (data is Map) {
        final error = data['error']?.toString().trim() ?? '';
        if (error.isNotEmpty) {
          throw AuthException(error);
        }
      }
      if (response.status >= 400) {
        throw AuthException('No se pudo eliminar la cuenta. Inténtalo de nuevo.');
      }
    } on FunctionException catch (error) {
      final details = error.details;
      if (details is Map) {
        final message = details['error']?.toString().trim() ?? '';
        if (message.isNotEmpty) throw AuthException(message);
      }
      if (details is String && details.trim().isNotEmpty) {
        throw AuthException(details.trim());
      }
      throw AuthException('No se pudo eliminar la cuenta. Inténtalo de nuevo.');
    }

    try {
      await _client.auth.signOut();
    } catch (_) {}
  }

  Future<void> requestPasswordReset({required String email}) async {
    _ensureAvailable();
    await _client!.auth.resetPasswordForEmail(
      email.trim(),
      redirectTo: _passwordRecoveryRedirectUrl,
    );
  }

  Future<void> updatePassword({required String newPassword}) async {
    _ensureAvailable();
    await _client!.auth.updateUser(
      UserAttributes(password: newPassword),
    );
  }

  Future<void> resendSignupConfirmation({required String email}) async {
    _ensureAvailable();
    await _client!.auth.resend(
      type: OtpType.signup,
      email: email.trim(),
      emailRedirectTo: _emailConfirmationRedirectUrl,
    );
  }

  Future<AuthResponse> refreshSession() async {
    _ensureAvailable();
    await _client!.auth.refreshSession();
    await syncAuthUser();
    return AuthResponse(
      user: _client.auth.currentUser,
      session: _client.auth.currentSession,
    );
  }

  Future<void> markOnboardingCompleted() async {
    _ensureAvailable();
    await _client!.auth.updateUser(
      UserAttributes(
        data: {'onboarding_completed': true},
      ),
    );
    await syncAuthUser();
  }

  /// Lee el usuario en el servidor (p. ej. tras confirmar email en otro dispositivo).
  Future<UserResponse> syncAuthUser() async {
    _ensureAvailable();
    return _client!.auth.getUser();
  }

  bool get isEmailVerified {
    final user = currentUser;
    if (user == null) return false;
    return user.emailConfirmedAt != null;
  }

  String get _emailConfirmationRedirectUrl {
    if (kIsWeb) {
      final base = Uri.base;
      return '${base.origin}${base.path}#/verificar-email';
    }
    return 'cofradeo://login-callback';
  }

  String get _passwordRecoveryRedirectUrl {
    if (kIsWeb) {
      final base = Uri.base;
      return '${base.origin}${base.path}#/nueva-contrasena';
    }
    return 'cofradeo://reset-password';
  }

  String _normalizeHandle(String handle) {
    var value = handle.trim().toLowerCase();
    if (value.startsWith('@')) value = value.substring(1);
    return value.replaceAll(RegExp(r'[^a-z0-9_]'), '');
  }

  /// Host distinto a `login-callback` / `reset-password` para que Android
  /// entregue el retorno de Google a CallbackActivity y no a MainActivity.
  static const _mobileOAuthCallback = 'cofradeo://oauth-callback';

  bool get _usesSystemAuthSession {
    return defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android;
  }

  bool _isAuthSessionCancelled(PlatformException error) {
    final code = error.code.toUpperCase();
    return code == 'CANCELED' || code == 'CANCELLED';
  }

  String get _oauthRedirectUrl {
    if (kIsWeb) {
      final base = Uri.base;
      // PKCE: Supabase devuelve ?code= en la raíz donde corre la app web.
      final path = base.path;
      if (path.isEmpty || path == '/') return base.origin;
      return '${base.origin}$path';
    }
    return _mobileOAuthCallback;
  }

  void _ensureAvailable() {
    if (_client == null) throw const AuthUnavailableException();
  }

  // ── Cuentas vinculadas (email · Google · Apple en una sola cuenta) ─────────
  // Requiere en Supabase: Authentication → Sign In / Providers →
  // «Allow manual linking» activado.

  /// Formas de entrar de la cuenta actual (email, google, apple…).
  Future<List<UserIdentity>> linkedIdentities() async {
    _ensureAvailable();
    return _client!.auth.getUserIdentities();
  }

  /// Une la cuenta de Google a esta cuenta (desde aquí se podrá entrar con ella).
  Future<void> linkGoogle() async {
    _ensureAvailable();
    const accountPicker = {'prompt': 'select_account'};
    final res = await _client!.auth.getLinkIdentityUrl(
      OAuthProvider.google,
      redirectTo: _oauthRedirectUrl,
      queryParams: accountPicker,
    );
    if (kIsWeb || !_usesSystemAuthSession) {
      // En la web vuelve a la app con ?code= y Supabase completa la sesión.
      await launchUrl(Uri.parse(res.url), webOnlyWindowName: '_self');
      return;
    }
    final String callback;
    try {
      callback = await FlutterWebAuth2.authenticate(
        url: res.url,
        callbackUrlScheme: 'cofradeo',
      );
    } on PlatformException catch (error) {
      if (_isAuthSessionCancelled(error)) throw const GoogleSignInCancelled();
      throw const AuthException('No se pudo vincular Google.');
    }
    await _client.auth.getSessionFromUrl(Uri.parse(callback));
  }

  /// Une el Apple ID a esta cuenta (solo iPhone, hoja nativa).
  Future<void> linkApple() async {
    _ensureAvailable();
    final apple = await _appleCredential();
    await _client!.auth.linkIdentityWithIdToken(
      provider: OAuthProvider.apple,
      idToken: apple.idToken,
      nonce: apple.rawNonce,
    );
  }

  /// Quita una forma de entrar. Supabase no deja quitar la última.
  Future<void> unlinkIdentity(UserIdentity identity) async {
    _ensureAvailable();
    await _client!.auth.unlinkIdentity(identity);
    await _client.auth.refreshSession();
  }

  Future<({String idToken, String rawNonce})> _appleCredential() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      throw const AuthUnavailableException(
        'Apple solo se puede vincular desde el iPhone.',
      );
    }
    final rawNonce = _client!.auth.generateRawNonce();
    final hashedNonce = sha256.convert(utf8.encode(rawNonce)).toString();
    final AuthorizationCredentialAppleID credential;
    try {
      credential = await SignInWithApple.getAppleIDCredential(
        scopes: const [AppleIDAuthorizationScopes.email],
        nonce: hashedNonce,
      );
    } on SignInWithAppleAuthorizationException catch (error) {
      if (error.code == AuthorizationErrorCode.canceled) {
        throw const AppleSignInCancelled();
      }
      throw const AuthException('No se pudo continuar con Apple.');
    }
    final idToken = credential.identityToken;
    if (idToken == null || idToken.isEmpty) {
      throw const AuthException('Apple no devolvió la sesión.');
    }
    return (idToken: idToken, rawNonce: rawNonce);
  }
}

/// Mensaje claro para los errores al vincular cuentas.
String friendlyLinkErrorMessage(Object error) {
  final text = error is AuthException
      ? '${error.code ?? ''} ${error.message}'.toLowerCase()
      : error.toString().toLowerCase();
  if (text.contains('manual_linking_disabled') || text.contains('manual linking')) {
    return 'Vincular cuentas aún no está activado. Inténtalo más adelante.';
  }
  if (text.contains('identity_already_exists') ||
      text.contains('already linked') ||
      text.contains('already exists')) {
    return 'Esa cuenta ya está unida a otro perfil de Círculo Cofrade. '
        'Entra con ella y bórralo, o escríbenos para unirlos.';
  }
  if (text.contains('single_identity_not_deletable') || text.contains('only identity')) {
    return 'No puedes quitar tu única forma de entrar.';
  }
  return 'No se pudo completar. Inténtalo de nuevo.';
}

AuthRepository createAuthRepository() {
  return AuthRepository(client: SupabaseBootstrap.client);
}
