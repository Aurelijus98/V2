import 'package:aurora_globe/features/auth/data/age.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final today = DateTime(2026, 12, 9);

  test('age counts whole years and the birthday itself', () {
    expect(ageOn(DateTime(2010, 12, 9), today), 16);
    expect(ageOn(DateTime(2010, 12, 10), today), 15);
    expect(ageOn(DateTime(2010, 1, 1), today), 16);
    expect(ageOn(DateTime(1990, 6, 15), today), 36);
  });

  test('16+ rule', () {
    expect(isOldEnough(DateTime(2010, 12, 9), today), isTrue);
    expect(isOldEnough(DateTime(2010, 12, 10), today), isFalse);
    expect(isOldEnough(DateTime(2030, 1, 1), today), isFalse);
  });

  test('leap-day birthdays', () {
    expect(ageOn(DateTime(2008, 2, 29), DateTime(2024, 2, 28)), 15);
    expect(ageOn(DateTime(2008, 2, 29), DateTime(2024, 2, 29)), 16);
    expect(ageOn(DateTime(2008, 2, 29), DateTime(2025, 3, 1)), 17);
  });

  test('format and days in month', () {
    expect(formatBirthdate(DateTime(2001, 4, 9)), '2001-04-09');
    expect(daysInMonth(2024, 2), 29);
    expect(daysInMonth(2026, 2), 28);
    expect(daysInMonth(2026, 4), 30);
    expect(daysInMonth(2026, 12), 31);
  });
}
