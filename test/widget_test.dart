import 'package:flutter_test/flutter_test.dart';
import 'package:jmap/main.dart';

void main() {
  testWidgets('affiche un message si la configuration manque', (tester) async {
    await tester.pumpWidget(const JmapApp());
    expect(find.textContaining('Configuration manquante'), findsOneWidget);
  });
}
