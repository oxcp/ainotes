import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


SOURCE = Path(__file__).resolve().parents[1] / "module-06" / "quick-prepare.sh"
SUBNET = "/subscriptions/sub-test/resourceGroups/rg-agenthost-workshop/providers/Microsoft.Network/virtualNetworks/sboxvnet-abc123/subnets/aca-subnet"
MOCK = r"""
import json, os, sys
from pathlib import Path
tool = sys.argv[1]
args = sys.argv[2:]
root = Path(os.environ["FIXTURE"])
with (root / "calls").open("a") as log:
    log.write(json.dumps([tool] + args) + "\n")
scenario = os.environ.get("SCENARIO", "")
def emit(value):
    print(json.dumps(value))
if tool == "aca":
    if "--help" in args:
        print("--vnet-subnet-id")
    elif args[:3] == ["sandboxgroup", "network", "create"]:
        (root / "connected").touch()
    elif args[:2] == ["sandboxgroup", "get"]:
        connections = []
        if scenario in ("conflict", "connected-reuse") or (root / "connected").exists():
            connections = [{"name": "bloblink", "properties": {
                "subnetId": "wrong" if scenario == "conflict" else os.environ["SUBNET"],
                "provisioningState": "Failed" if scenario == "network-failure" else "Succeeded"}}]
        emit({"vnetConnections": connections})
    else:
        sys.exit(99)
elif args[:2] == ["account", "show"]:
    print("sub-test")
elif args[:2] == ["group", "list"]:
    emit([{"name": "rg-agenthost-workshop", "tags": {"deploymentSN": "abc123"}}])
elif args[:3] == ["network", "vnet", "show"]:
    if scenario == "missing-vnet":
        sys.exit(9)
    emit({"name": "sboxvnet-abc123", "id": os.environ["SUBNET"].rsplit("/subnets/", 1)[0], "location": "westus3"})
elif args[:4] == ["network", "vnet", "subnet", "show"]:
    if scenario == "missing-subnet":
        sys.exit(9)
    emit({"name": "aca-subnet", "addressPrefix": "10.40.34.0/23" if scenario == "prefix-conflict" else "10.40.32.0/23",
          "delegations": [{"serviceName": "wrong" if scenario == "subnet-conflict" else "Microsoft.App/environments"}]
          if scenario != "undelegated" else []})
else:
    sys.exit(99)
"""


class PreparationTests(unittest.TestCase):
    def run_prepare(self, scenario="", arguments=(), prefix="", fail_stage=""):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for module, scripts in {
                "module-01": ["setup.sh"],
                "module-04": ["sandbox-deploy.sh"],
            }.items():
                (root / module).mkdir()
                for name in scripts:
                    (root / module / name).write_text(
                        "#!/usr/bin/env bash\n"
                        f'[[ "$PWD" == "$(cd "$FIXTURE/{module}" && pwd)" ]] || exit 90\n'
                        '[[ "$DEPLOYMENT_SN" == abc123 ]] || exit 91\n'
                        f'echo "{module}/{name}" >> "$FIXTURE/stages"\n'
                        f'[[ "$FAIL_STAGE" != "{name}" ]] || exit 9\n',
                        newline="\n",
                    )
            (root / "module-06").mkdir()
            script = root / "module-06" / "prepare.sh"
            shutil.copyfile(SOURCE, script)
            (root / "bin").mkdir()
            (root / "mock.py").write_text(MOCK, newline="\n")
            for tool in ("az", "aca"):
                mock = root / "bin" / tool
                mock.write_text(
                    '#!/usr/bin/env bash\n'
                    f'exec "$MOCK_PYTHON" "$FIXTURE/mock.py" {tool} "$@"\n',
                    newline="\n",
                )
                mock.chmod(0o700)
            for tool in ("kubectl", "sed"):
                mock = root / "bin" / tool
                mock.write_text("#!/usr/bin/env bash\nexit 0\n", newline="\n")
                mock.chmod(0o700)
            env = dict(os.environ, PATH=str(root / "bin") + os.pathsep + os.environ["PATH"],
                       FIXTURE=root.as_posix(), MOCK_PYTHON=Path(sys.executable).as_posix(),
                       SUBNET=SUBNET, SCENARIO=scenario,
                       ACA_SUBNET_PREFIX=prefix, FAIL_STAGE=fail_stage,
                       MSYS_NO_PATHCONV="1")
            for key in ("RESOURCE_GROUP", "LOCATION", "DEPLOYMENT_SN", "SUBSCRIPTION_ID",
                        "CUSTOMER_VNET_CONNECTION_NAME", "VNET_NAME"):
                env.pop(key, None)
            result = subprocess.run(
                [env.get("BASH_EXECUTABLE", "bash"), script.as_posix(), *arguments],
                cwd=root / "bin", env=env, capture_output=True, text=True, timeout=30,
            )
            stages = (root / "stages").read_text().splitlines() if (root / "stages").exists() else []
            calls = [json.loads(line) for line in (root / "calls").read_text().splitlines()] if (root / "calls").exists() else []
            return result, stages, calls

    def test_all_stages_and_connection_scope(self):
        result, stages, calls = self.run_prepare()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(stages, ["module-01/setup.sh", "module-04/sandbox-deploy.sh"])
        for step in range(1, 4):
            self.assertIn(f"==> [{step}/3]", result.stdout)
        self.assertIn("[2/3] Deploying the Module-04 SandboxGroup", result.stdout)
        create = next(call for call in calls if call[:4] == ["aca", "sandboxgroup", "network", "create"] and "--help" not in call)
        for value in ("sub-test", "rg-agenthost-workshop", "westus3", SUBNET, "sandbox-group-agenthost-abc123"):
            self.assertIn(value, create)
        self.assertFalse(any(call[:5] == ["az", "network", "vnet", "subnet", "create"] for call in calls))
        self.assertFalse(any(call[:2] == ["az", "aks"] for call in calls))
        subnet = next(call for call in calls if call[:5] == ["az", "network", "vnet", "subnet", "show"])
        self.assertIn("rg-agenthost-workshop", subnet)
        self.assertIn("sboxvnet-abc123", subnet)
        vnet = next(call for call in calls if call[:4] == ["az", "network", "vnet", "show"])
        self.assertIn("sboxvnet-abc123", vnet)
        self.assertLess(calls.index(subnet), calls.index(create))
        self.assertFalse(any(call[:5] == ["az", "network", "vnet", "subnet", "update"] for call in calls))

    def test_skip_network_is_rejected_before_any_deployment(self):
        result, stages, calls = self.run_prepare(arguments=("--skip-network",), prefix="")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Unknown option: --skip-network", result.stderr)
        self.assertEqual(stages, [])
        self.assertEqual(calls, [])

    def test_help(self):
        result, stages, calls = self.run_prepare(arguments=("--help",), prefix="")
        self.assertEqual(result.returncode, 0)
        self.assertIn("connection to aca-subnet is mandatory", result.stdout)
        self.assertEqual(stages, [])
        self.assertEqual(calls, [])

    def test_mismatched_prefix_does_not_change_the_shared_subnet(self):
        for prefix in ("10.40.32.7/23", "10.224.2.0/24", "999.1.2.0/24"):
            result, stages, _ = self.run_prepare(prefix=prefix)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(len(stages), 2)
            self.assertIn("refusing to overwrite", result.stderr)

    def test_failed_stage_stops_following_stages(self):
        for count, script in enumerate(("setup.sh", "sandbox-deploy.sh"), 1):
            with self.subTest(script=script):
                result, stages, calls = self.run_prepare(fail_stage=script)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(len(stages), count)
                self.assertFalse(any(call[:4] == ["aca", "sandboxgroup", "network", "create"] and "--help" not in call for call in calls))

    def test_existing_delegated_subnet_is_not_modified(self):
        result, _, calls = self.run_prepare(scenario="reuse")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(any(call[:5] == ["az", "network", "vnet", "subnet", "create"] for call in calls))
        self.assertFalse(any(call[:5] == ["az", "network", "vnet", "subnet", "update"] for call in calls))

    def test_existing_undelegated_subnet_requires_module01(self):
        result, _, calls = self.run_prepare(scenario="undelegated")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("redeploy Module-01", result.stderr)
        self.assertFalse(any(call[:5] == ["az", "network", "vnet", "subnet", "create"] for call in calls))
        self.assertFalse(any(call[:5] == ["az", "network", "vnet", "subnet", "update"] for call in calls))
        self.assertFalse(any(call[:4] == ["aca", "sandboxgroup", "network", "create"]
                             and "--help" not in call for call in calls))

    def test_subnet_configuration_conflict_blocks_connection_creation(self):
        for scenario in ("subnet-conflict", "prefix-conflict"):
            with self.subTest(scenario=scenario):
                result, _, calls = self.run_prepare(scenario=scenario, prefix="10.40.32.0/23")
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(any(call[:4] == ["aca", "sandboxgroup", "network", "create"]
                                     and "--help" not in call for call in calls))
                if scenario in ("subnet-conflict", "prefix-conflict"):
                    self.assertFalse(any(call[:5] == ["az", "network", "vnet", "subnet", "update"]
                                         for call in calls))

    def test_existing_matching_connection_is_not_recreated(self):
        result, _, calls = self.run_prepare(scenario="connected-reuse")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(any(call[:4] == ["aca", "sandboxgroup", "network", "create"] and "--help" not in call for call in calls))

    def test_missing_network_conflict_and_network_failure_are_explicit(self):
        for scenario in ("missing-vnet", "missing-subnet", "conflict", "network-failure", "subnet-conflict"):
            result, _, calls = self.run_prepare(scenario=scenario)
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn("Preparation complete", result.stdout)
            if scenario == "conflict":
                self.assertFalse(any(call[:5] == ["az", "network", "vnet", "subnet", "create"] for call in calls))


if __name__ == "__main__":
    unittest.main()
