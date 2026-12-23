"""The mutation runner must come back from a hung test run, orphaned grandchild included (Windows)."""

import os
import pathlib
import subprocess
import sys
import tempfile
import time
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, str(pathlib.Path(__file__).parent))
import mutate  # noqa: E402


@unittest.skipUnless(sys.platform == "win32", "the job object is the Windows path")
class RunSuite(unittest.TestCase):
    def setUp(self):
        self.tmp = pathlib.Path(tempfile.mkdtemp())

    def script(self, name, body):
        path = self.tmp / name
        path.write_text(body, encoding='utf-8')
        return str(path)

    def test_a_hung_run_ends_with_its_orphaned_grandchild(self):
        pid_file = self.tmp / "child.pid"
        child = self.script(
            "child.py",
            "import os,time,pathlib\npathlib.Path(r'%s').write_text(str(os.getpid()))\ntime.sleep(60)\n" % pid_file,
        )
        # The middle shell exits at once, so the grandchild has no parent left to walk down from.
        bat = self.script(
            "hang.bat",
            '@echo off\ncmd /c start /b "" "%s" "%s"\n"%s" -c "import time; time.sleep(60)"\n'
            % (sys.executable, child, sys.executable),
        )
        started = time.time()
        code, _, _ = mutate.run_suite(bat, 6)
        self.assertEqual(code, 124)
        self.assertLess(time.time() - started, 30)
        pid = pid_file.read_text(encoding='utf-8').strip()
        listed = subprocess.run(["tasklist", "/FI", "PID eq %s" % pid, "/NH"], capture_output=True, text=True, encoding='utf-8', errors='replace', timeout=30).stdout
        self.assertNotIn(pid, listed)

    def test_a_finished_run_keeps_its_exit_code_and_output(self):
        bat = self.script("done.bat", "@echo off\necho Some tests failed.\nexit /b 1\n")
        code, text, _ = mutate.run_suite(bat, 30)
        self.assertEqual(code, 1)
        self.assertIn("Some tests failed", text)


if __name__ == "__main__":
    unittest.main()
