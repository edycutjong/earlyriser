"""python3 -m unittest discover checker"""
import unittest

from suite_table import IDLE, Run, problems, table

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

test result: FAILED. 2 passed; 2 failed; 0 ignored; 0 measured; 0 filtered out; finished in 1.00s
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


def whole(*tests, passed, failed=0):
    lines = [f"running {len(tests)} tests"] + [f"test {name} ... {rest}" for name, rest in tests]
    return "\n".join([*lines, "", f"test result: x. {passed} passed; {failed} failed; 0 ignored; 0 measured; 0 filtered out"])


class Read(unittest.TestCase):
    def test_a_result_is_read_past_what_the_test_printed(self):
        run = Run(LOG)
        self.assertEqual(run.announced, 4)
        self.assertEqual(run.tests["away::a"], ("ok", ""))
        self.assertEqual(run.tests["away::b"], ("ok", ""))

    def test_a_failure_keeps_where_and_why(self):
        self.assertEqual(
            Run(LOG).tests["away::c"],
            ("FAILED", "worker/kernel/tests/memory/away.rs:7:9: took 11 s, more than 10 s"),
        )

    def test_a_test_without_a_result_is_unfinished(self):
        self.assertEqual(Run(LOG).tests["away::d"], ("unfinished", ""))

    def test_the_list_of_failures_at_the_end_is_no_result(self):
        run = Run(LOG.replace("cut off here", "\nFAILED") + END)
        self.assertEqual([result for result, _ in run.tests.values()], ["ok", "ok", "FAILED", "FAILED"])
        self.assertEqual(run.incomplete(), [])

    def test_another_process_does_not_count(self):
        run = Run(CHILD + "\ntest result: FAILED. 1 passed; 1 failed; 0 ignored;")
        self.assertEqual({name: result for name, (result, _) in run.tests.items()}, {"handing::a": "FAILED", "handing::b": "ok"})
        self.assertEqual(run.incomplete(), [])

    def test_a_line_of_the_tests_own_that_ends_in_ok_is_no_pass(self):
        run = Run(whole(("away::a", "step 1 ok\nthread 'x' panicked at a.rs:1:1:\nbad\nFAILED"), passed=0, failed=1))
        self.assertEqual(run.tests["away::a"][0], "FAILED")

    def test_a_machine_that_dies_after_such_a_line_leaves_the_test_unfinished(self):
        run = Run("running 2 tests\ntest away::a ... ok\ntest away::b ... step 1 ok\n")
        self.assertEqual(run.tests["away::b"][0], "unfinished")
        self.assertTrue(run.incomplete())

    def test_tests_that_test_nothing_are_idle(self):
        name = next(iter(IDLE))
        self.assertEqual(Run(whole((name, "ok"), passed=1)).tests[name][0], "idle")


class Check(unittest.TestCase):
    def test_a_good_run(self):
        self.assertEqual(problems(Run(whole(("a::a", "ok"), ("a::b", "ok"), passed=2))), [])

    def test_no_test_at_all(self):
        self.assertTrue(problems(Run(whole(passed=0))))
        self.assertTrue(problems(Run("")))

    def test_the_suites_own_count_must_agree(self):
        self.assertTrue(problems(Run(whole(("a::a", "ok"), ("a::b", "ok"), passed=1, failed=1))))

    def test_only_what_failed_before_may_fail(self):
        before = {"a::a": "FAILED", "a::b": "ok"}
        run = Run(whole(("a::a", "FAILED"), ("a::b", "ok"), passed=1, failed=1))
        self.assertEqual(problems(run, before), [])
        self.assertTrue(problems(run))
        run = Run(whole(("a::a", "ok"), ("a::b", "FAILED"), passed=1, failed=1))
        self.assertTrue(problems(run, before))

    def test_a_table_of_a_run_that_died_excuses_nothing(self):
        self.assertTrue(problems(Run(whole(("a::a", "FAILED"), passed=0, failed=1)), {"a::a": "unfinished"}))

    def test_a_filter_that_matches_nothing_beside_one_that_does(self):
        run = Run(whole(("a::a", "ok"), passed=1))
        self.assertEqual(problems(run, None, ["a::"]), [])
        self.assertEqual(problems(run, None, ["a::", "typo"]), ["no test has typo in its name"])

    def test_a_new_test_that_fails(self):
        run = Run(whole(("a::a", "ok"), ("new::a", "FAILED"), passed=1, failed=1))
        self.assertTrue(problems(run, {"a::a": "ok"}))

    def test_a_test_that_is_gone(self):
        run = Run(whole(("a::a", "ok"), passed=1))
        self.assertTrue(problems(run, {"a::a": "ok", "b::b": "ok"}))
        self.assertEqual(problems(run, {"a::a": "ok", "b::b": "ok"}, ["a::"]), [])

    def test_a_table_is_read_back(self):
        self.assertEqual(table("# 2 of 2\na::a\tok\nb::b\tFAILED\tx.rs:1:1: no\n"), {"a::a": "ok", "b::b": "FAILED"})


if __name__ == "__main__":
    unittest.main()
