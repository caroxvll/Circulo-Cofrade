import 'package:cofradeo/features/app_update/app_update_provider.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  bool older(String version, int? build, String target) => isOlderVersion(
    installedVersion: version,
    installedBuild: build,
    target: target,
  );

  test('compara x.y.z', () {
    expect(older('1.0.1', 47, '1.0.2'), isTrue);
    expect(older('1.0.2', 48, '1.0.2'), isFalse);
    expect(older('1.1.0', 50, '1.0.9'), isFalse);
    expect(older('1.0.9', 50, '1.1.0'), isTrue);
    expect(older('2.0.0', 1, '1.9.9'), isFalse);
  });

  test('el build solo cuenta si la versión objetivo lo trae', () {
    expect(older('1.0.1', 47, '1.0.1+48'), isTrue);
    expect(older('1.0.1', 48, '1.0.1+48'), isFalse);
    expect(older('1.0.1', 47, '1.0.1'), isFalse);
  });

  test('valores vacíos o raros nunca bloquean', () {
    expect(older('1.0.1', 47, ''), isFalse);
    expect(older('1.0.1', 47, 'pronto'), isFalse);
    expect(older('1.0.1', null, '1.0.1+48'), isFalse);
  });

  test('versiones cortas', () {
    expect(older('1.0', null, '1.0.1'), isTrue);
    expect(parseAppVersion('1.2')?.semver, [1, 2, 0]);
  });
}
