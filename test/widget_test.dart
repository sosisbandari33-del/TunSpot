import 'package:flutter_test/flutter_test.dart';
import 'package:tunspot/main.dart';

void main() {
  testWidgets('TunSpot app renders header and tabs', (WidgetTester tester) async {
    await tester.pumpWidget(const TunSpotApp());
    expect(find.text('TunSpot'), findsOneWidget);
  });
}
