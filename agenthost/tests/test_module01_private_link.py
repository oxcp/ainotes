import os
from pathlib import Path
import subprocess
import tempfile
import unittest


WORKSHOP = Path(__file__).resolve().parents[1]
SCRIPT = WORKSHOP / "module-01" / "deploy-storage-private-link.sh"
BUILD_SCRIPT = WORKSHOP / "module-03" / "build-container-image.sh"
MOCK_AZ = """#!/usr/bin/env bash
set -euo pipefail
printf '%s\\t' "$@" >> "$MOCK_LOG"
printf '\\n' >> "$MOCK_LOG"
case "$*" in
  "group show "*)
    printf '%s\\n' "${MOCK_SN-abc123}"
    ;;
  "network vnet show "*)
    if [ "${MOCK_NO_VNET:-0}" = "1" ]; then
      echo "ERROR: shared VNet not found" >&2
      exit 1
    fi
    if [[ "$*" == *"--query location"* ]]; then
      echo westus3
    else
      echo "/subscriptions/test/resourceGroups/workshop/providers/Microsoft.Network/virtualNetworks/${VNET_NAME:-sboxvnet-${MOCK_SN-abc123}}"
    fi
    ;;
  "network vnet subnet show "*)
    echo "/subscriptions/test/resourceGroups/workshop/providers/Microsoft.Network/virtualNetworks/${VNET_NAME:-sboxvnet-${MOCK_SN-abc123}}/subnets/private-link-subnet"
    ;;
  "deployment group create "*)
    while [ "$1" != "--template-file" ]; do
      shift
    done
    test -f "$2"
    ;;
  "acr build "*)
    test -d "${!#}"
    ;;
  *)
    echo "Unexpected mock command: $*" >&2
    exit 1
    ;;
esac
"""


class SharedInfrastructureScriptTests(unittest.TestCase):
    def run_script(self, script=SCRIPT, arguments=(), **overrides):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            az = root / "az"
            az.write_text(MOCK_AZ, newline="\n")
            az.chmod(0o700)
            log = root / "calls"
            env = os.environ.copy()
            for name in (
                "VNET_NAME", "RESOURCE_GROUP", "STORAGE_ACCOUNT", "IMAGE_TAG",
                "PRIVATE_ENDPOINT_SUBNET_NAME", "MOCK_NO_VNET", "MOCK_SN",
            ):
                env.pop(name, None)
            env.update(
                PATH=f"{root}{os.pathsep}{env['PATH']}",
                MOCK_LOG=log.as_posix(),
                **overrides,
            )
            result = subprocess.run(
                [env.get("BASH_EXECUTABLE", "bash"), script.as_posix(), *arguments],
                cwd=root, env=env, input="", text=True, capture_output=True, timeout=20,
            )
            calls = [
                line.rstrip("\t").split("\t") for line in log.read_text().splitlines()
            ] if log.exists() else []
            return result, calls

    def test_private_link_reuses_module01_network_without_aks_or_subnet_creation(self):
        result, calls = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        deployment = next(call for call in calls if call[:3] == ["deployment", "group", "create"])
        self.assertIn("storageAccountName=stcagenthostabc123", deployment)
        self.assertTrue(any(value.endswith("/subnets/private-link-subnet") for value in deployment))
        template = deployment[deployment.index("--template-file") + 1]
        self.assertTrue(template.startswith("/") or Path(template).is_absolute())
        self.assertTrue(template.endswith("/module-01/storage-private-link.bicep"))
        self.assertFalse(any(call[0] == "aks" or call[:4] == ["network", "vnet", "subnet", "create"] for call in calls))
        self.assertTrue(all("sboxvnet-abc123" in call for call in calls if call[:2] == ["network", "vnet"]))

    def test_private_link_network_name_tracks_suffix_and_preserves_override(self):
        for overrides, expected in (
            ({"MOCK_SN": "def456"}, "sboxvnet-def456"),
            ({"VNET_NAME": "existing-workshop-vnet"}, "existing-workshop-vnet"),
        ):
            with self.subTest(expected=expected):
                result, calls = self.run_script(**overrides)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertTrue(all(expected in call for call in calls if call[:2] == ["network", "vnet"]))

    def test_missing_shared_network_stops_before_deployment(self):
        result, calls = self.run_script(MOCK_NO_VNET="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("shared VNet not found", result.stderr)
        self.assertFalse(any("create" in call for call in calls))

    def test_missing_deployment_tag_stops_before_network_or_build(self):
        for script in (SCRIPT, BUILD_SCRIPT):
            for suffix in ("", "null", "None"):
                with self.subTest(script=script.name, suffix=suffix):
                    result, calls = self.run_script(script, MOCK_SN=suffix)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn("Deploy Module 1 first", result.stderr)
                    self.assertEqual(len(calls), 1)

    def test_image_build_is_independent_of_aks_and_uses_requested_tag(self):
        result, calls = self.run_script(BUILD_SCRIPT, IMAGE_TAG="workshop-test")
        self.assertEqual(result.returncode, 0, result.stderr)
        build = next(call for call in calls if call[:2] == ["acr", "build"])
        self.assertIn("acragenthostabc123", build)
        self.assertIn("agent-host:workshop-test", build)
        self.assertTrue(build[-1].endswith("/module-03/agent-src"))
        self.assertEqual(len(calls), 2)

    def test_unknown_option_fails_before_azure_calls(self):
        result, calls = self.run_script(arguments=("--invalid",))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("takes no arguments", result.stderr)
        self.assertEqual(calls, [])


if __name__ == "__main__":
    unittest.main()
