"""Regression tests for migration of installer-generated pruning pins."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]

class LegacyMigrationTests(unittest.TestCase):
    def run_case(self, body):
        with tempfile.TemporaryDirectory() as td:
            script = r'''
source "$REPO/install.sh"
LOG_FILE="$TEST_DIR/log"
SYSTEMD_INSTANCE_DIR="$TEST_DIR/systemd"
RELEASE_TAG=v4.0.1.7
EXISTING_USERS=(mrx ip1)
fixture_release=/opt/yerbas/releases/v4.0.1.6-d793955-prune-trial
fixture_override="$SYSTEMD_INSTANCE_DIR/yerbasd@mrx.service.d/override.conf"
mkdir -p "$(dirname "$fixture_override")"
printf '[Service]\nWorkingDirectory=%s\nExecStart=\nExecStart=%s/yerbasd -daemon -datadir=/home/mrx/.yerbascore\nExecStop=\nExecStop=%s/yerbas-cli -datadir=/home/mrx/.yerbascore stop\n' "$fixture_release" "$fixture_release" "$fixture_release" > "$fixture_override"
cp "$fixture_override" "$TEST_DIR/original"
stat() { if [[ "$1" == -c && "$2" == %u ]]; then echo 0; else command stat "$@"; fi; }
systemctl() {
    case "$1" in
        daemon-reload) return 0 ;;
        show)
            if [[ "$2" == yerbasd@mrx.service && -f "$fixture_override" ]]; then
                printf '{ path=%s/yerbasd ; }\n' "$fixture_release"
            else
                printf '{ path=/opt/yerbas/current/yerbasd ; }\n'
            fi ;;
        *) return 1 ;;
    esac
}
'''
            result = subprocess.run(
                ["bash", "-c", script + body], cwd=ROOT,
                env={**os.environ, "REPO": str(ROOT), "TEST_DIR": td},
                capture_output=True, text=True, timeout=15)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_migration_backup_restore_and_idempotence(self):
        self.run_case(r'''
legacy_migration_needed
verify_shared_release_service_paths mrx ip1
migrate_legacy_pins mrx ip1
[[ ! -e "$fixture_override" ]]
cmp "$TEST_DIR/original" "${MIGRATION_BACKUPS[0]}"
! legacy_migration_needed
migrate_legacy_pins mrx ip1
[[ "${#MIGRATION_FILES[@]}" == 1 ]]
restore_legacy_pins
cmp "$fixture_override" "$TEST_DIR/original"
''')

    def test_production_pruning_trial_override(self):
        self.run_case(r'''
mv "$fixture_override" "$(dirname "$fixture_override")/90-pruning-trial.conf"
fixture_override="$(dirname "$fixture_override")/90-pruning-trial.conf"
printf 'TimeoutStartSec=infinity\nTimeoutStopSec=900\nRestart=no\n' >> "$fixture_override"
cp "$fixture_override" "$TEST_DIR/original"
legacy_migration_needed
verify_shared_release_service_paths mrx ip1
migrate_legacy_pins mrx ip1
[[ ! -e "$fixture_override" ]]
cmp "$TEST_DIR/original" "${MIGRATION_BACKUPS[0]}"
! legacy_migration_needed
restore_legacy_pins
cmp "$fixture_override" "$TEST_DIR/original"
''')

    def test_trial_with_unrelated_settings_refused(self):
        self.run_case(r'''
mv "$fixture_override" "$(dirname "$fixture_override")/90-pruning-trial.conf"
fixture_override="$(dirname "$fixture_override")/90-pruning-trial.conf"
printf 'TimeoutStartSec=infinity\nTimeoutStopSec=900\nRestart=no\nEnvironment=EXAMPLE=1\n' >> "$fixture_override"
! verify_shared_release_service_paths mrx ip1
! migrate_legacy_pins mrx ip1
grep -q EXAMPLE "$fixture_override"
''')

    def test_custom_override_refused(self):
        self.run_case(r'''
printf 'Environment=EXAMPLE=1\n' >> "$fixture_override"
! verify_shared_release_service_paths mrx ip1
! migrate_legacy_pins mrx ip1
grep -q EXAMPLE "$fixture_override"
''')

    def test_old_target_refused(self):
        self.run_case(r'''
RELEASE_TAG=v4.0.1.6
! legacy_migration_needed
! verify_shared_release_service_paths mrx ip1
cmp "$fixture_override" "$TEST_DIR/original"
''')

    def test_current_wallet_can_select_migration(self):
        self.run_case(r'''
INSTALLED_RELEASE=v4.0.1.7
maintenance_menu <<< '2'
[[ "$RUN_WALLET_UPDATE" == 1 ]]
''')

if __name__ == "__main__":
    unittest.main()
