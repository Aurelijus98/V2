import unittest
from datetime import date
from age_gate import check

TODAY = date(2026, 12, 9)

class T(unittest.TestCase):
    def test_15_rejected(self):
        self.assertIsNotNone(check({"birthdate": "2011-12-10"}, TODAY))  # turns 16 tomorrow
    def test_exactly_16_ok(self):
        self.assertIsNone(check({"birthdate": "2010-12-09"}, TODAY))     # 16 today
    def test_adult_ok(self):
        self.assertIsNone(check({"birthdate": "1990-05-01"}, TODAY))
    def test_leap_day(self):
        self.assertIsNone(check({"birthdate": "2008-02-29"}, TODAY))
    def test_future_missing_bad(self):
        self.assertIsNotNone(check({"birthdate": "2030-01-01"}, TODAY))
        self.assertIsNotNone(check({}, TODAY))
        self.assertIsNotNone(check({"birthdate": "nope"}, TODAY))

if __name__ == "__main__":
    unittest.main()
