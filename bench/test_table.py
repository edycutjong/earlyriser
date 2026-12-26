"""The table a series is read from."""
import unittest

from table import table


def row(run, side, first, cold="yes", early="yes"):
    return {"run": str(run), "side": side, "cold": cold, "early": early, "first_s": str(first), "note": ""}


class Table(unittest.TestCase):
    def test_median_worst_and_every_value_a_side(self):
        rows = [row(1, "stock", 9, early="no"), row(2, "stock", 7, early="no"), row(3, "stock", 8, early="no"), row(1, "ours", 1.5)]
        text = table(rows)
        self.assertIn("| stock | 3 | 8 | 7 | 9 | 7 8 9 |", text)
        self.assertIn("| ours | 1 | 1.5 | 1.5 | 1.5 | 1.5 |", text)

    def test_a_warm_run_and_a_run_of_ours_that_was_not_early_are_said_and_left_out(self):
        rows = [row(1, "ours", 1), row(2, "ours", 100, cold="no"), row(3, "ours", 50, early="no")]
        text = table(rows)
        self.assertIn("Not cold, not counted: ours run 2.", text)
        self.assertIn("**Did not start early, a failure**: ours run 3.", text)
        self.assertIn("| ours | 1 | 1 | 1 | 1 | 1 |", text)

    def test_a_run_that_failed_or_read_a_wrong_page_is_said_and_left_out(self):
        rows = [row(1, "stock", 4, early="-"), row(2, "stock", 1, early="-") | {"note": "wake failed"}]
        rows += [row(1, "ours", 2) | {"wrong": "0"}, row(2, "ours", 1) | {"wrong": "3"}, row(3, "ours", 1) | {"wrong": "failed"}]
        text = table(rows)
        self.assertIn("**Failed, not counted**: stock run 2 (wake failed).", text)
        self.assertIn("**Wrong or unread memory, not counted**: ours run 2 (3), 3 (failed).", text)
        self.assertIn("| stock | 1 | 4 | 4 | 4 | 4 |", text)
        self.assertIn("| ours | 1 | 2 | 2 | 2 | 2 |", text)

    def test_the_side_with_the_setting_off_is_not_expected_to_start_early(self):
        self.assertIn("| off | 1 | 3 | 3 | 3 | 3 |", table([row(1, "off", 3, early="no")]))

    def test_a_try_the_script_did_not_count_is_left_out(self):
        rows = [row(1, "ours", 5) | {"counted": "yes"}, row(2, "ours", 1) | {"counted": "no"}]
        text = table(rows)
        self.assertIn("The script did not count the try: ours run 2.", text)
        self.assertIn("| ours | 1 | 5 | 5 | 5 | 5 |", text)

    def test_a_side_with_nothing_to_count_reads_not_run(self):
        self.assertIn("| stock | 0 | not run |", table([row(1, "stock", "-", early="no")]))


if __name__ == "__main__":
    unittest.main()
