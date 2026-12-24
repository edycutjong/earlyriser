"""python3 -m unittest discover checker"""
import unittest

from suite_table import read, table

LOG = """\
running 4 tests
test away::a ... virtax-try: this says ok in its middle and goes on
virtax-try: more
ok
test away::b ... ok
test away::c ... virtax-try: slow
thread 'away::c' (12) panicked at worker/kernel/tests/memory/away.rs:7:9:
took 11 s, more than 10 s
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
FAILED
test away::d ... virtax-try: cut off here
"""

END = """\

failures:

failures:
    away::c

test result: FAILED. 2 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 1.00s
"""

CHILD = """\
running 2 tests
test handing::a ... 
running 1 test
test handing::b ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 1 filtered out; finished in 0.00s

virtax-try: the other process ended
FAILED
test handing::b ... ok
"""


class Read(unittest.TestCase):
    def test_a_result_is_read_past_what_the_test_printed(self):
        tests, announced = read(LOG)
        self.assertEqual(announced, 4)
        self.assertEqual(tests["away::a"], ("ok", ""))
        self.assertEqual(tests["away::b"], ("ok", ""))

    def test_a_failure_keeps_where_and_why(self):
        tests, _ = read(LOG)
        self.assertEqual(
            tests["away::c"],
            ("FAILED", "worker/kernel/tests/memory/away.rs:7:9: took 11 s, more than 10 s"),
        )

    def test_a_test_without_a_result_is_unfinished(self):
        self.assertEqual(read(LOG)[0]["away::d"], ("unfinished", ""))

    def test_the_suites_own_summary_gives_no_result(self):
        self.assertEqual(read(LOG + END)[0]["away::d"], ("unfinished", ""))

    def test_a_test_that_starts_the_program_again_keeps_its_own_result(self):
        tests, announced = read(CHILD)
        self.assertEqual(announced, 2)
        self.assertEqual(list(tests.items()), [("handing::a", ("FAILED", "")), ("handing::b", ("ok", ""))])

    def test_a_table_is_read_back(self):
        self.assertEqual(table("# 2 of 2\na::b\tok\na::c\tFAILED\twhy\n"), {"a::b": "ok", "a::c": "FAILED"})


if __name__ == "__main__":
    unittest.main()
