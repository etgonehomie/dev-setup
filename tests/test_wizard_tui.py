#!/usr/bin/env python3
"""Exercise the real fzf wizard through a pseudo-terminal."""

import errno
import fcntl
import os
import pty
import select
import shutil
import signal
import struct
import termios
import time
import unittest


SCRIPT = r"""
export DEV_SETUP_SOURCE_ONLY=true
source main.sh
category_order() { printf 'core\ninstalled\ndev\n'; }
category_label() { echo "$1"; }
category_items() {
  case "$1" in
    core) echo 'git curl' ;;
    installed) echo 'already' ;;
    dev) echo 'git docker' ;;
  esac
}
package_installed() { [[ "$1" == already ]]; }
package_kind() { echo formula; }
package_desc() { echo "description for $1"; }
confirm() { return 0; }
save_profile() { :; }
run_wizard
printf '\nRESULT=%s|%s\n' "${SELECTED_GROUPS[*]}" "${SELECTED_PACKAGE_IDS[*]}"
"""


@unittest.skipUnless(shutil.which("fzf"), "fzf is not installed")
class WizardTerminalTests(unittest.TestCase):
    def run_wizard(self, steps, result):
        pid, fd = pty.fork()
        if pid == 0:
            os.environ["TERM"] = "xterm-256color"
            os.execvp("bash", ["bash", "-c", SCRIPT])

        fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 35, 120, 0, 0))
        output = b""

        def wait_for(text):
            nonlocal output
            deadline = time.monotonic() + 8
            while text not in output:
                if time.monotonic() >= deadline:
                    self.fail(f"Timed out waiting for {text!r}; terminal output: {output[-2000:]!r}")
                readable, _, _ = select.select([fd], [], [], 0.2)
                if readable:
                    try:
                        chunk = os.read(fd, 65536)
                    except OSError as exc:
                        if exc.errno == errno.EIO:
                            self.fail(f"Wizard exited early: {output[-2000:]!r}")
                        raise
                    output += chunk
            output = b""

        try:
            for screen, keys in steps:
                wait_for(screen)
                os.write(fd, keys)
            wait_for(result)
            _, status = os.waitpid(pid, 0)
            pid = 0
            self.assertEqual(os.waitstatus_to_exitcode(status), 0)
        finally:
            if pid:
                os.kill(pid, signal.SIGKILL)
                os.waitpid(pid, 0)
            os.close(fd)

    def test_keys_and_backtracking(self):
        self.run_wizard(
            [
                (b"[1/3]", b"x\x1b[B\r\x1b[C"),
                (b"[3/3]", b"  \x01\x1b[D"),
                (b"[1/3]", b"x\x1b[C"),
                (b"[3/3]", b"\x1b[C"),
            ],
            b"RESULT=core dev|curl git docker",
        )

    def test_next_without_selection_does_not_select_focused_item(self):
        self.run_wizard(
            [(b"[1/3]", b"\x1b[C"), (b"[3/3]", b"\x1b[C")],
            b"No packages selected.",
        )


if __name__ == "__main__":
    unittest.main()
