"""Verify the prepared feed, detect modified downloads, and check upgrade ordering."""
import base64
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
appcast = runpy.run_path(str(ROOT / "Scripts/appcast.py"))
verify = appcast["process"]
advance = appcast["advance"]
tag = appcast["tag"]
out = Path(sys.argv.pop(1))
xml = out / "appcast.xml"
item = ET.parse(xml).find("channel/item")
version = item.findtext(tag("shortVersionString"))
build = int(item.findtext(tag("version")))
dmg = out / f"Notch-{version}.dmg"
notes = ROOT / "Releases" / f"{version}.md"
tool = ROOT / "build/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update"
signature = item.find("enclosure").get(tag("edSignature"))


def valid(path, *args):
    return subprocess.run([tool, "--account", "org.rpegorov.notch", "--verify", path, *args],
                          capture_output=True, timeout=45).returncode == 0


class ReleaseTests(unittest.TestCase):
    def test_signed_feed_and_enclosure(self):
        self.assertTrue(valid(xml))
        self.assertTrue(valid(dmg, signature))
        self.assertEqual(len(base64.b64decode(signature)), 64)
        with redirect_stdout(StringIO()) as result:
            verify("verify", out / "Notch.app", dmg, xml, notes)
        self.assertEqual(result.getvalue().strip(), signature)

    def test_corrupt_assets(self):
        with tempfile.TemporaryDirectory() as temp:
            for source, args in [(xml, []), (dmg, [signature])]:
                data = bytearray(source.read_bytes())
                if source == xml:
                    data[data.index(b"Notch updates")] = ord("X")
                else:
                    data[len(data)//2] ^= 1
                altered = Path(temp) / source.name
                altered.write_bytes(data)
                self.assertFalse(valid(altered, *args))

    def test_upgrade_order(self):
        newer = version.split(".")
        newer[-1] = str(int(newer[-1]) + 1)
        advance(xml, build + 1, ".".join(newer))
        with self.assertRaises(ValueError):
            advance(xml, build, ".".join(newer))
        with self.assertRaises(ValueError):
            advance(xml, build + 1, version)


if __name__ == "__main__":
    unittest.main()
