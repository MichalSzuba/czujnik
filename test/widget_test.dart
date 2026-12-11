import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:czujnik/main.dart';

void main() {
  testWidgets('App renders sensor navigation', (WidgetTester tester) async {
    await tester.pumpWidget(const CzujnikApp());
    await tester.pump();

    expect(find.text('Czujnik drgań'), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('Moduły'), findsOneWidget);
    expect(find.text('Trend'), findsOneWidget);
    expect(find.text('Widmo'), findsOneWidget);
    expect(find.text('Szczegóły'), findsOneWidget);
  });
}
