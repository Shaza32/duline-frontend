// lib/services/password_rules.dart
//
// The same rules the server enforces (PasswordPolicy.java), checked early so the
// user sees why a password is refused. Keep the two lists in sync.
import 'dart:convert';

enum PasswordIssue { required, tooShort, tooLong, tooCommon, sameAsEmail }

enum PasswordStrength { weak, fair, strong }

const int kPasswordMinLength = 8;
const int kPasswordMaxBytes = 72;

const Set<String> _common = {
  '12345678',
  '123456789',
  '1234567890',
  '12341234',
  '11111111',
  '00000000',
  '87654321',
  'password',
  'password1',
  'password123',
  'passwort',
  'passwort1',
  'passwort123',
  'qwertyui',
  'qwerty12',
  'qwerty123',
  'qwertz12',
  'qwertz123',
  'qwertzuiop',
  'qwertyuiop',
  'asdfghjk',
  'asdfasdf',
  'yxcvbnm1',
  'iloveyou',
  'iloveyou1',
  'letmein1',
  'welcome1',
  'welcome123',
  'willkommen',
  'willkommen1',
  'hallo123',
  'hallo1234',
  'hallohallo',
  'admin123',
  'administrator',
  'abc12345',
  'abcd1234',
  'abcdefgh',
  'aa123456',
  'a1b2c3d4',
  '1q2w3e4r',
  '1qaz2wsx',
  'zaq12wsx',
  'football',
  'baseball',
  'superman',
  'sunshine',
  'princess',
  'dragon12',
  'monkey12',
  'master12',
  'trustno1',
  'starwars',
  'whatever',
  'changeme',
  'secret12',
  'geheim12',
  'schatz123',
  'sommer2024',
  'sommer2025',
  'sommer2026',
  'winter2024',
  'winter2025',
  'winter2026',
  'duline123',
  'duline2026',
  'nestly123',
  'österreich',
  'oesterreich',
  'austria1',
  'vienna123',
  'wien1234',
  'deutschland',
  'samsung1',
  'iphone123',
  'google123',
  'facebook',
  'instagram',
  'computer',
  'internet',
  'password!',
  'p@ssw0rd',
  'passw0rd',
  'pa55word',
  'habibi123',
  'mohammad',
  'muhammad',
  'ahmad123',
  'mohamed1',
  'allah123',
  'bismillah',
  'syria123',
  'damascus',
};

/// Returns the first broken rule, or null when the password is acceptable.
PasswordIssue? checkPassword(String password, {String? email}) {
  if (password.trim().isEmpty) return PasswordIssue.required;
  if (password.runes.length < kPasswordMinLength) return PasswordIssue.tooShort;
  if (utf8.encode(password).length > kPasswordMaxBytes) {
    return PasswordIssue.tooLong;
  }

  final lower = password.trim().toLowerCase();
  final mail = email?.trim().toLowerCase() ?? '';
  if (mail.isNotEmpty) {
    final at = mail.indexOf('@');
    final local = at > 0 ? mail.substring(0, at) : mail;
    if (lower == mail || lower == local) return PasswordIssue.sameAsEmail;
  }
  if (_common.contains(lower) || _oneCharacter(lower) || _sequence(lower)) {
    return PasswordIssue.tooCommon;
  }
  return null;
}

/// A rough meter for the user. Only acceptable passwords can be fair or strong.
PasswordStrength passwordStrength(String password, {String? email}) {
  if (checkPassword(password, email: email) != null) {
    return PasswordStrength.weak;
  }
  var kinds = 0;
  if (RegExp(r'[a-z]').hasMatch(password)) kinds++;
  if (RegExp(r'[A-Z]').hasMatch(password)) kinds++;
  if (RegExp(r'[0-9]').hasMatch(password)) kinds++;
  if (RegExp(r'[^A-Za-z0-9]').hasMatch(password)) kinds++;
  final length = password.runes.length;
  if (length >= 14 || (length >= 10 && kinds >= 3)) {
    return PasswordStrength.strong;
  }
  return PasswordStrength.fair;
}

bool _oneCharacter(String value) => value.runes.toSet().length == 1;

bool _sequence(String value) {
  final points = value.runes.toList();
  var up = true;
  var down = true;
  for (var i = 1; i < points.length; i++) {
    up &= points[i] == points[i - 1] + 1;
    down &= points[i] == points[i - 1] - 1;
  }
  return up || down;
}
