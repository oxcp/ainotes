#!/usr/bin/env bash
# cleanup.sh — Release Module 1–4 workshop resources.
#
# Run Module-06 cleanup first. Discovery completes before any deletion.
# Usage: bash cleanup.sh             (preview only)
#        bash cleanup.sh --execute   (requires confirmation)
# Env overrides: RESOURCE_GROUP, SUBSCRIPTION_ID, DEPLOYMENT_SN,
#                AKS_NAME, DEPLOYMENT_NAME
# Prerequisites: Azure CLI login, jq, and permission to delete the resources.

set +x
set -Eeuo pipefail

# ── Shell compatibility and error reporting ─────────────────────────────────
case "${OSTYPE:-}" in
  msys*|cygwin*)
    export MSYS2_ARG_CONV_EXCL="/subscriptions/;${MSYS2_ARG_CONV_EXCL:-}"
    ;;
esac

fail() {
  printf '\033[1;33mERROR: %s\033[0m\n' "$*" >&2
  exit 1
}

trap 'rc=$?; printf "\033[1;33mCleanup stopped (%s). Review the error before retrying.\033[0m\n" "$rc" >&2; exit "$rc"' ERR

# ── Command-line options ────────────────────────────────────────────────────
execute=false
case "${1:-}" in
  "") ;;
  --execute)
    execute=true
    ;;
  --help)
    printf '%s\n' 'Usage: bash cleanup.sh [--execute]' \
      'Default: discovery and dry-run only. --execute requires typing "delete <resource-group>".' \
      'Run Module-06 cleanup first. This script deletes the entire selected resource group.' \
      'Environment: RESOURCE_GROUP (default rg-agenthost-workshop), AKS_NAME, DEPLOYMENT_NAME,' \
      'DEPLOYMENT_SN (must match the tag; required if the group is absent),' \
      'SUBSCRIPTION_ID (default active subscription).'
    exit 0 ;;
  *)
    fail "Unknown option: $1"
    ;;
esac
(($# <= 1)) || fail "Only --execute or --help is supported"

for tool in az jq; do
  if ! command -v "$tool" >/dev/null; then
    fail "Required tool missing: $tool"
  fi
done

jq() {
  case "${OSTYPE:-}" in
    msys*|cygwin*)
      command jq --binary "$@"
      ;;
    *)
      command jq "$@"
      ;;
  esac
}

# ── Resolve subscription and workshop resource names ────────────────────────
resource_group="${RESOURCE_GROUP:-rg-agenthost-workshop}"
[[ "$resource_group" =~ ^[A-Za-z0-9_.()-]+$ && "$resource_group" != *. ]] ||
  fail "Invalid RESOURCE_GROUP"

echo "==> Discovering workshop resources (no deletion)"
account_args=()
if [[ -n "${SUBSCRIPTION_ID:-}" ]]; then
  account_args=(--subscription "$SUBSCRIPTION_ID")
fi
account="$(az account show "${account_args[@]}" -o json)" || fail "Cannot read Azure account"
subscription="$(jq -er '.id | select(type=="string" and test("^[0-9a-fA-F-]{36}$"))' <<<"$account")" ||
  fail "Invalid subscription ID"

az_call() {
  az "$@" --subscription "$subscription" --only-show-errors
}

groups="$(az_call group list -o json)" || fail "Cannot list resource groups"
group="$(jq -ce --arg rg "$resource_group" '
  [ .[] | select((.name|ascii_downcase)==($rg|ascii_downcase)) ] |
  if length<=1 then . else error("Duplicate resource group") end' <<<"$groups")" ||
  fail "Invalid resource-group inventory"
if [[ "$group" == '[]' ]]; then
  sn="${DEPLOYMENT_SN:-}"
  [[ -n "$sn" ]] ||
    fail "Resource group is already absent; set DEPLOYMENT_SN to finish this workshop's cleanup"
else
  tag_sn="$(jq -er '.[0].tags.deploymentSN |
    select(type=="string" and test("^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$"))' <<<"$group")" ||
    fail "Missing or invalid deploymentSN tag; no resources deleted"
  sn="${DEPLOYMENT_SN:-$tag_sn}"
  [[ "$sn" == "$tag_sn" ]] || fail "DEPLOYMENT_SN does not match the resource-group tag; nothing deleted"
fi
[[ "$sn" =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$ ]] || fail "Invalid DEPLOYMENT_SN"
deployment_name="${DEPLOYMENT_NAME:-main-${sn}}"
aks_name="${AKS_NAME:-aks-agenthost-${sn}}"
[[ "$deployment_name" =~ ^[A-Za-z0-9_.()-]{1,64}$ ]] || fail "Invalid DEPLOYMENT_NAME"
[[ "$aks_name" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || fail "Invalid AKS_NAME"

# ── Discover AKS and its node resource group before deleting anything ───────
clusters='[]'
if [[ "$group" != '[]' ]]; then
  clusters="$(az_call aks list --resource-group "$resource_group" -o json)" || fail "Cannot list AKS"
fi
cluster="$(jq -ce --arg name "$aks_name" '
  [ .[] | select((.name|ascii_downcase)==($name|ascii_downcase)) ] |
  if length<=1 then . else error("Duplicate AKS") end' <<<"$clusters")" || fail "Invalid AKS inventory"
node_group="${resource_group}-aks-node-${sn}"
if [[ "$cluster" != '[]' ]]; then
  node_group="$(jq -er '.[0].nodeResourceGroup | select(type=="string" and length>0)' <<<"$cluster")" ||
    fail "AKS has no node resource group"
fi
[[ "$node_group" =~ ^[A-Za-z0-9_.()-]+$ && "$node_group" != *. &&
   "${node_group,,}" != "${resource_group,,}" ]] || fail "Invalid AKS node resource group"

group_exists() {
  local exists
  exists="$(az_call group exists --name "$1" -o tsv)" || fail "Cannot check resource group: $1"
  exists="${exists//$'\r'/}"
  [[ "$exists" == true || "$exists" == false ]] || fail "Invalid resource-group existence response: $1"
  [[ "$exists" == true ]]
}

# ── Save the subscription deployment before deleting the resource-group tag ─
sub_deployments="$(az_call deployment sub list -o json)" || fail "Cannot list subscription deployments"
has_sub_deployment="$(jq -r --arg name "$deployment_name" 'any(.[]; .name==$name)' <<<"$sub_deployments")" ||
  fail "Invalid subscription deployment inventory"
[[ "$has_sub_deployment" == true || "$has_sub_deployment" == false ]] || fail "Invalid subscription deployment inventory"

# ── Preview and explicit confirmation ───────────────────────────────────────
echo ""
echo "==> Cleanup plan"
echo "    Subscription    : $subscription"
echo "    Resource Group  : $resource_group"
echo "    Deployment SN   : $sn"
echo "    AKS             : $aks_name"
echo "    Deployment name : $deployment_name"
echo ""
printf '    [1/3] Delete AKS: %s (matching clusters: %s), then its node resource group: %s\n' \
  "$aks_name" "$(jq 'length' <<<"$cluster")" "$node_group"
printf '    [2/3] Delete the ENTIRE resource group and its deployment records: %s\n' "$resource_group"
printf '    [3/3] Delete subscription deployment record: %s (exists: %s)\n' "$deployment_name" "$has_sub_deployment"
printf '\033[1;33mBack up valuable Sandbox state outside the group before deletion; group-local snapshots are not an external backup.\033[0m\n'
printf 'AKS normally removes its node resource group; any remaining node group will be deleted explicitly.\n'
if ! "$execute"; then
  printf 'Dry-run only. Run Module-06 cleanup first, then rerun with --execute.\n'
  exit 0
fi
printf '\033[1;33mAll resources and data in this group will be deleted. Type "delete %s": \033[0m' "$resource_group"
IFS= read -r confirmation || fail "Confirmation required"
confirmation="${confirmation#"${confirmation%%[![:space:]]*}"}"
confirmation="${confirmation%"${confirmation##*[![:space:]]}"}"
[[ "$confirmation" == "delete $resource_group" ]] || fail "Confirmation did not match; nothing deleted"

# ── Step 1: Delete AKS, then remove any remaining node resource group ────────
echo "==> [1/3] Deleting AKS: $aks_name"
if [[ "$cluster" != '[]' ]]; then
  az_call aks delete \
    --resource-group "$resource_group" \
    --name "$aks_name" \
    --yes
else
  echo "    AKS is already absent; skipping."
fi

if group_exists "$node_group"; then
  echo "    Deleting remaining node resource group: $node_group"
  az_call group delete --name "$node_group" --yes
fi
if group_exists "$node_group"; then
  fail "AKS node resource group still exists; no later cleanup steps ran"
fi

# ── Step 2: Resource-group deletion also removes its deployment records ─────
echo "==> [2/3] Deleting resource group: $resource_group"
if [[ "$group" != '[]' ]]; then
  az_call group delete --name "$resource_group" --yes
else
  echo "    Resource group is already absent; skipping."
fi
if group_exists "$resource_group"; then
  fail "Resource group still exists; no later cleanup steps ran"
fi

# ── Step 3: Delete only this workshop's subscription deployment record ──────
echo "==> [3/3] Deleting subscription deployment: $deployment_name"
if [[ "$has_sub_deployment" == true ]]; then
  az_call deployment sub delete --name "$deployment_name"
else
  echo "    Deployment record is already absent; skipping."
fi

sub_deployments="$(az_call deployment sub list -o json)" || fail "Cannot verify subscription deployment deletion"
jq -e --arg name "$deployment_name" 'all(.[]; .name!=$name)' <<<"$sub_deployments" >/dev/null ||
  fail "Subscription deployment record still exists"
printf '\033[1;32mCleanup complete: %s removed from subscription %s.\033[0m\n' "$resource_group" "$subscription"
