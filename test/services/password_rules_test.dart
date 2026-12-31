import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:planning_app/localization/password_strings.dart';
import 'package:planning_app/services/password_rules.dart';
import 'package:planning_app/widgets/password_strength_meter.dart';

void main() {
  group('checkPassword matches the server rules', () {
    test('accepts ordinary long passwords', () {
      expect(
        checkPassword('Gurke-mit-Zimt7', email: 'sara@example.invalid'),
        isNull,
      );
      expect(checkPassword('حديقة الياسمين'), isNull);
      expect(checkPassword('كلمةسرية'), isNull);
    });

    test('rejects empty, short and too long', () {
      expect(checkPassword(''), PasswordIssue.required);
      expect(checkPassword('   '), PasswordIssue.required);
      expect(checkPassword('abc123'), PasswordIssue.tooShort);
      expect(checkPassword('ö' * 37), PasswordIssue.tooLong);
      expect(checkPassword('x' * 72), PasswordIssue.tooCommon);
      expect(checkPassword('${'x' * 36}${'y' * 36}'), isNull);
    });

    test('rejects common passwords, repeats and sequences', () {
      expect(checkPassword('Password123'), PasswordIssue.tooCommon);
      expect(checkPassword('QWERTZ123'), PasswordIssue.tooCommon);
      expect(checkPassword('23456789'), PasswordIssue.tooCommon);
      expect(checkPassword('aaaaaaaaa'), PasswordIssue.tooCommon);
    });

    test('rejects the email or its name part', () {
      const mail = 'sara.haddad@example.invalid';
      expect(
        checkPassword('Sara.Haddad@example.invalid', email: mail),
        PasswordIssue.sameAsEmail,
      );
      expect(
        checkPassword('sara.haddad', email: mail),
        PasswordIssue.sameAsEmail,
      );
    });
  });

  test('strength grows with length and variety', () {
    expect(passwordStrength('abc'), PasswordStrength.weak);
    expect(passwordStrength('gurkenzimt'), PasswordStrength.fair);
    expect(passwordStrength('Gurke-mit-Zimt7'), PasswordStrength.strong);
    expect(passwordStrength('a long simple sentence'), PasswordStrength.strong);
  });

  testWidgets('meter shows hint, then strength and the broken rule', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PasswordStrengthMeter(controller: controller)),
      ),
    );
    expect(find.text(PasswordStrings.en.hint), findsOneWidget);

    controller.text = 'abc';
    await tester.pump();
    expect(find.text(PasswordStrings.en.weak), findsOneWidget);
    expect(find.text(PasswordStrings.en.tooShort), findsOneWidget);

    controller.text = 'Gurke-mit-Zimt7';
    await tester.pump();
    expect(find.text(PasswordStrings.en.strong), findsOneWidget);
    expect(find.text(PasswordStrings.en.tooShort), findsNothing);
  });

  testWidgets('meter speaks Arabic and German', (tester) async {
    final controller = TextEditingController(text: 'abc');
    addTearDown(controller.dispose);
    for (final (code, strings) in [
      ('ar', PasswordStrings.ar),
      ('de', PasswordStrings.de),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          locale: Locale(code),
          supportedLocales: const [Locale('en'), Locale('de'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(body: PasswordStrengthMeter(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(strings.tooShort), findsOneWidget);
    }
  });
}
