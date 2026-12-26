"""Where the pool is damaged on purpose."""
import os
import tempfile
import unittest


import damage


class Damage(unittest.TestCase):
    def test_only_the_changed_mib_of_a_sparse_file_are_found_and_the_middle_of_the_longest_run_is_flipped(self):
        with tempfile.TemporaryDirectory() as folder:
            pool = os.path.join(folder, "pool")
            with open(pool, "wb") as file:
                file.truncate(64 * damage.MIB)
                file.write(os.urandom(damage.MIB))
            before = dict(damage.hashes(pool))
            with open(pool, "r+b") as file:
                for number in (8, 20, 21, 22):
                    file.seek(number * damage.MIB)
                    file.write(os.urandom(damage.MIB))
            after = dict(damage.hashes(pool))
            changed = damage.changed(before, after)
            self.assertEqual(changed, [8, 20, 21, 22])
            self.assertEqual(damage.middle(changed), 21)
            damage.flip(pool, 21)
            self.assertEqual(damage.changed(after, dict(damage.hashes(pool))), [21])


class Runs(unittest.TestCase):
    def test_the_longest_run_and_its_middle(self):
        numbers = [9, 1, 2, 3, 4, 7, 8]
        self.assertEqual(damage.longest(numbers), [1, 2, 3, 4])
        self.assertEqual(damage.middle(numbers), 3)


if __name__ == "__main__":
    unittest.main()
