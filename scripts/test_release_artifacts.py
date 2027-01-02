"""Check what a release hands out: licence files and pinned images."""

from pathlib import Path
import re
import subprocess
import tarfile
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
CHECK = ROOT / "scripts/check_notices.sh"


def check(artifact):
    return subprocess.run(["sh", CHECK, artifact], capture_output=True, text=True, timeout=60)


def without(archive, name, out):
    with tarfile.open(archive) as source, tarfile.open(out, "w:gz") as target:
        for member in source:
            if Path(member.name).name != name:
                target.addfile(member, source.extractfile(member) if member.isfile() else None)


class NoticesTest(unittest.TestCase):
    def test_install_bundle(self):
        work = Path(self.enterContext(tempfile.TemporaryDirectory()))
        subprocess.run(["sh", ROOT / "deploy/install/bundle.sh", "0.0.0", work],
                       check=True, capture_output=True, timeout=60)
        bundle = work / "kumonren-compose.tar.gz"
        done = check(bundle)
        self.assertEqual(done.returncode, 0, done.stderr)
        for name in ("LICENSE", "NOTICE"):
            with self.subTest(name=name):
                without(bundle, name, work / "less.tar.gz")
                done = check(work / "less.tar.gz")
                self.assertEqual(done.returncode, 1, done.stderr)
                self.assertIn(f"lacks {name}", done.stderr)

    def test_bundle_has_what_compose_mounts(self):
        work = Path(self.enterContext(tempfile.TemporaryDirectory()))
        subprocess.run(["sh", ROOT / "deploy/install/bundle.sh", "0.0.0", work],
                       check=True, capture_output=True, timeout=60)
        with tarfile.open(work / "kumonren-compose.tar.gz") as bundle:
            names = {Path(name).as_posix() for name in bundle.getnames()}
        mounted = set(re.findall(r"- \./([\w./-]+):/", "".join(
            (ROOT / "deploy/compose" / name).read_text() for name in ("compose.yaml", "team.yaml"))))
        self.assertIn("egress", mounted)
        self.assertEqual(mounted - names, set())
        # The command `update` of release 0.2.0 stops when the new release lacks it.
        self.assertIn("openshell/gateway.toml", names)

    def test_chart_and_images_include_them(self):
        # Helm skips a missing file silently; the release checks the packaged chart too.
        for name in ("LICENSE", "NOTICE"):
            self.assertEqual((ROOT / "deploy/helm/kumonren" / name).resolve(), ROOT / name)
        for dockerfile in ("app", "migrate", "sandbox"):
            text = (ROOT / f"deploy/{dockerfile}.Dockerfile").read_text()
            self.assertIn("\nCOPY LICENSE NOTICE /licenses/\n", text, dockerfile)


class PinnedImagesTest(unittest.TestCase):
    def test_compose_images_have_digests(self):
        # Our own images are named by the version of the release.
        named = re.compile(r"^(?:\s+image:|x-image-\S+:|\w+_image =)\s*(.+)$", re.M)
        files = [*(ROOT / "deploy/compose").glob("*.yaml"),
                 ROOT / "deploy/install/release.yaml", ROOT / "deploy/install/plan.yaml"]
        digests = {}
        for file in files:
            for value in named.findall(file.read_text()):
                ref = value.split()[-1].strip('"')
                if ref.startswith("*") or "KUMONREN_VERSION" in ref:
                    continue
                with self.subTest(file=file.name, ref=ref):
                    self.assertRegex(ref, r"@sha256:[0-9a-f]{64}$")
                    name, digest = ref.rsplit("@", 1)
                    digests.setdefault(name.rsplit("}", 1)[-1], set()).add(digest)
        self.assertIn("ghcr.io/stripe/smokescreen:v1.0.1", digests)
        self.assertEqual({name: found for name, found in digests.items() if len(found) > 1}, {})


if __name__ == "__main__":
    unittest.main()
