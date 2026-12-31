import 'package:flutter/widgets.dart';

import '../services/password_rules.dart';

/// Texts for password rules, the strength meter and the login lock.
class PasswordStrings {
  final String required;
  final String tooShort;
  final String tooLong;
  final String tooCommon;
  final String sameAsEmail;
  final String hint;
  final String weak;
  final String fair;
  final String strong;
  final String tooManyAttempts;
  final String rejectedByServer;

  const PasswordStrings({
    required this.required,
    required this.tooShort,
    required this.tooLong,
    required this.tooCommon,
    required this.sameAsEmail,
    required this.hint,
    required this.weak,
    required this.fair,
    required this.strong,
    required this.tooManyAttempts,
    required this.rejectedByServer,
  });

  static const en = PasswordStrings(
    required: 'Please enter a password.',
    tooShort: 'Use at least 8 characters.',
    tooLong: 'This password is too long.',
    tooCommon: 'This password is too common. Try a few words together.',
    sameAsEmail: 'Do not use your email as the password.',
    hint: 'At least 8 characters. A short sentence works well.',
    weak: 'Weak',
    fair: 'Good',
    strong: 'Strong',
    tooManyAttempts:
        'Too many wrong attempts. Please wait 15 minutes or reset your password.',
    rejectedByServer:
        'This password is not allowed. Use at least 8 characters that are not easy to guess.',
  );

  static const de = PasswordStrings(
    required: 'Bitte ein Passwort eingeben.',
    tooShort: 'Mindestens 8 Zeichen verwenden.',
    tooLong: 'Dieses Passwort ist zu lang.',
    tooCommon:
        'Dieses Passwort ist zu häufig. Versuch ein paar Wörter zusammen.',
    sameAsEmail: 'Bitte nicht die E-Mail-Adresse als Passwort verwenden.',
    hint: 'Mindestens 8 Zeichen. Ein kurzer Satz funktioniert gut.',
    weak: 'Schwach',
    fair: 'Gut',
    strong: 'Stark',
    tooManyAttempts:
        'Zu viele falsche Versuche. Bitte 15 Minuten warten oder das Passwort zurücksetzen.',
    rejectedByServer:
        'Dieses Passwort ist nicht erlaubt. Mindestens 8 Zeichen, die nicht leicht zu erraten sind.',
  );

  static const ar = PasswordStrings(
    required: 'يرجى إدخال كلمة المرور.',
    tooShort: 'استعمل 8 أحرف على الأقل.',
    tooLong: 'كلمة المرور طويلة كتير.',
    tooCommon: 'كلمة المرور هاي مشهورة كتير. جرّب كذا كلمة مع بعض.',
    sameAsEmail: 'لا تستعمل الإيميل ككلمة مرور.',
    hint: '8 أحرف على الأقل. جملة قصيرة بتمشي منيح.',
    weak: 'ضعيفة',
    fair: 'منيحة',
    strong: 'قوية',
    tooManyAttempts:
        'محاولات غلط كتير. استنى 15 دقيقة أو غيّر كلمة المرور من "نسيت كلمة المرور".',
    rejectedByServer:
        'كلمة المرور هاي مو مسموحة. استعمل 8 أحرف على الأقل وما تكون سهلة الحزر.',
  );

  static PasswordStrings of(BuildContext context) {
    switch (Localizations.maybeLocaleOf(context)?.languageCode) {
      case 'de':
        return de;
      case 'ar':
        return ar;
      default:
        return en;
    }
  }

  String issue(PasswordIssue issue) {
    switch (issue) {
      case PasswordIssue.required:
        return required;
      case PasswordIssue.tooShort:
        return tooShort;
      case PasswordIssue.tooLong:
        return tooLong;
      case PasswordIssue.tooCommon:
        return tooCommon;
      case PasswordIssue.sameAsEmail:
        return sameAsEmail;
    }
  }

  String strength(PasswordStrength value) {
    switch (value) {
      case PasswordStrength.weak:
        return weak;
      case PasswordStrength.fair:
        return fair;
      case PasswordStrength.strong:
        return strong;
    }
  }
}
