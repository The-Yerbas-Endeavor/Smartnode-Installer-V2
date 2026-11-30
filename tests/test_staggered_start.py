"""Unprivileged tests for the shared systemd Smartnode startup gate."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
GATE = ROOT / "bin" / "yerbas-start-gate"
TEMPLATE = (ROOT / "systemd" / "yerbasd@.service").read_text()
INSTALLER = (ROOT / "install.sh").read_text()


class StartupGateTests(unittest.TestCase):
    def test_syntax_and_unit_wiring(self):
        check = subprocess.run(["bash", "-n", str(GATE)], capture_output=True, text=True)
        self.assertEqual(check.returncode, 0, check.stderr)
        self.assertIn("ExecStartPre=+/usr/local/sbin/yerbas-start-gate %i", TEMPLATE)
        self.assertIn("EnvironmentFile=-/etc/default/yerbas-startup", TEMPLATE)
        self.assertIn("TimeoutStartSec=1500", TEMPLATE)
        self.assertIn("install -m 0755", INSTALLER)
        self.assertIn('install_service_template', INSTALLER)
        menu = INSTALLER.split("maintenance_menu() {", 1)[1].split("\n}", 1)[0]
        self.assertIn('echo "  9) Exit (no changes)"', menu)
        self.assertIn('read -r -p "Selection [9]: "', menu)
        self.assertNotIn("Select staged Core release", menu)
        self.assertNotIn("Install staggered reboot startup", menu)
        self.assertNotIn("RUN_STARTUP_UPDATE", INSTALLER)
        main = INSTALLER.split("main() {", 1)[1]
        self.assertIn('if (( EXISTING_INSTALL == 1 )); then\n        install_service_template', main)
        self.assertLess(main.index('install_service_template'),
                        main.index('maintenance_menu'))

    def test_first_admission_and_second_admission_share_timestamp(self):
        with tempfile.TemporaryDirectory() as td:
            env = dict(os.environ,
                       YERBAS_START_STATE_DIR=td,
                       YERBAS_START_INTERVAL_SEC="1",
                       YERBAS_START_MIN_AVAILABLE_MIB="0",
                       YERBAS_START_MEMORY_WAIT_SEC="0")
            first = subprocess.run(["bash", str(GATE), "alpha"], env=env,
                                   capture_output=True, text=True, timeout=10)
            self.assertEqual(first.returncode, 0, first.stderr)
            self.assertIn("admitted alpha", first.stdout)
            second = subprocess.run(["bash", str(GATE), "beta"], env=env,
                                    capture_output=True, text=True, timeout=10)
            self.assertEqual(second.returncode, 0, second.stderr)
            self.assertIn("admitted beta", second.stdout)
            self.assertTrue((Path(td) / "last-admitted").is_file())

    def test_standalone_installer_embeds_identical_gate(self):
        # Running a downloaded install.sh without its bin/ siblings must not
        # cause missing-startup-gate errors on existing installations.
        marker = "cat >/usr/local/sbin/yerbas-start-gate <<'YERBAS_START_GATE_SCRIPT'\\n"
        self.assertIn(marker, INSTALLER)
        embedded = INSTALLER.split(marker, 1)[1].split(
            "\\nYERBAS_START_GATE_SCRIPT\\n", 1)[0] + "\\n"
        self.assertEqual(embedded, GATE.read_text())
        self.assertNotIn('die "Missing required Yerbas startup gate script."', INSTALLER)
        with tempfile.TemporaryDirectory() as td:
            path = Path(td) / "embedded-gate"
            path.write_text(embedded)
            result = subprocess.run(["bash", "-n", str(path)],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_invalid_configuration_rejected_without_state(self):
        with tempfile.TemporaryDirectory() as td:
            env = dict(os.environ,
                       YERBAS_START_STATE_DIR=td,
                       YERBAS_START_INTERVAL_SEC="-7")
            result = subprocess.run(["bash", str(GATE), "alpha"], env=env,
                                    capture_output=True, text=True, timeout=10)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse((Path(td) / "last-admitted").exists())


if __name__ == "__main__":
    unittest.main()
