"""Pruning prompts for new Smartnodes: no privileges, binaries, or network required."""
import subprocess
import unittest
from pathlib import Path

INSTALLER = Path(__file__).resolve().parents[1] / "install.sh"


class NewNodePruningPromptTests(unittest.TestCase):
    def run_case(self, user_input, minimum="256", version="4.0.1.6", expect=""):
        script = f"""
source {str(INSTALLER)!r}
CURRENT_LINK=/does-not-matter
DAEMON=yerbasd
info() {{ :; }}
warn() {{ :; }}
prompt_yes_no() {{
    local answer
    IFS= read -r answer || return 1
    [[ "$answer" == y ]]
}}
node_core_version() {{ printf '%s\\n' {version!r}; }}
core_prune_minimum_mib() {{ printf '%s\\n' {minimum!r}; }}
readlink() {{ printf '/bin/true\\n'; }}
prompt_new_smartnode_pruning testnode
printf 'RESULT=%s\\n' "$NEW_NODE_PRUNE_TARGET"
"""
        result = subprocess.run(["bash", "-c", script], input=user_input, text=True,
                                capture_output=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("RESULT=" + expect + "\n", result.stdout)

    def test_default_is_archival(self):
        self.run_case("n\n")

    def test_enabled_default_256(self):
        self.run_case("y\n\n", expect="256")

    def test_custom_target(self):
        self.run_case("y\n1024\n", expect="1024")

    def test_below_core_minimum_reprompts(self):
        self.run_case("y\n256\n1024\n", minimum="945", expect="1024")

    def test_4017_can_enable_default_pruning(self):
        self.run_case("y\n\n", version="4.0.1.7", expect="256")

    def test_4018_can_enable_pruning(self):
        self.run_case("y\n512\n", version="4.0.1.8", expect="512")

    def test_core_4017_enables_default_pruning(self):
        self.run_case("y\\n\\n", version="4.0.1.7", expect="256")

    def test_core_4018_enables_default_pruning(self):
        self.run_case("y\\n\\n", version="4.0.1.8", expect="256")

    def test_older_core_does_not_enable_pruning(self):
        self.run_case("y\n", version="4.0.1.4")

    def test_cancel_leaves_archival(self):
        self.run_case("y\nq\n")


if __name__ == "__main__":
    unittest.main()
