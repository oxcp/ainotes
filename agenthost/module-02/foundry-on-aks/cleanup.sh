#!/usr/bin/env bash
# cleanup.sh — Clean up Azure resources created by module-02/foundry-on-aks
#
# Deletes ONLY the resources dedicated to Foundry hosted agents on AKS:
#   1. Nested Foundry projects and Foundry account (delete -> verify)
#   2. Dedicated APIM API (foundry-aks-ai-gateway) and backend (foundry-aks-backend)
#   3. AKS cluster (and its AKS-managed node resource group)
#   4. Hosting UAMI and snapshot workload UAMI
#   5. Snapshot storage Private Endpoint and dedicated snapshot Storage Account
#   6. Soft-deleted Foundry account permanent purge (run last to overlap soft-delete settling)
#   7. Local generated directories (.azure/ and staged agent-src/) after cloud cleanup succeeds
#
# Shared module-01 resources are NEVER deleted:
#   - Resource group (rg-agenthost-workshop)
#   - Shared VNet (sboxvnet-<SN>), subnets, and Private DNS Zone
#   - Module-01 UAMI (id-agenthost-<SN>), ACR, APIM service (/foundry API)
#   - Module-01 Storage Account (stcagenthost<SN>) and its Private Endpoint
#
# Usage:
#   bash ./cleanup.sh                  # Preview resolved resources (dry-run only)
#   bash ./cleanup.sh --execute        # Execute deletions after typing "delete foundry-on-aks"

set -euo pipefail

# Preserve ARM IDs when Git Bash invokes native Windows Azure CLI.
export MSYS_NO_PATHCONV=1

# ── Configuration (CLI args > env vars > auto-discovery / defaults) ───────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUB="${AZURE_SUBSCRIPTION_ID:-${SUB:-}}"
RG="${AZURE_RESOURCE_GROUP:-${RG:-rg-agenthost-workshop}}"
LOCATION="${AZURE_LOCATION:-${LOCATION:-}}"
AKS="${AKS:-}"
ACCOUNT="${ACCOUNT:-}"
NODE_RG="${NODE_RG:-}"
HOSTING_IDENTITY="${HOSTING_IDENTITY:-}"
WORKLOAD_IDENTITY="${WORKLOAD_IDENTITY:-}"
STORAGE_ACCOUNT="${STORAGE_ACCOUNT:-}"
APIM_NAME="${APIM_NAME:-}"
EXECUTE=false

APIM_API_NAME="foundry-aks-ai-gateway"
APIM_BACKEND_NAME="foundry-aks-backend"

fail() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

format_duration() {
  local total_seconds="$1"
  local hours=$(( total_seconds / 3600 ))
  local minutes=$(( (total_seconds % 3600) / 60 ))
  local seconds=$(( total_seconds % 60 ))
  if (( hours > 0 )); then
    printf '%dh %dm %ds' "$hours" "$minutes" "$seconds"
  elif (( minutes > 0 )); then
    printf '%dm %ds' "$minutes" "$seconds"
  else
    printf '%ds' "$seconds"
  fi
}

usage() {
  cat <<'USAGE'
Usage: bash cleanup.sh [options]

Default: discovery and dry-run preview only. --execute requires typing "delete foundry-on-aks".

Options:
  --subscription-id ID       Azure subscription ID (AZURE_SUBSCRIPTION_ID / SUB)
  --resource-group NAME      Resource group name (default: rg-agenthost-workshop)
  --location REGION          Azure region for Foundry purge (auto-detected if omitted)
  --aks-name NAME            AKS cluster name (auto-detected if omitted)
  --account-name NAME        Foundry account name (auto-detected if omitted)
  --hosting-identity NAME    Hosting management UAMI name (auto-detected if omitted)
  --workload-identity NAME   Snapshot workload UAMI name (auto-detected if omitted)
  --storage-account NAME     Dedicated snapshot storage account name (auto-detected if omitted)
  --apim-name NAME           Shared APIM service name (auto-detected from deploymentSN tag)
  --execute                  Execute deletions and permanent Foundry account purge after confirmation
  -h, --help                 Show this help message

Priority: command-line argument > environment variable > auto-discovery from deployment/RG.
USAGE
}

while (( $# > 0 )); do
  case "$1" in
    --execute)
      EXECUTE=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --subscription-id|--resource-group|--location|--aks-name|--account-name|--hosting-identity|--workload-identity|--storage-account|--apim-name)
      if (( $# < 2 )) || [[ -z "$2" || "$2" == --* ]]; then
        fail "Missing value for $1."
      fi
      case "$1" in
        --subscription-id)   SUB="$2" ;;
        --resource-group)    RG="$2" ;;
        --location)          LOCATION="$2" ;;
        --aks-name)          AKS="$2" ;;
        --account-name)      ACCOUNT="$2" ;;
        --hosting-identity)  HOSTING_IDENTITY="$2" ;;
        --workload-identity) WORKLOAD_IDENTITY="$2" ;;
        --storage-account)   STORAGE_ACCOUNT="$2" ;;
        --apim-name)         APIM_NAME="$2" ;;
      esac
      shift 2
      ;;
    *)
      fail "Unknown option: $1. Use --help."
      ;;
  esac
done

for tool in az jq; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    fail "Required tool not found: $tool."
  fi
done

# ── Resolve subscription and resource group context ───────────────────────────
if [[ -z "${SUB//[[:space:]]/}" ]]; then
  SUB="$(az account show --query id --output tsv 2>/dev/null | tr -d '\r\n' || true)"
fi
if [[ -z "${SUB//[[:space:]]/}" ]]; then
  fail "Specify --subscription-id or sign in with 'az login'."
fi

az account set --subscription "$SUB"

group_json="$(az group show \
  --subscription "$SUB" \
  --name "$RG" \
  --output json 2>/dev/null || true)"
if [[ -z "$group_json" ]]; then
  fail "Resource group '$RG' was not found in subscription '$SUB'."
fi

rg_location="$(jq -r '.location // empty' <<< "$group_json")"
deployment_sn="$(jq -r '.tags.deploymentSN // empty' <<< "$group_json")"

if [[ -z "$APIM_NAME" && -n "$deployment_sn" ]]; then
  APIM_NAME="apim-agenthost-${deployment_sn}"
fi

# ── Discover module-02/foundry-on-aks resources from Bicep deployment ─────────
resources_deploy="$(az deployment group show \
  --subscription "$SUB" \
  --resource-group "$RG" \
  --name foundry-aks-resources \
  --output json 2>/dev/null || true)"

deployment_output() {
  local key="$1"
  if [[ -n "$resources_deploy" ]]; then
    jq -r --arg key "$key" '.properties.outputs[$key].value // empty' <<< "$resources_deploy"
  fi
}

if [[ -z "$AKS" ]]; then
  AKS="$(deployment_output aksName)"
fi

if [[ -z "$HOSTING_IDENTITY" ]]; then
  hosting_id="$(deployment_output hostingIdentityId)"
  HOSTING_IDENTITY="${hosting_id##*/}"
fi

if [[ -z "$WORKLOAD_IDENTITY" ]]; then
  workload_id="$(deployment_output workloadIdentityId)"
  WORKLOAD_IDENTITY="${workload_id##*/}"
fi

if [[ -z "$STORAGE_ACCOUNT" ]]; then
  storage_id="$(deployment_output storageAccountId)"
  STORAGE_ACCOUNT="${storage_id##*/}"
fi

# Fallback discovery using module-01 deploymentSN (<SN>) naming convention,
# then prefix lookup if deploymentSN or deployment history is unavailable.
if [[ -z "$STORAGE_ACCOUNT" && -n "$deployment_sn" ]]; then
  STORAGE_ACCOUNT="stfaks${deployment_sn}"
fi

if [[ -z "$AKS" && -n "$deployment_sn" ]]; then
  AKS="aks-foundry-aks-${deployment_sn}"
fi

if [[ -z "$HOSTING_IDENTITY" && -n "$deployment_sn" ]]; then
  HOSTING_IDENTITY="id-foundry-aks-hosting-${deployment_sn}"
fi

if [[ -z "$WORKLOAD_IDENTITY" && -n "$deployment_sn" ]]; then
  WORKLOAD_IDENTITY="id-foundry-aks-snapshots-${deployment_sn}"
fi

if [[ -z "$ACCOUNT" && -n "$deployment_sn" ]]; then
  ACCOUNT="foundry-aks-${deployment_sn}"
fi

if [[ -z "$STORAGE_ACCOUNT" ]]; then
  STORAGE_ACCOUNT="$(az storage account list \
    --subscription "$SUB" \
    --resource-group "$RG" \
    --query "[?starts_with(name, 'stfaks')].name | [0]" \
    --output tsv 2>/dev/null | tr -d '\r\n' || true)"
fi

if [[ -z "$AKS" ]]; then
  AKS="$(az aks list \
    --subscription "$SUB" \
    --resource-group "$RG" \
    --query "[?starts_with(name, 'aks-foundry-aks-')].name | [0]" \
    --output tsv 2>/dev/null | tr -d '\r\n' || true)"
fi

if [[ -z "$HOSTING_IDENTITY" ]]; then
  HOSTING_IDENTITY="$(az identity list \
    --subscription "$SUB" \
    --resource-group "$RG" \
    --query "[?starts_with(name, 'id-foundry-aks-hosting-')].name | [0]" \
    --output tsv 2>/dev/null | tr -d '\r\n' || true)"
fi

if [[ -z "$WORKLOAD_IDENTITY" ]]; then
  WORKLOAD_IDENTITY="$(az identity list \
    --subscription "$SUB" \
    --resource-group "$RG" \
    --query "[?starts_with(name, 'id-foundry-aks-snapshots-')].name | [0]" \
    --output tsv 2>/dev/null | tr -d '\r\n' || true)"
fi

if [[ -z "$ACCOUNT" ]]; then
  ACCOUNT="$(az cognitiveservices account list \
    --subscription "$SUB" \
    --resource-group "$RG" \
    --query "[?starts_with(name, 'foundry-aks-')].name | [0]" \
    --output tsv 2>/dev/null | tr -d '\r\n' || true)"
fi

PRIVATE_ENDPOINT=""
if [[ -n "$STORAGE_ACCOUNT" ]]; then
  PRIVATE_ENDPOINT="pe-${STORAGE_ACCOUNT}-blob"
fi

if [[ -n "$AKS" && -z "$NODE_RG" ]]; then
  NODE_RG="$(az aks show \
    --subscription "$SUB" \
    --resource-group "$RG" \
    --name "$AKS" \
    --query nodeResourceGroup \
    --output tsv 2>/dev/null | tr -d '\r\n' || true)"
fi

if [[ -z "$LOCATION" && -n "$ACCOUNT" ]]; then
  LOCATION="$(az cognitiveservices account show \
    --subscription "$SUB" \
    --resource-group "$RG" \
    --name "$ACCOUNT" \
    --query location \
    --output tsv 2>/dev/null | tr -d '\r\n' || true)"
fi

if [[ -z "$LOCATION" && -n "$AKS" ]]; then
  LOCATION="$(az aks show \
    --subscription "$SUB" \
    --resource-group "$RG" \
    --name "$AKS" \
    --query location \
    --output tsv 2>/dev/null | tr -d '\r\n' || true)"
fi

if [[ -z "$LOCATION" ]]; then
  LOCATION="${rg_location:-eastus2}"
fi

# ── Safety guards: never touch module-01 shared resources ─────────────────────
if [[ -n "$ACCOUNT" ]]; then
  if [[ "$ACCOUNT" == foundry-agenthost* || ! "$ACCOUNT" =~ ^foundry-aks-[a-z0-9]+$ ]]; then
    fail "Refusing to delete Foundry account '$ACCOUNT'; expected 'foundry-aks-<SN>'."
  fi
fi

if [[ -n "$AKS" ]]; then
  if [[ "$AKS" == aks-agenthost* || ! "$AKS" =~ ^aks-foundry-aks-[a-z0-9]+$ ]]; then
    fail "Refusing to delete AKS cluster '$AKS'; expected 'aks-foundry-aks-<SN>'."
  fi
fi

if [[ -n "$STORAGE_ACCOUNT" ]]; then
  if [[ "$STORAGE_ACCOUNT" == stcagenthost* || ! "$STORAGE_ACCOUNT" =~ ^stfaks[a-z0-9]+$ ]]; then
    fail "Refusing to delete storage account '$STORAGE_ACCOUNT'; only dedicated 'stfaks<SN>' snapshot accounts may be deleted."
  fi
fi

if [[ -n "$HOSTING_IDENTITY" ]]; then
  if [[ "$HOSTING_IDENTITY" == id-agenthost* || ! "$HOSTING_IDENTITY" =~ ^id-foundry-aks-hosting-[a-z0-9]+$ ]]; then
    fail "Refusing to delete identity '$HOSTING_IDENTITY'; expected 'id-foundry-aks-hosting-<SN>'."
  fi
fi

if [[ -n "$WORKLOAD_IDENTITY" ]]; then
  if [[ "$WORKLOAD_IDENTITY" == id-agenthost* || ! "$WORKLOAD_IDENTITY" =~ ^id-foundry-aks-snapshots-[a-z0-9]+$ ]]; then
    fail "Refusing to delete identity '$WORKLOAD_IDENTITY'; expected 'id-foundry-aks-snapshots-<SN>'."
  fi
fi

# ── Print cleanup plan ────────────────────────────────────────────────────────
cat <<PLAN
=== Module 02 (Foundry on AKS) Cleanup Plan ===
Subscription      : $SUB
Resource Group    : $RG (preserved)
Location          : $LOCATION
Foundry Account   : ${ACCOUNT:-<none>} (delete + permanent purge)
APIM Entries      : ${APIM_NAME:-<none>} -> API '$APIM_API_NAME', backend '$APIM_BACKEND_NAME' (APIM service preserved)
AKS Cluster       : ${AKS:-<none>}
AKS Node RG       : ${NODE_RG:-<auto-managed by AKS>}
Hosting UAMI      : ${HOSTING_IDENTITY:-<none>}
Workload UAMI     : ${WORKLOAD_IDENTITY:-<none>}
Private Endpoint  : ${PRIVATE_ENDPOINT:-<none>} (module-01 DNS zone preserved)
Snapshot Storage  : ${STORAGE_ACCOUNT:-<none>} (module-01 stcagenthost* preserved)
Local Directories : $SCRIPT_DIR/.azure, $SCRIPT_DIR/agent-src (removed after cloud cleanup)
PLAN

if ! "$EXECUTE"; then
  echo ""
  echo "Dry-run only. Re-run with --execute to delete and permanently purge the listed resources."
  exit 0
fi

echo ""
printf '\033[1;33mAll listed Foundry-on-AKS resources will be deleted and the Foundry account permanently purged. Type "delete foundry-on-aks": \033[0m'
IFS= read -r confirmation || fail "Confirmation required"
confirmation="${confirmation#"${confirmation%%[![:space:]]*}"}"
confirmation="${confirmation%"${confirmation##*[![:space:]]}"}"
[[ "$confirmation" == "delete foundry-on-aks" ]] || fail "Confirmation did not match; nothing deleted"

start_epoch="$(date +%s)"
start_timestamp="$(date '+%Y-%m-%d %H:%M:%S %Z')"
echo "Started at: $start_timestamp"

# ── Step 1: Delete nested Foundry projects, then Foundry account ──────────────
echo ""
echo "==> [1/7] Deleting Foundry projects and account"
if [[ -n "$ACCOUNT" ]]; then
  if az cognitiveservices account show \
      --subscription "$SUB" \
      --resource-group "$RG" \
      --name "$ACCOUNT" \
      --output none 2>/dev/null; then
    account_id="/subscriptions/${SUB}/resourceGroups/${RG}/providers/Microsoft.CognitiveServices/accounts/${ACCOUNT}"

    # ARM blocks account deletion while nested Foundry projects exist.
    # Retry listing projects so transient ARM/RP timeouts are not mistaken for an empty list.
    projects_json=""
    for (( attempt = 1; attempt <= 5; attempt++ )); do
      if projects_json="$(az rest \
          --method get \
          --url "https://management.azure.com${account_id}/projects?api-version=2026-03-01" \
          --output json 2>/dev/null)"; then
        break
      fi
      projects_json=""
      if (( attempt < 5 )); then
        echo "    Listing Foundry projects failed (attempt ${attempt}/5); retrying in 10s..."
        sleep 10
      fi
    done
    if [[ -z "$projects_json" ]]; then
      fail "Failed to list nested Foundry projects under '$ACCOUNT' after 5 attempts."
    fi
    mapfile -t project_entries < <(jq -r '.value[]? | [(.id // ""), (.identity.principalId // "")] | @tsv' <<< "$projects_json")

    # Fallback: if list returned empty (e.g. while deleting), explicitly probe the default project.
    if (( ${#project_entries[@]} == 0 )); then
      default_project_json="$(az rest \
        --method get \
        --url "https://management.azure.com${account_id}/projects/agent-project?api-version=2026-03-01" \
        --output json 2>/dev/null || true)"
      if [[ -n "$default_project_json" ]]; then
        mapfile -t project_entries < <(jq -r '[(.id // ""), (.identity.principalId // "")] | @tsv' <<< "$default_project_json")
      fi
    fi

    acr_id=""
    if [[ -n "$deployment_sn" ]]; then
      acr_id="/subscriptions/${SUB}/resourceGroups/${RG}/providers/Microsoft.ContainerRegistry/registries/acragenthost${deployment_sn}"
    fi

    for entry in "${project_entries[@]}"; do
      IFS=$'\t' read -r project_id project_principal_id <<< "$entry"
      [[ -n "$project_id" ]] || continue
      project_name="${project_id##*/}"

      # Remove the project's AcrPull role assignment on the shared ACR to avoid orphaned RBAC entries.
      if [[ -n "$project_principal_id" && -n "$acr_id" ]]; then
        echo "    Removing AcrPull role assignment for project '${project_name}' on shared ACR..."
        az role assignment delete \
          --assignee "$project_principal_id" \
          --role 7f951dda-4ed3-4680-a7ca-43fe172d538d \
          --scope "$acr_id" \
          --output none 2>/dev/null || true
      fi

      # Remove project connections first if any exist.
      connections_json="$(az rest \
        --method get \
        --url "https://management.azure.com${project_id}/connections?api-version=2025-04-01-preview" \
        --output json 2>/dev/null || echo '{"value":[]}')"
      mapfile -t connection_ids < <(jq -r '.value[]?.id // empty' <<< "$connections_json")

      for conn_id in "${connection_ids[@]}"; do
        conn_name="${conn_id##*/}"
        echo "    Deleting project connection '${project_name}/${conn_name}'..."
        conn_deleted=false
        last_err=""
        for (( attempt = 1; attempt <= 3; attempt++ )); do
          if ! az rest --method get \
              --url "https://management.azure.com${conn_id}?api-version=2025-04-01-preview" \
              --output none 2>/dev/null; then
            conn_deleted=true
            break
          fi
          if last_err="$(az rest \
              --method delete \
              --url "https://management.azure.com${conn_id}?api-version=2025-04-01-preview" \
              --output none 2>&1)"; then
            conn_deleted=true
            break
          fi
          if (( attempt < 3 )); then
            echo "    Connection delete attempt ${attempt}/3 failed (retrying in 10s)..."
            sleep 10
          fi
        done
        if [[ "$conn_deleted" != "true" ]]; then
          if [[ -n "$last_err" ]]; then
            echo "$last_err" >&2
          fi
          fail "Failed to delete project connection '${project_name}/${conn_name}' after 3 attempts."
        fi
      done

      echo "    Deleting Foundry project '${project_name}'..."
      proj_delete_accepted=false
      last_err=""
      for (( attempt = 1; attempt <= 5; attempt++ )); do
        proj_state="$(az rest --method get \
          --url "https://management.azure.com${project_id}?api-version=2026-03-01" \
          --query properties.provisioningState \
          --output tsv 2>/dev/null | tr -d '\r\n' || true)"
        if [[ "$proj_state" == "Deleting" ]]; then
          proj_delete_accepted=true
          break
        fi
        if last_err="$(az rest \
            --method delete \
            --url "https://management.azure.com${project_id}?api-version=2026-03-01" \
            --output none 2>&1)"; then
          proj_delete_accepted=true
          break
        fi
        # GatewayTimeout often means ARM accepted the delete asynchronously; re-check state before retrying.
        proj_state="$(az rest --method get \
          --url "https://management.azure.com${project_id}?api-version=2026-03-01" \
          --query properties.provisioningState \
          --output tsv 2>/dev/null | tr -d '\r\n' || true)"
        if [[ "$proj_state" == "Deleting" ]]; then
          echo "    Foundry project '${project_name}' delete is already in progress."
          proj_delete_accepted=true
          break
        fi
        if (( attempt < 5 )); then
          echo "    Foundry project delete attempt ${attempt}/5 failed (retrying in 10s)..."
          sleep 10
        fi
      done
      if [[ "$proj_delete_accepted" != "true" ]]; then
        if [[ -n "$last_err" ]]; then
          echo "$last_err" >&2
        fi
        fail "Failed to initiate deletion of Foundry project '${project_name}' after 5 attempts."
      fi
    done

    if (( ${#project_entries[@]} > 0 )); then
      echo "    Waiting for Foundry projects to finish deleting..."
      project_deleted=false
      for (( attempt = 1; attempt <= 60; attempt++ )); do
        if ! remaining_json="$(az rest \
            --method get \
            --url "https://management.azure.com${account_id}/projects?api-version=2026-03-01" \
            --output json 2>/dev/null)"; then
          echo "    Project status check timed out (${attempt}/60); retrying in 5s..."
          sleep 5
          continue
        fi
        remaining_count="$(jq -r '.value | length' <<< "$remaining_json")"
        if [[ "$remaining_count" == "0" ]]; then
          if az rest --method get \
              --url "https://management.azure.com${account_id}/projects/agent-project?api-version=2026-03-01" \
              --output none 2>/dev/null; then
            echo "    Default project 'agent-project' still present (${attempt}/60)..."
            sleep 5
            continue
          fi
          project_deleted=true
          break
        fi
        echo "    Waiting for ${remaining_count} project(s) to delete (${attempt}/60)..."
        sleep 5
      done
      if [[ "$project_deleted" != "true" ]]; then
        fail "Timed out waiting for nested Foundry projects under '$ACCOUNT' to delete."
      fi
    fi

    # Wait for the parent Foundry account and its capabilityHosts to reach a terminal
    # provisioning state before deleting (deleting nested projects with hosted agents
    # triggers async backend updates that can take 1-3 minutes to settle).
    account_ready=false
    for (( attempt = 1; attempt <= 60; attempt++ )); do
      account_state="$(az cognitiveservices account show \
        --subscription "$SUB" \
        --resource-group "$RG" \
        --name "$ACCOUNT" \
        --query properties.provisioningState \
        --output tsv 2>/dev/null | tr -d '\r\n' || true)"
      if [[ -z "$account_state" ]]; then
        account_ready=true
        break
      fi
      cap_hosts_json="$(az rest \
        --method get \
        --url "https://management.azure.com${account_id}/capabilityHosts?api-version=2026-07-15-preview" \
        --output json 2>/dev/null || echo '{"value":[]}')"
      non_terminal_caps="$(jq -r '
        [.value[]?.properties.provisioningState // empty
         | select(. != "Succeeded" and . != "Failed" and . != "Canceled")] | length
      ' <<< "$cap_hosts_json")"
      case "$account_state" in
        Succeeded|Failed|Canceled)
          if [[ "$non_terminal_caps" == "0" ]]; then
            account_ready=true
            break
          fi
          ;;
      esac
      echo "    Waiting for Foundry account '$ACCOUNT' to become terminal (account: ${account_state}, updating capabilityHosts: ${non_terminal_caps}, ${attempt}/60)..."
      sleep 5
    done
    if [[ "$account_ready" != "true" ]]; then
      fail "Timed out waiting for Foundry account '$ACCOUNT' to reach a terminal provisioning state."
    fi

    echo "    Deleting Foundry account '$ACCOUNT'..."
    delete_succeeded=false
    last_err=""
    for (( attempt = 1; attempt <= 20; attempt++ )); do
      if ! az cognitiveservices account show \
          --subscription "$SUB" \
          --resource-group "$RG" \
          --name "$ACCOUNT" \
          --output none 2>/dev/null; then
        delete_succeeded=true
        break
      fi
      if last_err="$(az cognitiveservices account delete \
          --subscription "$SUB" \
          --resource-group "$RG" \
          --name "$ACCOUNT" 2>&1)"; then
        delete_succeeded=true
        break
      fi
      if (( attempt < 20 )); then
        err_code=""
        if [[ "$last_err" =~ Code:[[:space:]]*([^[:space:]]+) ]]; then
          err_code="${BASH_REMATCH[1]}"
        fi
        if [[ -n "$err_code" ]]; then
          echo "    Foundry account delete attempt ${attempt}/20 waiting on ARM (${err_code}; retrying in 15s)..."
        else
          echo "    Foundry account delete attempt ${attempt}/20 failed (retrying in 15s)..."
        fi
        sleep 15
      fi
    done
    if [[ "$delete_succeeded" != "true" ]]; then
      if [[ -n "$last_err" ]]; then
        echo "$last_err" >&2
      fi
      fail "Failed to delete Foundry account '$ACCOUNT' after 20 attempts."
    fi
  else
    echo "    Foundry account '$ACCOUNT' is not active in '$RG' (already deleted or never created)."
  fi

  echo "    Verifying Foundry account deletion..."
  if az cognitiveservices account show \
      --subscription "$SUB" \
      --resource-group "$RG" \
      --name "$ACCOUNT" \
      --output none 2>/dev/null; then
    fail "Foundry account '$ACCOUNT' still exists after delete."
  else
    echo "    Verified: Foundry account '$ACCOUNT' is no longer present."
  fi
else
  echo "    No Foundry-on-AKS account resolved; skipping."
fi

# ── Step 2: Remove dedicated APIM API and backend (keep APIM service) ─────────
echo ""
echo "==> [2/7] Removing dedicated APIM API and backend"
if [[ -n "$APIM_NAME" ]]; then
  if az apim api show \
      --subscription "$SUB" \
      --resource-group "$RG" \
      --service-name "$APIM_NAME" \
      --api-id "$APIM_API_NAME" \
      --output none 2>/dev/null; then
    az apim api delete \
      --subscription "$SUB" \
      --resource-group "$RG" \
      --service-name "$APIM_NAME" \
      --api-id "$APIM_API_NAME" \
      --yes
  else
    echo "    APIM API '$APIM_API_NAME' not found; skipping."
  fi

  if az apim backend show \
      --subscription "$SUB" \
      --resource-group "$RG" \
      --service-name "$APIM_NAME" \
      --backend-id "$APIM_BACKEND_NAME" \
      --output none 2>/dev/null; then
    az apim backend delete \
      --subscription "$SUB" \
      --resource-group "$RG" \
      --service-name "$APIM_NAME" \
      --backend-id "$APIM_BACKEND_NAME" \
      --yes
  else
    echo "    APIM backend '$APIM_BACKEND_NAME' not found; skipping."
  fi
else
  echo "    Shared APIM name not resolved; skipping APIM API/backend cleanup."
fi

# ── Step 3: Delete AKS cluster ────────────────────────────────────────────────
echo ""
echo "==> [3/7] Deleting AKS cluster"
if [[ -n "$AKS" ]]; then
  if az aks show \
      --subscription "$SUB" \
      --resource-group "$RG" \
      --name "$AKS" \
      --output none 2>/dev/null; then
    az aks delete \
      --subscription "$SUB" \
      --resource-group "$RG" \
      --name "$AKS" \
      --yes
    if [[ -n "$NODE_RG" ]]; then
      echo "    AKS cluster deleted; Azure automatically removes node resource group '$NODE_RG'."
    fi
  else
    echo "    AKS cluster '$AKS' not found; skipping."
  fi
else
  echo "    No Foundry-on-AKS cluster resolved; skipping."
fi

# ── Step 4: Delete the two Foundry-on-AKS UAMIs ──────────────────────────────
echo ""
echo "==> [4/7] Deleting Foundry-on-AKS user-assigned managed identities"
for identity_name in "$HOSTING_IDENTITY" "$WORKLOAD_IDENTITY"; do
  if [[ -z "$identity_name" ]]; then
    continue
  fi
  if az identity show \
      --subscription "$SUB" \
      --resource-group "$RG" \
      --name "$identity_name" \
      --output none 2>/dev/null; then
    az identity delete \
      --subscription "$SUB" \
      --resource-group "$RG" \
      --name "$identity_name"
  else
    echo "    Identity '$identity_name' not found; skipping."
  fi
done

# ── Step 5: Delete snapshot Private Endpoint and dedicated Storage Account ────
echo ""
echo "==> [5/7] Deleting dedicated snapshot Private Endpoint and Storage Account"
if [[ -n "$PRIVATE_ENDPOINT" ]]; then
  if az network private-endpoint show \
      --subscription "$SUB" \
      --resource-group "$RG" \
      --name "$PRIVATE_ENDPOINT" \
      --output none 2>/dev/null; then
    az network private-endpoint delete \
      --subscription "$SUB" \
      --resource-group "$RG" \
      --name "$PRIVATE_ENDPOINT"
  else
    echo "    Private endpoint '$PRIVATE_ENDPOINT' not found; skipping."
  fi
fi

if [[ -n "$STORAGE_ACCOUNT" ]]; then
  if az storage account show \
      --subscription "$SUB" \
      --resource-group "$RG" \
      --name "$STORAGE_ACCOUNT" \
      --output none 2>/dev/null; then
    az storage account delete \
      --subscription "$SUB" \
      --resource-group "$RG" \
      --name "$STORAGE_ACCOUNT" \
      --yes
  else
    echo "    Storage account '$STORAGE_ACCOUNT' not found; skipping."
  fi
else
  echo "    No dedicated snapshot storage account resolved; skipping."
fi

# ── Step 6: List soft-deleted accounts and purge ──────────────────────────────
echo ""
echo "==> [6/7] Checking soft-deleted Foundry accounts and purging"
az cognitiveservices account list-deleted \
  --subscription "$SUB" \
  --output table

if [[ -n "$ACCOUNT" ]]; then
  deleted_json="$(az cognitiveservices account list-deleted \
    --subscription "$SUB" \
    --output json)"
  deleted_location="$(jq -r --arg name "$ACCOUNT" '
    .[] | select((.name | ascii_downcase) == ($name | ascii_downcase)) | .location // empty
  ' <<< "$deleted_json" | head -n 1)"

  if [[ -n "$deleted_location" ]]; then
    echo "    Purging soft-deleted Foundry account '$ACCOUNT' in '$deleted_location'..."
    az cognitiveservices account purge \
      --subscription "$SUB" \
      --resource-group "$RG" \
      --location "$deleted_location" \
      --name "$ACCOUNT"
  else
    echo "    No soft-deleted record found for '$ACCOUNT'; skipping purge."
  fi
fi

# ── Step 7: Remove local generated .azure/ and staged agent-src/ directories ─
echo ""
echo "==> [7/7] Removing local generated directories (.azure/ and agent-src/)"
for local_dir in "$SCRIPT_DIR/.azure" "$SCRIPT_DIR/agent-src"; do
  if [[ -L "$local_dir" ]]; then
    echo "    Refusing to remove symlink: $local_dir; skipping."
  elif [[ -d "$local_dir" ]]; then
    rm -rf "$local_dir"
    echo "    Removed $local_dir"
  else
    echo "    Directory '$local_dir' not found; skipping."
  fi
done

end_epoch="$(date +%s)"
end_timestamp="$(date '+%Y-%m-%d %H:%M:%S %Z')"
elapsed_formatted="$(format_duration $(( end_epoch - start_epoch )))"

echo ""
echo "Cleanup completed. Shared module-01 resources in '$RG' were preserved."
echo "Started at   : $start_timestamp"
echo "Finished at  : $end_timestamp"
echo "Total elapsed: $elapsed_formatted"
