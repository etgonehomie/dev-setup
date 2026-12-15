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
trap cleanup_temp_catalog EXIT
category_order() { printf 'core\ninstalled\ndev\n'; }
category_label() {
  case "$1" in
    core) echo 'Core CLI' ;;
    installed) echo 'Installed Tools' ;;
    dev) echo 'Developer Tools' ;;
  esac
}
category_items() {
  case "$1" in
    core) echo 'git curl' ;;
    installed) echo 'already' ;;
    dev) echo 'git docker' ;;
  esac
}
package_installed() {
  if [[ "${WIZARD_TEST_SLOW:-}" == true && "$1" == docker ]]; then sleep 1; fi
  [[ "$1" == already ]]
}
package_kind() { echo formula; }
package_desc() { echo "description for $1"; }
confirm() { return 0; }
save_profile() { :; }
run_wizard
printf '\nRESULT=%s|%s\n' "${SELECTED_GROUPS[*]}" "${SELECTED_PACKAGE_IDS[*]}"
"""


@unittest.skipUnless(shutil.which("fzf"), "fzf is not installed")
class WizardTerminalTests(unittest.TestCase):
    def run_wizard(self, steps, result, slow=False, exit_code=0):
        pid, fd = pty.fork()
        if pid == 0:
            os.environ["TERM"] = "xterm-256color"
            if slow:
                os.environ["WIZARD_TEST_SLOW"] = "true"
            os.execvp("bash", ["bash", "-c", SCRIPT])

        fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 35, 120, 0, 0))
        initial_lflag = termios.tcgetattr(fd)[3]
        output = b""
        transcript = b""

        def wait_for(text, timeout=8):
            nonlocal output, transcript
            deadline = time.monotonic() + timeout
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
                    transcript += chunk
            output = b""

        try:
            for step in steps:
                screen, keys = step[:2]
                wait_for(screen, step[2] if len(step) == 3 else 8)
                os.write(fd, keys)
            wait_for(result)
            self.assertNotIn(b"^[[D", transcript)
            self.assertNotIn(b"^[[C", transcript)
            _, status = os.waitpid(pid, 0)
            pid = 0
            self.assertEqual(os.waitstatus_to_exitcode(status), exit_code)
            self.assertEqual(
                termios.tcgetattr(fd)[3] & (termios.ECHO | termios.ICANON),
                initial_lflag & (termios.ECHO | termios.ICANON),
            )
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

    def test_select_all_shortcuts(self):
        self.run_wizard(
            [(b"[1/3]", b"a\x1b[C"), (b"[3/3]", b"\x01\x1b[C")],
            b"RESULT=core dev|git curl docker",
        )

    def test_navigation_feedback_and_no_echo_while_loading(self):
        self.run_wizard(
            [
                (b"[1/3]", b"\x1b[C"),
                (b"Loading category Developer Tools...", b"\x1b[D", 0.8),
                (b"[1/3]", b"a\x1b[C"),
                (b"[3/3]", b"\x1b[C"),
            ],
            b"RESULT=core|git curl",
            slow=True,
        )

    def test_terminal_restored_when_cancelled(self):
        self.run_wizard(
            [(b"[1/3]", b"\x1b")],
            b"Wizard cancelled.",
            exit_code=1,
        )


if __name__ == "__main__":
    unittest.main()
