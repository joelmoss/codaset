"""Run with `python3 -I -B cli/smoke_test.py`, or from the repository root with
`python3 -I -B -m unittest discover -s cli -p smoke_test.py`."""

import json
import platform
import subprocess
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


class InstallerTest(unittest.TestCase):
    def test_bad_checksum_leaves_the_existing_installation_alone(self):
        with TemporaryDirectory() as directory:
            home = Path(directory)
            binary = home / ".local/bin/codaset"
            binary.parent.mkdir(parents=True)
            binary.write_text("previous installation")
            arch = {"aarch64": "arm64", "arm64": "arm64", "x86_64": "amd64"}[platform.machine()]
            archive = f"codaset_{platform.system().lower()}_{arch}.tar.gz"
            (home / archive).write_bytes(b"damaged download")
            (home / "checksums.txt").write_text(f"{'0' * 64}  {archive}\n")
            with self.assertRaises(subprocess.CalledProcessError):
                smoke.install(home, home)
            self.assertEqual(binary.read_text(), "previous installation")
            self.assertEqual(list(binary.parent.iterdir()), [binary])


class DowngradeTest(unittest.TestCase):
    def test_allows_the_first_release_a_newer_version_and_a_rerun(self):
        for current, new in (("", "v0.1.0"), ("v1.9.9", "v1.10.0"), ("v1.2.3", "v1.2.3")):
            with self.subTest(current=current, new=new):
                smoke.refuse_downgrade(current, new)

    def test_refuses_an_older_version_or_one_it_cannot_compare(self):
        for current, new in (("v1.10.0", "v1.9.9"), ("v2.0.0", "v1.99.99"),
                             ("v1.2.3-beta", "v1.2.4"), ("", "v01.2.3")):
            with self.subTest(current=current, new=new), self.assertRaises(SystemExit):
                smoke.refuse_downgrade(current, new)


if __name__ == "__main__":
    unittest.main()
