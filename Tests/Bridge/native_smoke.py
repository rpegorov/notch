"""Exercise Chromium's actual stdio framing with a disposable home and an installed launcher."""
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import uuid

binary = Path(sys.argv[1]).resolve()
root = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory() as home:
    home = Path(home).resolve()
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home))
    app = home / "Notch with spaces.app"
    (app / "Contents/MacOS").mkdir(parents=True)
    (app / "Contents/MacOS/Notch").symlink_to(binary)
    installer = root / "Scripts/install-chrome-host"
    manifest = Path(subprocess.check_output([installer, "a"*32, "--app", app], text=True, env=env).strip())
    host = json.loads(manifest.read_text())
    assert host["allowed_origins"] == ["chrome-extension://"+"a"*32+"/"]
    key = str(uuid.uuid4())
    folder = home / "Library/Application Support/Notch/Media"
    def exchange():
        data = json.dumps(dict(id=key, source="Fixture", title="Track", artist="", position=0,
                               duration=4, isPlaying=True)).encode()
        raw = subprocess.check_output([host["path"]], env=env, input=struct.pack("<I",len(data))+data, timeout=4)
        assert struct.unpack("<I",raw[:4])[0] == len(raw)-4
        return json.loads(raw[4:])
    assert exchange() == {}
    assert json.loads((folder / (key + ".json")).read_text())["id"] == key
    command = {"type":"seek","seconds":2}
    (folder / (key + ".action")).write_text(json.dumps(command))
    assert exchange() == command
    assert exchange() == {}
    print("Native messaging: installed launcher, session isolation, state and one-shot command OK")
