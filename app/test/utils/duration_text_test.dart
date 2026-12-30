import 'package:flutter_test/flutter_test.dart';
import 'package:repiq/utils/duration_text.dart';

void main() {
  const cases = {
    '20': '0:20:00',
    '90': '1:30:00',
    '20:30': '0:20:30',
    '90:05': '1:30:05',
    ' 1:05:00 ': '1:05:00',
    '0:01:30': '0:01:30',
    '': null,
    '0': null,
    'fast': null,
    '-5': null,
    '1:75': null,
    '1:75:00': null,
    '1:2:3:4': null,
  };
  cases.forEach((typed, expected) {
    test('"$typed" is $expected', () => expect(readDuration(typed), expected));
  });
}
