import 'package:cofradeo/features/profile/handle_suggest.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('detecta el email oculto de Apple', () {
    expect(isApplePrivateRelayEmail('hebnejfidjkis@privaterelay.appleid.com'), isTrue);
    expect(isApplePrivateRelayEmail('HEB@PrivateRelay.AppleID.com'), isTrue);
    expect(isApplePrivateRelayEmail('juan@gmail.com'), isFalse);
    expect(isApplePrivateRelayEmail(null), isFalse);
  });

  test('la parte local del email oculto no sirve', () {
    expect(emailLocalForProfile('abc123@privaterelay.appleid.com'), isNull);
    expect(emailLocalForProfile('Juan.Perez@gmail.com'), 'juan.perez');
  });

  test('propone el @ a partir del nombre', () {
    expect(suggestHandleFromName('José Mª Pérez'), 'josemaperez');
    expect(suggestHandleFromName('Ñoño Ibáñez'), 'nonoibanez');
    expect(suggestHandleFromName('  Ana  '), 'ana');
    expect(suggestHandleFromName('Li'), '');
    expect(suggestHandleFromName('María de la Esperanza Macarena'), 'mariadelaesperanzama');
    expect(suggestHandleFromName(null), '');
  });
}
