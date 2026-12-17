"""Run with `python3 -I cli/smoke_test.py`, or from the repository root with
`python3 -I -m unittest discover -s cli -p smoke_test.py`."""

import json
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

# -I leaves the script's directory off sys.path; import the sibling module explicitly.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import smoke


class VersionTest(unittest.TestCase):
    def build(self, home, version):
        # Stands in for the stamped binary; only --version matters before the API checks.
        binary = Path(home) / "codaset"
        binary.write_text(f"#!/bin/sh\necho 'codaset version {version}'\n")
        binary.chmod(0o755)

    def test_reads_the_version_goreleaser_built(self):
        with TemporaryDirectory() as dist:
            metadata = {"version": "1.2.3", "tag": "v1.2.3"}
            Path(dist, "metadata.json").write_text(json.dumps(metadata))
            self.assertEqual(smoke.built_version(Path(dist)), "1.2.3")

    def test_refuses_a_binary_without_the_built_version(self):
        for stamped in ("dev", "1.2.2"):
            with TemporaryDirectory() as home, self.subTest(stamped=stamped):
                self.build(home, stamped)
                with self.assertRaisesRegex(SystemExit, "version"):
                    smoke.check_version(Path(home), "1.2.3")

    def test_accepts_the_built_version(self):
        with TemporaryDirectory() as home:
            self.build(home, "1.2.3")
            smoke.check_version(Path(home), "1.2.3")


class DowngradeTest(unittest.TestCase):
    def casks(self, tap, new):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        directory = Path(tmp.name)
        if tap:
            (directory / "tap.rb").write_text(f'cask "codaset" do\n  version "{tap}"\nend\n')
        (directory / "new.rb").write_text(f'cask "codaset" do\n  version "{new}"\nend\n')
        return directory / "tap.rb", directory / "new.rb"

    def test_allows_the_first_release_a_newer_version_and_a_rerun(self):
        for tap, new in ((None, "0.1.0"), ("1.2.3", "1.2.4"), ("1.9.9", "1.10.0"),
                         ("1.2.3", "1.2.3")):
            with self.subTest(tap=tap, new=new):
                smoke.refuse_downgrade(*self.casks(tap, new))

    def test_refuses_an_older_version_or_one_it_cannot_compare(self):
        for tap, new in (("1.10.0", "1.9.9"), ("2.0.0", "1.99.99"), ("1.2.3-beta", "1.2.4")):
            with self.subTest(tap=tap, new=new), self.assertRaises(SystemExit):
                smoke.refuse_downgrade(*self.casks(tap, new))


if __name__ == "__main__":
    unittest.main()
