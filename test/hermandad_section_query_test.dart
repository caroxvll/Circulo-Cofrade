import 'package:flutter_test/flutter_test.dart';

import 'package:cofradeo/features/forums/utils/official_post_categories.dart';

void main() {
  group('parseHermandadSectionQuery', () {
    test('accepts plural slugs', () {
      expect(parseHermandadSectionQuery('noticias'), 'noticia');
      expect(parseHermandadSectionQuery('cultos'), 'culto');
      expect(parseHermandadSectionQuery('actos'), 'acto');
      expect(parseHermandadSectionQuery('patrimonio'), 'patrimonio');
    });

    // Ya no hay pestaña «Todas»: sin sección válida se abre Noticias.
    test('todas / vacío / sin valor abren Noticias', () {
      expect(parseHermandadSectionQuery('todas'), 'noticia');
      expect(parseHermandadSectionQuery('all'), 'noticia');
      expect(parseHermandadSectionQuery(''), 'noticia');
      expect(parseHermandadSectionQuery(null), 'noticia');
    });

    test('un valor desconocido abre Noticias', () {
      expect(parseHermandadSectionQuery('foo'), 'noticia');
    });
  });

  group('hermandadSectionQueryValue', () {
    test('round trip', () {
      for (final category in ['noticia', 'culto', 'acto', 'patrimonio']) {
        final slug = hermandadSectionQueryValue(category);
        expect(parseHermandadSectionQuery(slug), category);
      }
    });
  });
}
