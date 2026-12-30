/// @ a partir del nombre y detección del email oculto de Apple.
///
/// Si alguien entra con Apple y elige «Ocultar mi email», Apple da un correo
/// inventado (`hebnejfidjkis@privaterelay.appleid.com`). Su parte local no
/// sirve como @ ni como nombre.
library;

final _handleRegex = RegExp(r'^[a-z0-9_]{3,20}$');

bool isApplePrivateRelayEmail(String? email) =>
    (email ?? '').toLowerCase().endsWith('@privaterelay.appleid.com');

/// Parte local del email, o null si es el email oculto de Apple.
String? emailLocalForProfile(String? email) {
  if (email == null || email.isEmpty) return null;
  if (isApplePrivateRelayEmail(email)) return null;
  return email.split('@').first.toLowerCase();
}

const _accents = {
  'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a', 'ã': 'a',
  'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e',
  'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i',
  'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o', 'õ': 'o',
  'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u',
  'ñ': 'n', 'ç': 'c', 'ª': 'a', 'º': 'o',
};

/// «José Mª Pérez» → «josemperez». Vacío si no sale un @ válido (3–20).
String suggestHandleFromName(String? name) {
  final lower = (name ?? '').trim().toLowerCase();
  final buffer = StringBuffer();
  for (final rune in lower.runes) {
    final char = String.fromCharCode(rune);
    buffer.write(_accents[char] ?? char);
  }
  var slug = buffer.toString().replaceAll(RegExp(r'[^a-z0-9_]'), '');
  if (slug.length > 20) slug = slug.substring(0, 20);
  return _handleRegex.hasMatch(slug) ? slug : '';
}
