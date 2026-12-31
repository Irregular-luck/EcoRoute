import 'package:ecoroute/api.dart';
import 'package:ecoroute/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class TestApi extends EcoRouteApi {
  @override
  Future<void> register(String email, String password, String username,
      String confirmation) async {
    expect(email, 'trip@example.com');
    expect(password, 'River!Cloud82');
  }

  @override
  Future<void> login(String email, String password) async {
    expect(email, 'trip@example.com');
    expect(password, 'River!Cloud82');
  }
}

void main() {
  testWidgets('Registration returns to login, then home and logout',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [apiProvider.overrideWith((ref) => TestApi())],
      child: const EcoRouteApp(),
    ));
    await tester.tap(find.text('New to EcoRoute? Create account'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.first, 'TripUser');
    await tester.enterText(fields.at(1), 'trip@example.com');
    await tester.enterText(fields.at(2), 'River!Cloud82');
    await tester.enterText(fields.last, 'River!Cloud82');
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(find.textContaining('Registration successful'), findsOneWidget);
    expect(tester.widget<TextField>(fields.last).controller!.text, isEmpty);
    expect(find.byType(HomeScreen), findsNothing);
    await tester.enterText(fields.last, 'River!Cloud82');
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
    await tester.tap(find.byTooltip('Log out'));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsNothing);
    expect(find.text('Log in'), findsWidgets);
  });
}
