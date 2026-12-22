import 'package:flutter_test/flutter_test.dart';
import 'package:ifarm/main.dart';

void main() {
  testWidgets('Starts signed out', (tester) async {
    await tester.pumpWidget(const FarmApp());
    expect(find.text('Demo pass'), findsOneWidget);
    expect(find.text('Orders'), findsNothing);
  });
}
