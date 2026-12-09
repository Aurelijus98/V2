/// Whole years between [birthdate] and [today] (calendar dates, no time zone games).
int ageOn(DateTime birthdate, DateTime today) {
  var age = today.year - birthdate.year;
  final hadBirthday =
      today.month > birthdate.month ||
      (today.month == birthdate.month && today.day >= birthdate.day);
  if (!hadBirthday) age--;
  return age;
}

bool isOldEnough(DateTime birthdate, DateTime today, {int minimumAge = 16}) =>
    !birthdate.isAfter(today) && ageOn(birthdate, today) >= minimumAge;

/// Kratos `format: date` string, e.g. `2001-04-09`.
String formatBirthdate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

int daysInMonth(int year, int month) => DateTime.utc(year, month + 1, 0).day;
