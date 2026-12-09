#!/usr/bin/env bash
# quick-prepare.sh -- Prepare shared infrastructure for Module 6.
#
#   1. Run Module-01 setup.sh (shared VNet, ACA delegation, Blob Private Link/DNS)
#   2. Run Module-04 sandbox-deploy.sh (creates the SandboxGroup, not its guests)
#   3. Verify the shared aca-subnet delegation and connect the SandboxGroup
#
# Usage: bash quick-prepare.sh
# Env overrides: RESOURCE_GROUP, LOCATION, DEPLOYMENT_SN, SUBSCRIPTION_ID,
#                VNET_NAME, ACA_SUBNET_PREFIX, CUSTOMER_VNET_CONNECTION_NAME.
# ACA_SUBNET_PREFIX only checks the existing prefix; it never creates a subnet.
# Existing Module-01/04 environment overrides also pass through unchanged.
# Prerequisites: Azure login, az/Bicep, jq, openssl, coreutils and aca.
# No Module-03 image build, AKS or kubectl is required.
# Creates billable resources; failures stop later steps.

set +x
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
workshop="$(cd -- "$root/.." && pwd)"
fail() {
  printf 'ERROR [prepare]: %s\n' "$*" >&2
  exit 1
}

# -- Options and environment defaults ----------------------------------------
(($# <= 1)) || fail "Only --help is supported"
case "${1:-}" in
  "") ;;
  --help)
    printf '%s\n' \
      'Usage: bash quick-prepare.sh [--help]' \
      'Runs Module-01 setup + Blob Private Link and Module-04 SandboxGroup deployment.' \
      'Three steps: shared infrastructure, SandboxGroup deployment, VNet connection.' \
      'Step 3 verifies the Module-01 sboxvnet-<SN>/aca-subnet delegation and connects the SandboxGroup.' \
      'ACA_SUBNET_PREFIX optionally checks the existing prefix (default infrastructure: 10.40.32.0/23); no subnet is created here.' \
      'The SandboxGroup connection to aca-subnet is mandatory and must reach Succeeded.' \
      'This provisions billable resources, but does not build the Module-03 image, deploy AKS or update kubeconfig.' \
      'No automatic rollback, guest creation or Module-06 application deployment.'
    exit 0
    ;;
  *) fail "Unknown option: $1 (use --help)" ;;
esac

export RESOURCE_GROUP="${RESOURCE_GROUP:-rg-agenthost-workshop}"
export LOCATION="${LOCATION:-westus3}"
prefix="${ACA_SUBNET_PREFIX:-}"
connection="${CUSTOMER_VNET_CONNECTION_NAME:-bloblink}"
[[ "$RESOURCE_GROUP" =~ ^[A-Za-z0-9_.()-]+$ && "$RESOURCE_GROUP" != *. ]] || fail "Invalid RESOURCE_GROUP"
for tool in bash az jq openssl tr aca sleep; do
  command -v "$tool" >/dev/null || fail "Required tool missing: $tool"
done
[[ "$connection" =~ ^[A-Za-z0-9][A-Za-z0-9-]{0,31}$ ]] || fail "Invalid CUSTOMER_VNET_CONNECTION_NAME"
help="$(aca sandboxgroup network create --help)" || fail "Cannot check ACA networking capabilities"
[[ "$help" == *--vnet-subnet-id* ]] || fail "Upgrade aca: SandboxGroup VNet connections are required"
for script in module-01/setup.sh module-04/sandbox-deploy.sh; do
  bash -n "$workshop/$script" || fail "Invalid prerequisite script: $script"
done

# -- Keep all child scripts in the same Azure subscription and deployment -----
if [[ -n "${SUBSCRIPTION_ID:-}" ]]; then
  az account set --subscription "$SUBSCRIPTION_ID"
fi
subscription="$(az account show --query id -o tsv | tr -d '\r\n')" || fail "Azure login required"
[[ -n "$subscription" && "$subscription" != null ]] || fail "Active subscription missing"
groups="$(az group list -o json)" || fail "Cannot discover existing workshop group"
existing_sn="$(jq -er --arg rg "$RESOURCE_GROUP" '
  [.[]|select((.name|ascii_downcase)==($rg|ascii_downcase))] |
  if length==0 then "" elif length==1 then
    .[0].tags.deploymentSN | strings | select(test("^[a-z0-9]{6}$"))
  else error("Ambiguous resource group") end' <<<"$groups" | tr -d '\r\n')" ||
  fail "Existing resource group must have a valid six-character deploymentSN tag"
export DEPLOYMENT_SN="${DEPLOYMENT_SN:-${existing_sn:-$(openssl rand -hex 3)}}"
[[ "$DEPLOYMENT_SN" =~ ^[a-z0-9]{6}$ ]] || fail "DEPLOYMENT_SN must have six lowercase letters/digits"
[[ -z "$existing_sn" || "$DEPLOYMENT_SN" == "$existing_sn" ]] ||
  fail "DEPLOYMENT_SN conflicts with the existing resource group"

run_stage() {
  local directory="$1" script="$2"
  (cd -- "$workshop/$directory" && bash "$script") ||
    fail "$directory/$script failed; no later stages ran. No automatic rollback."
}

# -- Run prerequisite modules from their own directories ----------------------
echo "==> [1/3] Deploying Module-01 shared infrastructure, including Blob Private Link/DNS"
run_stage module-01 setup.sh
echo "==> [2/3] Deploying the Module-04 SandboxGroup"
run_stage module-04 sandbox-deploy.sh

# -- Reuse the shared VNet and subnet provisioned by Module-01 ----------------
echo "==> [3/3] Connecting the SandboxGroup to the shared aca-subnet"
group="sandbox-group-agenthost-$DEPLOYMENT_SN"
vnet_name="${VNET_NAME:-sboxvnet-${DEPLOYMENT_SN}}"
vnet="$(az network vnet show -g "$RESOURCE_GROUP" -n "$vnet_name" -o json)" ||
  fail "Cannot read the Module-01 shared VNet"
vnet_id="$(jq -er '.id' <<<"$vnet" | tr -d '\r\n')"
[[ "$(jq -r '.location|ascii_downcase' <<<"$vnet" | tr -d '\r\n')" == "${LOCATION,,}" ]] ||
  fail "Shared VNet and SandboxGroup must be in the same region"
subnet_id="$vnet_id/subnets/aca-subnet"

aca_call() {
  aca "$@" --subscription "$subscription" --resource-group "$RESOURCE_GROUP" --region "$LOCATION" -o json
}
read_connection() {
  local state
  state="$(aca_call sandboxgroup get --name "$group")" || fail "Cannot read SandboxGroup connections"
  jq -c --arg name "$connection" '
    if (.vnetConnections|type)!="array" then error("Missing VNet connection inventory") else
      [.vnetConnections[]|select((.name|ascii_downcase)==($name|ascii_downcase))] |
      if length<=1 then .[0] // null else error("Ambiguous connection") end end
    ' <<<"$state" || fail "Invalid SandboxGroup connection inventory"
}
current="$(read_connection)"
if [[ "$current" != null ]]; then
  jq -e --arg id "$subnet_id" '(.properties.subnetId|ascii_downcase)==($id|ascii_downcase)' \
    <<<"$current" >/dev/null || fail "Existing connection targets another subnet; refusing to repoint it"
fi

# -- Verify the ACA delegation provisioned by Module-01 ----------------------
subnet="$(az network vnet subnet show \
  --resource-group "$RESOURCE_GROUP" \
  --vnet-name "$vnet_name" \
  --name aca-subnet \
  -o json)" || fail "Cannot read aca-subnet; deploy Module-01 first"
actual_prefix="$(jq -er '.addressPrefix // .addressPrefixes[0]' <<<"$subnet" | tr -d '\r\n')" ||
  fail "Existing aca-subnet must have an IPv4 address prefix"
[[ -z "$prefix" || "$prefix" == "$actual_prefix" ]] ||
  fail "ACA_SUBNET_PREFIX differs from the Module-01 subnet; refusing to overwrite it"
prefix="$actual_prefix"
jq -e --arg prefix "$prefix" '
  (.addressPrefixes // [$prefix]|length)==1 and
  ((.delegations // [])|length)==1 and
  .delegations[0].serviceName=="Microsoft.App/environments"
  ' <<<"$subnet" >/dev/null ||
  fail "Existing aca-subnet prefix/delegation differs; redeploy Module-01 before connecting"

# -- Create the connection and wait for persisted readiness -------------------
if [[ "$current" == null ]]; then
  aca_call sandboxgroup network create \
    --group "$group" \
    --name "$connection" \
    --vnet-subnet-id "$subnet_id" >/dev/null || fail "ACA VNet connection creation failed"
fi
for attempt in {1..60}; do
  current="$(read_connection)"
  if jq -e --arg id "$subnet_id" '
    (.properties.subnetId|ascii_downcase)==($id|ascii_downcase) and
    .properties.provisioningState=="Succeeded"' <<<"$current" >/dev/null; then
    printf 'Preparation complete. Connection: %s\nNext: bash deploy.sh --migrate\n' "$connection"
    printf 'If the group has multiple connections, export CUSTOMER_VNET_CONNECTION_NAME=%s before deploy.sh.\n' "$connection"
    exit 0
  fi
  state="$(jq -r '.properties.provisioningState // "NotVisible"' <<<"$current" | tr -d '\r\n')"
  case "$state" in
    Failed | Canceled | Deleting) fail "ACA VNet connection is $state; inspect networking before retrying" ;;
  esac
  if ((attempt < 60)); then
    sleep 10
  fi
done
fail "ACA VNet connection was not Succeeded after bounded polling; resources retained for inspection"
