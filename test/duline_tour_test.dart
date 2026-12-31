import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:planning_app/screens/duline_tour.dart';
import 'package:planning_app/screens/tour_copy.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('Tour preference is scoped to an account on this device', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await DulineTour.shouldShow('1'), isTrue);
    await DulineTour.remember('1');
    expect(await DulineTour.shouldShow('1'), isFalse);
    expect(await DulineTour.shouldShow('2'), isTrue);
  });

  for (final language in tourCopy.keys) {
    testWidgets('Interactive tour in $language', (tester) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      TourExit? exit;
      final copy = tourCopy[language]!;
      await tester.pumpWidget(MaterialApp(
        locale: Locale(language),
        supportedLocales: [Locale(language)],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: Builder(builder: (context) => TextButton(
          onPressed: () async {
            exit = await DulineTour.open(context, offerGroup: true);
          },
          child: const Text('Open'),
        ))),
      ));
      await tester.pumpAndSettle();
      Future<void> tap(Finder item) async {
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }
      await tap(find.text('Open'));
      await tap(find.text(copy.skip));
      expect(exit, TourExit.skip);
      await tap(find.text('Open'));
      await tap(find.byType(FilledButton));
      await tap(find.text(copy.back));
      for (var i = 0; i < 6; i++) {
        expect(find.text(copy.steps[i].title), findsOneWidget);
        await tap(find.byType(FilledButton));
      }
      await tap(find.byType(Switch));
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      await tap(find.text(copy.join));
      expect(exit, TourExit.group);
    });
  }
}
