#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SETUP="$SCRIPT_DIR/../module-02-foundry-on-aks/setup.sh"
TEST_ROOT="$(mktemp -d)"
trap 'rm -f "$TEST_ROOT/az" "$TEST_ROOT/azd" "$TEST_ROOT/calls" "$TEST_ROOT/output"; rmdir "$TEST_ROOT"' EXIT

for name in \
    AZURE_SUBSCRIPTION_ID AZURE_RESOURCE_GROUP AZURE_LOCATION \
    KUBERNETES_VERSION SYSTEM_NODE_VM_SIZE SANDBOX_NODE_VM_SIZE \
    AZURE_ENV_NAME APPLY; do
    unset "$name"
done

# These mocks fail closed: no test command can reach Azure.
cat > "$TEST_ROOT/az" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "az $*" >> "$MOCK_LOG"
case "$*" in
    "account set "*|"provider register "*|"group create "*)
        ;;
    "deployment group create "*"--name foundry-aks-resources "*)
        cat <<'JSON'
{"properties":{"outputs":{
    "aksName":{"value":"aks-test"},
    "aksSubnetId":{"value":"/vnet/subnets/aks"},
    "clusterIdentityId":{"value":"/identities/cluster-test"},
    "hostingIdentityId":{"value":"/identities/hosting-test"},
    "workloadIdentityId":{"value":"/identities/workload-test"},
    "storageAccountId":{"value":"/storage/sttest"},
    "acrId":{"value":"/registries/acrtest"},
    "acrEndpoint":{"value":"acrtest.azurecr.io"}
}}}
JSON
        ;;
    "aks list "*)
        if [[ "$MOCK_SCENARIO" == rerun ]]; then
            echo '[{"name":"aks-test"}]'
        else
            echo '[]'
        fi
        ;;
    "aks create "*)
        if [[ "$MOCK_SCENARIO" == cli-failure ]]; then
            echo 'ERROR: simulated cluster creation failure' >&2
            exit 17
        fi
        ;;
    "aks nodepool list "*)
        if [[ "$MOCK_SCENARIO" == rerun ]]; then
            echo '[{"name":"system"},{"name":"sandbox"}]'
        else
            echo '[{"name":"system"}]'
        fi
        ;;
    "aks nodepool add "*)
        ;;
    "aks show "*)
        cat <<'JSON'
{"id":"/clusters/aks-test","location":"westus2","provisioningState":"Succeeded",
 "networkProfile":{"networkPlugin":"azure","networkPluginMode":"overlay","networkPolicy":"azure"},
 "oidcIssuerProfile":{"enabled":true},"securityProfile":{"workloadIdentity":{"enabled":true}},
 "aadProfile":{"enableAzureRbac":true},"identityProfile":{"kubeletidentity":{"objectId":"kubelet-principal"}}}
JSON
        ;;
    "aks nodepool show "*)
        image=202608.14.0
        runtime=KataVmIsolation
        case "$MOCK_SCENARIO" in
            old-image) image=202608.13.0 ;;
            wrong-runtime) runtime=runc ;;
        esac
        printf '{"provisioningState":"Succeeded","mode":"User","osSku":"AzureLinux","workloadRuntime":"%s","count":1,"nodeLabels":{"agents.ai.azure.com/sandbox-node":"true"},"nodeImageVersion":"AKSAzureLinux-V3katagen2-%s"}\n' "$runtime" "$image"
        ;;
    "deployment group create "*"--name foundry-aks-permissions "*)
        ;;
    *)
        echo "Unexpected az command: $*" >&2
        exit 1
        ;;
esac
MOCK

cat > "$TEST_ROOT/azd" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "azd $*" >> "$MOCK_LOG"
case "$*" in
    "env list "*)
        if [[ "$MOCK_SCENARIO" == rerun ]]; then
            echo '[{"Name":"foundry-on-aks"}]'
        else
            echo '[]'
        fi
        ;;
    "env select "*|"env new "*|"env set "*)
        ;;
    "provision --no-prompt")
        [[ "$AZD_ALPHA_ENABLE_AGENTS_BYO_AKS" == true ]]
        [[ "$AZD_ALPHA_ENABLE_FOUNDRY_ACR_REUSE" == true ]]
        if [[ "$MOCK_SCENARIO" == azd-failure ]]; then
            echo 'ERROR: simulated Foundry failure' >&2
            exit 19
        fi
        ;;
    show)
        ;;
    *)
        echo "Unexpected azd command: $*" >&2
        exit 1
        ;;
esac
MOCK
chmod +x "$TEST_ROOT/az" "$TEST_ROOT/azd"
export PATH="$TEST_ROOT:$PATH"
export MOCK_LOG="$TEST_ROOT/calls"
export MOCK_SCENARIO=new

assert_call() {
    grep -F -- "$1" "$MOCK_LOG" >/dev/null || {
        echo "Missing expected command: $1" >&2
        exit 1
    }
}

# Preview and parameter precedence.
bash "$SETUP" > "$TEST_ROOT/output"
[[ ! -e "$MOCK_LOG" ]]
AZURE_SUBSCRIPTION_ID=env-sub AZURE_RESOURCE_GROUP=env-rg AZURE_LOCATION=eastus \
    KUBERNETES_VERSION=1.37.1 SYSTEM_NODE_VM_SIZE=system-env \
    SANDBOX_NODE_VM_SIZE=sandbox-env AZURE_ENV_NAME=env-name APPLY=true \
    bash "$SETUP" --no-apply > "$TEST_ROOT/output"
for value in env-sub env-rg eastus 1.37.1 system-env sandbox-env env-name; do
    grep -F -- "$value" "$TEST_ROOT/output" >/dev/null
done
[[ ! -e "$MOCK_LOG" ]]

AZURE_SUBSCRIPTION_ID=env-sub AZURE_RESOURCE_GROUP=env-rg AZURE_LOCATION=eastus \
    KUBERNETES_VERSION=1.37.1 SYSTEM_NODE_VM_SIZE=system-env \
    SANDBOX_NODE_VM_SIZE=sandbox-env AZURE_ENV_NAME=env-name APPLY=true \
    bash "$SETUP" --no-apply \
        --subscription-id arg-sub --resource-group arg-rg --location westus3 \
        --kubernetes-version 1.38.1 --system-node-vm-size system-arg \
        --sandbox-node-vm-size sandbox-arg --environment-name arg-name > "$TEST_ROOT/output"
for value in arg-sub arg-rg westus3 1.38.1 system-arg sandbox-arg arg-name; do
    grep -F -- "$value" "$TEST_ROOT/output" >/dev/null
done
[[ ! -e "$MOCK_LOG" ]]
echo 'PASS: preview, environment values and argument precedence'

# Successful provisioning, reruns, validation failures and native failures.
for scenario in new rerun old-image wrong-runtime cli-failure azd-failure; do
    : > "$MOCK_LOG"
    export MOCK_SCENARIO="$scenario"
    status=0
    bash "$SETUP" --apply --subscription-id test-sub > "$TEST_ROOT/output" 2>&1 || status=$?
    case "$scenario" in
        new|rerun)
            [[ "$status" == 0 ]] || {
                cat "$TEST_ROOT/output" >&2
                exit 1
            }
            assert_call 'azd provision --no-prompt'
            assert_call 'azd env set STORAGE_ACCOUNT_RESOURCE_ID /storage/sttest'
            assert_call 'azd env set HOSTING_IDENTITY_RESOURCE_ID /identities/hosting-test'
            assert_call 'azd env set WORKLOAD_IDENTITY_RESOURCE_ID /identities/workload-test'
            assert_call 'azd env set AZURE_CONTAINER_REGISTRY_ENDPOINT acrtest.azurecr.io'
            if [[ "$scenario" == new ]]; then
                assert_call '--vnet-subnet-id /vnet/subnets/aks'
                assert_call '--workload-runtime KataVmIsolation --labels agents.ai.azure.com/sandbox-node=true'
                assert_call 'azd env new foundry-on-aks'
            else
                ! grep -E '^az aks (create|nodepool add) ' "$MOCK_LOG"
                assert_call 'azd env select foundry-on-aks'
            fi
            ;;
        old-image|wrong-runtime)
            [[ "$status" != 0 ]]
            grep -E 'Sandbox (node image must be|pool does not meet)' "$TEST_ROOT/output" >/dev/null
            ! grep -q '^azd ' "$MOCK_LOG"
            ;;
        cli-failure)
            [[ "$status" == 17 ]]
            ! grep -q '^azd ' "$MOCK_LOG"
            ;;
        azd-failure)
            [[ "$status" == 19 ]]
            ! grep -q '^azd show$' "$MOCK_LOG"
            ;;
    esac
    echo "PASS: $scenario"
done

export MOCK_SCENARIO=new
: > "$MOCK_LOG"
AZURE_SUBSCRIPTION_ID=env-sub APPLY=true bash "$SETUP" > "$TEST_ROOT/output"
assert_call 'az account set --subscription env-sub'
assert_call 'azd provision --no-prompt'
: > "$MOCK_LOG"
APPLY=false bash "$SETUP" --apply --subscription-id arg-sub > "$TEST_ROOT/output"
assert_call 'az account set --subscription arg-sub'
assert_call 'azd provision --no-prompt'
echo 'PASS: environment-only apply and explicit apply override'

for option in --unknown --location; do
    : > "$MOCK_LOG"
    if bash "$SETUP" "$option" > "$TEST_ROOT/output" 2>&1; then
        echo "Expected option failure: $option" >&2
        exit 1
    fi
    [[ ! -s "$MOCK_LOG" ]]
done
echo 'PASS: malformed arguments fail before Azure calls'

: > "$MOCK_LOG"
if APPLY=not-a-boolean bash "$SETUP" > "$TEST_ROOT/output" 2>&1; then
    echo 'Expected invalid APPLY to fail.' >&2
    exit 1
fi
[[ ! -s "$MOCK_LOG" ]]
APPLY=not-a-boolean bash "$SETUP" --no-apply > "$TEST_ROOT/output"
[[ ! -s "$MOCK_LOG" ]]
echo 'PASS: invalid APPLY is rejected unless explicitly overridden'
