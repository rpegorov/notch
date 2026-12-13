import json
import os
import pathlib
import subprocess
import tempfile
import time
import unittest

PROGRAM = pathlib.Path(__file__).resolve().parents[2] / "Integrations/Agents/notch-requests"


class RequestsTest(unittest.TestCase):
    def setUp(self):
        home = tempfile.TemporaryDirectory()
        self.addCleanup(home.cleanup)
        self.env = dict(os.environ, HOME=home.name)

    def call(self, action, payload=None):
        return json.loads(subprocess.check_output([PROGRAM, action], input=json.dumps(payload), env=self.env, timeout=4, text=True))

    def ask(self, provider):
        job = subprocess.Popen([PROGRAM, provider, "--timeout", "5"], stdin=subprocess.PIPE,
                               stdout=subprocess.PIPE, env=self.env, text=True)
        self.addCleanup(lambda: job.poll() is None and job.kill())
        job.stdin.write(json.dumps(dict(hook_event_name="PermissionRequest", tool_name="Bash", session_id="demo",
                                        tool_input={"command": "pwd"}, question="Which?", choices=["A", "B"])))
        job.stdin.close()
        for _ in range(12):
            result = self.call("list")
            if result:
                return job, result[0]
            time.sleep(.05)
        self.fail("no pending request")

    def test_decision_roundtrip(self):
        for source, decision in [("codex", "deny"), ("claude", "allow"), ("question", "B")]:
            job, req = self.ask(source)
            answer = dict(id=req["id"], digest=req["digest"], answer=decision)
            self.assertFalse(self.call("reply", dict(answer, digest="stale"))["accepted"])
            self.assertTrue(self.call("reply", answer)["accepted"])
            self.assertFalse(self.call("reply", answer)["accepted"])
            job.wait(timeout=3)
            with job.stdout as out:
                result = json.load(out)
            if source == "question":
                self.assertEqual(result["answer"], "B")
            else:
                self.assertEqual(result["hookSpecificOutput"]["decision"]["behavior"], decision)
            self.assertEqual(self.call("list"), [])

    def test_bad_request_does_not_hide_another(self):
        job, req = self.ask("codex")
        path = pathlib.Path(self.env["HOME"]) / ".local/state/notch-requests/bad.request"
        path.write_text(json.dumps(dict(req, choices=[None])))
        self.assertEqual([req], self.call("list"))
        self.assertFalse(self.call("reply", dict(id=req["id"]))["accepted"])
        self.assertTrue(self.call("reply", dict(id=req["id"], digest=req["digest"], answer="deny"))["accepted"])
        job.wait(timeout=2)
        job.stdout.close()

    def test_open_code_once_only(self):
        home = pathlib.Path(self.env["HOME"])
        cli = home / ".opencode/bin/opencode"
        cli.parent.mkdir(parents=True)
        cli.write_text("""#!/usr/bin/env python3
import sys,json,os,pathlib
if sys.argv[2] == "permission.request.list":
 print(json.dumps(dict(location=dict(directory="/test"), data=[dict(id="pr_123", sessionID="s_demo",action="edit",resources=["example"])])))
else:
 pathlib.Path(os.environ["HOME"],"result").write_text(json.dumps(sys.argv))
""")
        cli.chmod(0o700)
        item = self.call("oc-list")[0]
        answer = dict(id=item["id"], digest=item["digest"], answer="allow")
        self.assertFalse(self.call("oc-reply", dict(answer, answer="always"))["accepted"])
        self.assertFalse(self.call("oc-reply", dict(answer, digest="invalid"))["accepted"])
        self.assertTrue(self.call("oc-reply", answer)["accepted"])
        argv = json.loads((home / "result").read_text())
        self.assertIn("requestID=pr_123", argv)
        self.assertIn("sessionID=s_demo", argv)
        self.assertEqual(json.loads(argv[-1]), dict(decision="once"))

    def test_expiry_returns_control(self):
        result = subprocess.run([PROGRAM, "codex", "--timeout", "1"], env=self.env, input=json.dumps(
            dict(hook_event_name="PermissionRequest", tool_name="Bash", session_id="demo", tool_input={"command": "pwd"})),
            text=True, capture_output=True, timeout=4, check=True)
        self.assertEqual(result.stdout, "")
        self.assertEqual(self.call("list"), [])


if __name__ == "__main__":
    unittest.main()
