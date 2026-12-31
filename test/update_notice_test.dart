import 'package:flutter_test/flutter_test.dart';
import 'package:planning_app/widgets/update_notice.dart';

void main() {
  test('Update prompt respects the version and reminder interval', () {
    expect(shouldNotifyUpdate(0, null, null, 100), isFalse);
    expect(shouldNotifyUpdate(21, null, null, 100), isTrue);
    expect(shouldNotifyUpdate(21, 21, 100, 101), isFalse);
    expect(shouldNotifyUpdate(22, 21, 100, 101), isTrue);
    expect(shouldNotifyUpdate(21, 21, 100, 86400100), isTrue);
  });
}
