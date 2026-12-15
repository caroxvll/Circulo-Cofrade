import 'package:cofradeo/features/calendar/event_import_screen.dart';
import 'package:cofradeo/features/calendar/widgets/event_compose_sheet.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('compila', () {
    expect(const EventImportScreen(), isNotNull);
    expect(showEventComposeSheet, isNotNull);
  });
}
