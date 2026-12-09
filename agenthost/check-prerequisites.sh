#!/usr/bin/env bash
# Check the local tools, sign-in state, and Azure RBAC required by the workshop.

set -u

if ((BASH_VERSINFO[0] < 4)); then
  printf 'Error: Bash 4+ is required (use Linux or WSL).\n' >&2
  exit 1
fi
STRICT=false
while (($#)); do
  case "$1" in
    --strict) STRICT=true ;;
    --help)
      cat <<'HELP'
Usage: bash check-prerequisites.sh [--strict]
Read-only checks for Modules 01-04 and 06; never installs tools, logs in or deploys.
Environment: SUBSCRIPTION_ID (otherwise current az account), RESOURCE_GROUP
(rg-agenthost-workshop, used by the Module 03 ACR check).
Module 06 checks tools/authentication, cleanup utilities and sed for its optional
preparation helper; shared resources and permissions must be verified per its guide.
Default exit: 1 for failed Common/Module 01 checks; 0 otherwise.
--strict: exit 1 for any Failed or Skipped check, including later-module prerequisites.
Exit 2: invalid arguments. Pass is preflight evidence, not cloud/business acceptance.
HELP
      exit 0 ;;
    *) printf 'Unknown argument: %s. Use --help.\n' "$1" >&2; exit 2 ;;
  esac
  shift
done
MIN_AZ_VERSION="2.80.0"
MIN_BICEP_VERSION="0.48.1"
TOTAL_CHECKS=22
CURRENT_CHECK=0
RESOURCE_GROUP="${RESOURCE_GROUP:-rg-agenthost-workshop}"
REQUESTED_SUBSCRIPTION="${SUBSCRIPTION_ID:-}"

GROUP_COMMON="Common prerequisites for all modules"
GROUP_MODULE_01="Module 01"
GROUP_MODULE_02="Module 02"
GROUP_MODULE_03="Module 03"
GROUP_MODULE_04="Module 04"
GROUP_MODULE_06="Module 06"
MODULE_06_GUIDE="https://oxcp.github.io/ainotes/markdown-viewer.html?file=agenthost/module-06/readme.md"

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[0;33m'
BOLD='\033[1m'
RESET='\033[0m'

declare -a RESULT_GROUPS=()
declare -a ITEMS=()
declare -a RESULTS=()
declare -a DETAILS=()
declare -a LINKS=()
declare -a REQUIRED_DEPLOYMENT_ACTIONS=(
  "Microsoft.Resources/subscriptions/resourceGroups/write"
  "Microsoft.Resources/subscriptions/providers/register/action"
  "Microsoft.Resources/deployments/write"
  "Microsoft.Resources/deployments/validate/action"
  "Microsoft.ManagedIdentity/userAssignedIdentities/write"
  "Microsoft.Storage/storageAccounts/write"
  "Microsoft.Storage/storageAccounts/blobServices/write"
  "Microsoft.Storage/storageAccounts/blobServices/containers/write"
  "Microsoft.KeyVault/vaults/write"
  "Microsoft.ContainerRegistry/registries/write"
  "Microsoft.CognitiveServices/accounts/write"
  "Microsoft.CognitiveServices/accounts/projects/write"
  "Microsoft.CognitiveServices/accounts/deployments/write"
  "Microsoft.CognitiveServices/accounts/projects/connections/write"
  "Microsoft.CognitiveServices/accounts/defenderForAISettings/write"
  "Microsoft.ApiManagement/service/write"
  "Microsoft.ApiManagement/service/backends/write"
  "Microsoft.ApiManagement/service/apis/write"
  "Microsoft.ApiManagement/service/apis/operations/write"
  "Microsoft.ApiManagement/service/apis/policies/write"
  "Microsoft.ContainerService/managedClusters/write"
  "Microsoft.ContainerService/managedClusters/agentPools/write"
  "Microsoft.ContainerService/managedClusters/listClusterUserCredential/action"
  "Microsoft.ManagedIdentity/userAssignedIdentities/federatedIdentityCredentials/write"
  "Microsoft.App/SandboxGroups/write"
  "Microsoft.Authorization/roleAssignments/write"
)
declare -a REQUIRED_ACR_BUILD_ACTIONS=(
  "Microsoft.ContainerRegistry/registries/read"
  "Microsoft.ContainerRegistry/registries/listBuildSourceUploadUrl/action"
  "Microsoft.ContainerRegistry/registries/scheduleRun/action"
  "Microsoft.ContainerRegistry/registries/push/write"
)

add_result() {
  RESULT_GROUPS+=("$1")
  ITEMS+=("$2")
  RESULTS+=("$3")
  DETAILS+=("$4")
  LINKS+=("$5")
}

show_progress() {
  ((CURRENT_CHECK += 1))
  printf '[%02d/%02d] Checking %s...\n' "$CURRENT_CHECK" "$TOTAL_CHECKS" "$1"
}

version_at_least() {
  local actual="${1%%[-+]*}"
  local required="${2%%[-+]*}"
  local actual_major actual_minor actual_patch
  local required_major required_minor required_patch

  [[ "$actual" =~ ^[0-9]+(\.[0-9]+){0,2}$ && "$required" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || return 1
  IFS=. read -r actual_major actual_minor actual_patch <<< "$actual"
  IFS=. read -r required_major required_minor required_patch <<< "$required"
  actual_minor="${actual_minor:-0}"
  actual_patch="${actual_patch:-0}"
  required_minor="${required_minor:-0}"
  required_patch="${required_patch:-0}"

  ((10#$actual_major > 10#$required_major)) ||
    ((10#$actual_major == 10#$required_major && 10#$actual_minor > 10#$required_minor)) ||
    ((10#$actual_major == 10#$required_major && 10#$actual_minor == 10#$required_minor && 10#$actual_patch >= 10#$required_patch))
}

has_role() {
  local role_name="$1"
  grep -Fqx "$role_name" <<< "$ROLE_NAMES"
}

action_matches_pattern() {
  local action="${1,,}"
  local pattern="${2,,}"
  [[ "$action" == $pattern ]]
}

has_effective_permission() {
  local required_action="$1"
  local permission_blocks="${2:-$PERMISSION_BLOCKS}"
  local allowed_patterns denied_patterns pattern
  local block_allows block_denies

  while IFS=$'\t' read -r allowed_patterns denied_patterns; do
    block_allows=false
    block_denies=false

    IFS='|' read -ra patterns <<< "$allowed_patterns"
    for pattern in "${patterns[@]}"; do
      if [[ -n "$pattern" ]] && action_matches_pattern "$required_action" "$pattern"; then
        block_allows=true
        break
      fi
    done

    $block_allows || continue

    IFS='|' read -ra patterns <<< "$denied_patterns"
    for pattern in "${patterns[@]}"; do
      if [[ -n "$pattern" ]] && action_matches_pattern "$required_action" "$pattern"; then
        block_denies=true
        break
      fi
    done

    $block_denies || return 0
  done <<< "$permission_blocks"

  return 1
}

AZ_INSTALLED=false
AZ_LOGGED_IN=false
AZ_VERSION=""
SUBSCRIPTION_ID=""
SUBSCRIPTION_NAME=""
IDENTITY_OBJECT_ID=""
ROLE_NAMES=""
PERMISSION_BLOCKS=""

printf '%bAgent Hosting on Azure Workshop - Prerequisite Check%b\n------\n' "$BOLD" "$RESET"

# Common prerequisites for all modules
show_progress "Azure CLI $MIN_AZ_VERSION+"
if command -v az >/dev/null 2>&1; then
  AZ_INSTALLED=true
  AZ_VERSION="$(az version --query '"azure-cli"' --output tsv 2>/dev/null | tr -d '\r')"
fi

if $AZ_INSTALLED; then
  if [[ -n "$AZ_VERSION" ]] && version_at_least "$AZ_VERSION" "$MIN_AZ_VERSION"; then
    add_result "$GROUP_COMMON" "Azure CLI $MIN_AZ_VERSION+" "Pass" "Installed: $AZ_VERSION" ""
  else
    add_result "$GROUP_COMMON" "Azure CLI $MIN_AZ_VERSION+" "Failed" "Installed: ${AZ_VERSION:-unknown}" "https://learn.microsoft.com/cli/azure/install-azure-cli"
  fi
else
  add_result "$GROUP_COMMON" "Azure CLI $MIN_AZ_VERSION+" "Failed" "az was not found" "https://learn.microsoft.com/cli/azure/install-azure-cli"
fi

show_progress "active Azure login"
if $AZ_INSTALLED; then
  account_args=()
  [[ -z "$REQUESTED_SUBSCRIPTION" ]] || account_args=(--subscription "$REQUESTED_SUBSCRIPTION")
  ACCOUNT_INFO="$(az account show \
    "${account_args[@]}" \
    --query '{subscriptionId:id, subscriptionName:name, accountType:user.type, accountName:user.name}' \
    --output tsv 2>/dev/null | tr -d '\r')"
  if [[ -n "$ACCOUNT_INFO" ]]; then
    AZ_LOGGED_IN=true
    IFS=$'\t' read -r SUBSCRIPTION_ID SUBSCRIPTION_NAME ACCOUNT_TYPE ACCOUNT_NAME <<< "$ACCOUNT_INFO"
  fi
fi

if $AZ_LOGGED_IN; then
  add_result "$GROUP_COMMON" "Active Azure login" "Pass" "$SUBSCRIPTION_NAME ($SUBSCRIPTION_ID)" ""
else
  add_result "$GROUP_COMMON" "Active Azure login" "Failed" "Run az login" "https://learn.microsoft.com/cli/azure/authenticate-azure-cli-interactively"
fi

show_progress "workshop deployment permissions"
if $AZ_LOGGED_IN; then
  if [[ "$ACCOUNT_TYPE" == "user" ]]; then
    IDENTITY_OBJECT_ID="$(az ad signed-in-user show --query id --output tsv 2>/dev/null | tr -d '\r')"
  elif [[ -n "$ACCOUNT_NAME" ]]; then
    IDENTITY_OBJECT_ID="$(az ad sp show --id "$ACCOUNT_NAME" --query id --output tsv 2>/dev/null | tr -d '\r')"
  fi

  if [[ -n "$SUBSCRIPTION_ID" ]]; then
    PERMISSION_BLOCKS="$(az rest \
      --method get \
      --url "https://management.azure.com/subscriptions/$SUBSCRIPTION_ID/providers/Microsoft.Authorization/permissions?api-version=2022-04-01" \
      --query "value[].[join('|', actions), join('|', notActions)]" \
      --output tsv 2>/dev/null | tr -d '\r')"
  fi

  if [[ -n "$IDENTITY_OBJECT_ID" && -n "$SUBSCRIPTION_ID" ]]; then
    ROLE_NAMES="$(az role assignment list \
      --assignee-object-id "$IDENTITY_OBJECT_ID" \
      --scope "/subscriptions/$SUBSCRIPTION_ID" \
      --include-groups \
      --include-inherited \
      --query '[].roleDefinitionName' \
      --output tsv 2>/dev/null | tr -d '\r')"
  fi
fi

MISSING_DEPLOYMENT_ACTIONS=()
if [[ -n "$PERMISSION_BLOCKS" ]]; then
  for required_action in "${REQUIRED_DEPLOYMENT_ACTIONS[@]}"; do
    has_effective_permission "$required_action" || MISSING_DEPLOYMENT_ACTIONS+=("$required_action")
  done
fi

if [[ -z "$PERMISSION_BLOCKS" ]]; then
  add_result "$GROUP_COMMON" "Workshop deployment permissions" "Failed" "Could not read effective permissions at subscription scope" "https://learn.microsoft.com/azure/role-based-access-control/check-access"
elif ((${#MISSING_DEPLOYMENT_ACTIONS[@]} == 0)); then
  add_result "$GROUP_COMMON" "Workshop deployment permissions" "Pass" "All ${#REQUIRED_DEPLOYMENT_ACTIONS[@]} required ARM actions are allowed" ""
else
  add_result "$GROUP_COMMON" "Workshop deployment permissions" "Failed" "Missing ${#MISSING_DEPLOYMENT_ACTIONS[@]} required ARM action(s); see the list below" "https://learn.microsoft.com/azure/role-based-access-control/role-assignments-portal-subscription-admin"
fi

# Module 01
show_progress "curl installation"
if command -v curl >/dev/null 2>&1; then
  CURL_VERSION="$(curl --version 2>/dev/null | sed -n '1s/^curl \([^ ]*\).*/\1/p')"
  add_result "$GROUP_MODULE_01" "curl installed" "Pass" "Installed: ${CURL_VERSION:-version detected}" ""
else
  add_result "$GROUP_MODULE_01" "curl installed" "Failed" "curl was not found" "https://curl.se/download.html"
fi

show_progress "jq installation"
if command -v jq >/dev/null 2>&1; then
  JQ_VERSION="$(jq --version 2>/dev/null | sed 's/^jq-//')"
  add_result "$GROUP_MODULE_01" "jq installed" "Pass" "Installed: ${JQ_VERSION:-version detected}" ""
else
  add_result "$GROUP_MODULE_01" "jq installed" "Failed" "jq was not found" "https://jqlang.github.io/jq/download/"
fi

show_progress "Bicep $MIN_BICEP_VERSION+"
BICEP_VERSION=""
if $AZ_INSTALLED; then
  BICEP_VERSION="$(az bicep version 2>/dev/null | sed -n 's/^Bicep CLI version \([0-9.]*\).*/\1/p')"
fi
if version_at_least "$BICEP_VERSION" "$MIN_BICEP_VERSION"; then
  add_result "$GROUP_MODULE_01" "Bicep $MIN_BICEP_VERSION+" "Pass" "Installed: $BICEP_VERSION" ""
else
  add_result "$GROUP_MODULE_01" "Bicep $MIN_BICEP_VERSION+" "Failed" "Installed: ${BICEP_VERSION:-not available}; install/update Bicep before Module 01" "https://learn.microsoft.com/azure/azure-resource-manager/bicep/install"
fi

# Module 02
show_progress "Azure Developer CLI installation"
if command -v azd >/dev/null 2>&1; then
  AZD_VERSION="$(azd version 2>/dev/null | sed -n 's/^azd version \([^ ]*\).*/\1/p')"
  add_result "$GROUP_MODULE_02" "Azure Developer CLI installed" "Pass" "Installed: ${AZD_VERSION:-version detected}" ""
else
  add_result "$GROUP_MODULE_02" "Azure Developer CLI installed" "Failed" "azd was not found" "https://learn.microsoft.com/azure/developer/azure-developer-cli/install-azd"
fi

show_progress "active azd login"
if command -v azd >/dev/null 2>&1 && azd auth login --check-status --no-prompt >/dev/null 2>&1; then
  add_result "$GROUP_MODULE_02" "Active azd login" "Pass" "azd authentication is active" ""
else
  add_result "$GROUP_MODULE_02" "Active azd login" "Failed" "Run azd auth login" "https://learn.microsoft.com/azure/developer/azure-developer-cli/reference#azd-auth-login"
fi

show_progress "Microsoft Foundry azd extension"
if command -v azd >/dev/null 2>&1 && azd ext list --installed --output json 2>/dev/null | grep -Eq '"(id|namespace)"[[:space:]]*:[[:space:]]*"microsoft\.foundry"'; then
  add_result "$GROUP_MODULE_02" "Microsoft Foundry azd extension" "Pass" "microsoft.foundry is installed" ""
else
  add_result "$GROUP_MODULE_02" "Microsoft Foundry azd extension" "Failed" "Run azd ext install microsoft.foundry" "https://learn.microsoft.com/azure/developer/azure-developer-cli/extension-framework"
fi

show_progress "Foundry User role"
if [[ -n "$IDENTITY_OBJECT_ID" ]] && has_role "Foundry User"; then
  add_result "$GROUP_MODULE_02" "Foundry User role" "Pass" "Role assignment found for the current subscription" ""
else
  add_result "$GROUP_MODULE_02" "Foundry User role" "Failed" "Role assignment not found for the current subscription" "https://learn.microsoft.com/azure/ai-foundry/concepts/rbac-azure-ai-foundry"
fi

# Module 03
show_progress "kubectl installation"
if command -v kubectl >/dev/null 2>&1; then
  KUBECTL_VERSION="$(kubectl version --client --output=yaml 2>/dev/null | sed -n 's/^[[:space:]]*gitVersion:[[:space:]]*//p' | head -n 1)"
  add_result "$GROUP_MODULE_03" "kubectl installed" "Pass" "Installed: ${KUBECTL_VERSION:-version detected}" ""
else
  add_result "$GROUP_MODULE_03" "kubectl installed" "Failed" "kubectl was not found" "https://kubernetes.io/docs/tasks/tools/#kubectl"
fi

show_progress "ACR remote build permissions"
ACR_ID=""
ACR_PERMISSION_BLOCKS=""
if $AZ_LOGGED_IN; then
  ACR_ID="$(az acr list --subscription "$SUBSCRIPTION_ID" --resource-group "$RESOURCE_GROUP" --query '[0].id' --output tsv 2>/dev/null | tr -d '\r')"
  if [[ -n "$ACR_ID" ]]; then
    ACR_PERMISSION_BLOCKS="$(az rest \
      --method get \
      --url "https://management.azure.com${ACR_ID}/providers/Microsoft.Authorization/permissions?api-version=2022-04-01" \
      --query "value[].[join('|', actions), join('|', notActions)]" \
      --output tsv 2>/dev/null | tr -d '\r')"
  fi
fi

MISSING_ACR_BUILD_ACTIONS=()
if [[ -n "$ACR_PERMISSION_BLOCKS" ]]; then
  for required_action in "${REQUIRED_ACR_BUILD_ACTIONS[@]}"; do
    has_effective_permission "$required_action" "$ACR_PERMISSION_BLOCKS" || MISSING_ACR_BUILD_ACTIONS+=("$required_action")
  done
fi

if [[ -z "$ACR_ID" ]]; then
  add_result "$GROUP_MODULE_03" "ACR remote build permissions" "Skipped" "No container registry was found in $RESOURCE_GROUP; check again after deploying Module 01" ""
elif [[ -z "$ACR_PERMISSION_BLOCKS" ]]; then
  add_result "$GROUP_MODULE_03" "ACR remote build permissions" "Failed" "Could not read effective permissions for the workshop registry" "https://learn.microsoft.com/azure/container-registry/container-registry-roles"
elif ((${#MISSING_ACR_BUILD_ACTIONS[@]} == 0)); then
  add_result "$GROUP_MODULE_03" "ACR remote build permissions" "Pass" "All ${#REQUIRED_ACR_BUILD_ACTIONS[@]} required ACR build and push actions are allowed" ""
else
  add_result "$GROUP_MODULE_03" "ACR remote build permissions" "Failed" "Missing ${#MISSING_ACR_BUILD_ACTIONS[@]} required ACR action(s); Contributor on the registry is sufficient" "https://learn.microsoft.com/azure/container-registry/container-registry-roles"
fi

show_progress "Azure CLI support for AKS Pod Sandboxing"
if $AZ_INSTALLED && [[ -n "$AZ_VERSION" ]] && version_at_least "$AZ_VERSION" "$MIN_AZ_VERSION"; then
  add_result "$GROUP_MODULE_03" "Azure CLI for AKS Pod Sandboxing" "Pass" "Installed: $AZ_VERSION" ""
else
  add_result "$GROUP_MODULE_03" "Azure CLI for AKS Pod Sandboxing" "Failed" "Requires Azure CLI $MIN_AZ_VERSION or newer" "https://learn.microsoft.com/cli/azure/update-azure-cli"
fi

# Module 04
show_progress "Container Apps preview extension"
CONTAINERAPP_INFO=""
if $AZ_INSTALLED; then
  CONTAINERAPP_INFO="$(az extension show --name containerapp --query '[version, preview]' --output tsv 2>/dev/null | tr -d '\r')"
fi

if [[ -n "$CONTAINERAPP_INFO" ]]; then
  read -r CONTAINERAPP_VERSION CONTAINERAPP_PREVIEW <<< "$CONTAINERAPP_INFO"
  if [[ "${CONTAINERAPP_PREVIEW,,}" == "true" || "$CONTAINERAPP_VERSION" =~ (a|b|rc)[0-9]+$ ]]; then
    add_result "$GROUP_MODULE_04" "Container Apps preview extension" "Pass" "containerapp $CONTAINERAPP_VERSION (preview enabled)" ""
  else
    add_result "$GROUP_MODULE_04" "Container Apps preview extension" "Failed" "containerapp $CONTAINERAPP_VERSION is not marked as preview" "https://learn.microsoft.com/azure/container-apps/sandboxes-overview"
  fi
else
  add_result "$GROUP_MODULE_04" "Container Apps preview extension" "Failed" "Run az extension add --name containerapp --upgrade --allow-preview true -y" "https://learn.microsoft.com/azure/container-apps/sandboxes-overview"
fi

show_progress "Container Apps SandboxGroup Data Owner role"
if [[ -n "$IDENTITY_OBJECT_ID" ]] && has_role "Container Apps SandboxGroup Data Owner"; then
  add_result "$GROUP_MODULE_04" "SandboxGroup Data Owner role" "Pass" "Role assignment found for the current subscription" ""
else
  add_result "$GROUP_MODULE_04" "SandboxGroup Data Owner role" "Failed" "Role assignment not found for the current subscription" "https://learn.microsoft.com/en-us/azure/container-apps/sandboxes-get-started#before-you-start"
fi

# Module 06: additional host tools and authentication.
show_progress "independent ACA CLI"
ACA_AVAILABLE=false
if command -v aca >/dev/null 2>&1 && ACA_VERSION="$(aca --version 2>/dev/null)" &&
  aca sandbox validate --help >/dev/null 2>&1 && aca sandboxgroup disk create --help >/dev/null 2>&1; then
  ACA_AVAILABLE=true
  add_result "$GROUP_MODULE_06" "Independent ACA CLI" "Pass" "$ACA_VERSION; required manifest/disk commands available" ""
else
  add_result "$GROUP_MODULE_06" "Independent ACA CLI" "Failed" "Install aca (not az containerapp); validated workshop version: 1.0.0-preview.5" "https://aka.ms/aca-cli-install"
fi

show_progress "ACA authentication"
if $ACA_AVAILABLE && aca auth status >/dev/null 2>&1; then
  add_result "$GROUP_MODULE_06" "ACA authentication" "Pass" "aca authentication is active; guest identity still needs separate configuration" ""
else
  add_result "$GROUP_MODULE_06" "ACA authentication" "Failed" "Check az login, then aca auth status; run aca auth login only if needed" "$MODULE_06_GUIDE"
fi

show_progress "OpenSSL installation"
if command -v openssl >/dev/null 2>&1 && OPENSSL_VERSION="$(openssl version 2>/dev/null)"; then
  add_result "$GROUP_MODULE_06" "OpenSSL installed" "Pass" "$OPENSSL_VERSION" ""
else
  add_result "$GROUP_MODULE_06" "OpenSSL installed" "Failed" "Install openssl for credential/deployment ID generation" "$MODULE_06_GUIDE"
fi

show_progress "GNU timeout installation"
if command -v timeout >/dev/null 2>&1 && TIMEOUT_VERSION="$(timeout --version 2>/dev/null)" &&
  [[ "$TIMEOUT_VERSION" == *"GNU coreutils"* ]]; then
  add_result "$GROUP_MODULE_06" "GNU timeout installed" "Pass" "${TIMEOUT_VERSION%%$'\n'*}" ""
else
  add_result "$GROUP_MODULE_06" "GNU timeout installed" "Failed" "Install GNU coreutils; required for bounded ACA operations" "https://www.gnu.org/software/coreutils/"
fi

show_progress "GNU realpath installation"
if command -v realpath >/dev/null 2>&1 && REALPATH_VERSION="$(realpath --version 2>/dev/null)" &&
  [[ "$REALPATH_VERSION" == *"GNU coreutils"* ]] && realpath -m -- . >/dev/null 2>&1; then
  add_result "$GROUP_MODULE_06" "GNU realpath installed" "Pass" "${REALPATH_VERSION%%$'\n'*}; -m supported" ""
else
  add_result "$GROUP_MODULE_06" "GNU realpath installed" "Failed" "Install GNU coreutils; cleanup.sh requires realpath -m for safe path validation" "https://www.gnu.org/software/coreutils/"
fi

show_progress "cleanup filesystem utilities"
MISSING_CLEANUP_TOOLS=()
for tool in find sort sha256sum; do
  if ! command -v "$tool" >/dev/null 2>&1 ||
    ! TOOL_VERSION="$("$tool" --version 2>/dev/null)" || [[ "$TOOL_VERSION" != *GNU* ]]; then
    MISSING_CLEANUP_TOOLS+=("$tool")
  fi
done
if ((${#MISSING_CLEANUP_TOOLS[@]} == 0)); then
  add_result "$GROUP_MODULE_06" "Cleanup filesystem utilities" "Pass" "GNU find, sort and sha256sum are available" ""
else
  add_result "$GROUP_MODULE_06" "Cleanup filesystem utilities" "Failed" "Install GNU findutils/coreutils; missing or incompatible: ${MISSING_CLEANUP_TOOLS[*]}" "$MODULE_06_GUIDE"
fi

show_progress "sed for the optional preparation helper"
if command -v sed >/dev/null 2>&1 && sed -n '' </dev/null >/dev/null 2>&1; then
  add_result "$GROUP_MODULE_06" "sed for preparation helper" "Pass" "sed is available for optional quick-prepare.sh; kubectl is checked in Module 03" ""
else
  add_result "$GROUP_MODULE_06" "sed for preparation helper" "Failed" "Install sed before using the optional quick-prepare.sh helper" "$MODULE_06_GUIDE"
fi

print_group() {
  local group="$1"
  local index result_color has_failures=false

  printf '\n%b%s%b\n' "$BOLD" "$group" "$RESET"
  printf '%-40s | %-10s | %s\n' "Prerequisite" "Result" "Details"
  printf '%-40s-+-%-10s-+-%s\n' "----------------------------------------" "----------" "----------------------------------------"

  for index in "${!ITEMS[@]}"; do
    [[ "${RESULT_GROUPS[$index]}" == "$group" ]] || continue
    case "${RESULTS[$index]}" in
      Pass) result_color="$GREEN" ;;
      Skipped) result_color="$YELLOW" ;;
      *) result_color="$RED" ;;
    esac
    printf '%-40s | %b%-10s%b | %s\n' "${ITEMS[$index]}" "$result_color" "${RESULTS[$index]}" "$RESET" "${DETAILS[$index]}"
  done

  for index in "${!ITEMS[@]}"; do
    if [[ "${RESULT_GROUPS[$index]}" == "$group" && "${RESULTS[$index]}" == "Failed" ]]; then
      has_failures=true
      break
    fi
  done

  if $has_failures; then
    printf '\nFix suggestion:\n'
    for index in "${!ITEMS[@]}"; do
      [[ "${RESULT_GROUPS[$index]}" == "$group" && "${RESULTS[$index]}" == "Failed" ]] || continue
      if [[ "${ITEMS[$index]}" == "Workshop deployment permissions" && ${#MISSING_DEPLOYMENT_ACTIONS[@]} -gt 0 ]]; then
        for missing_action in "${MISSING_DEPLOYMENT_ACTIONS[@]}"; do
          printf -- '- Missing ARM action: %s\n' "$missing_action"
        done
        printf -- '- Permission guidance: %s\n' "${LINKS[$index]}"
      elif [[ "${ITEMS[$index]}" == "ACR remote build permissions" && ${#MISSING_ACR_BUILD_ACTIONS[@]} -gt 0 ]]; then
        for missing_action in "${MISSING_ACR_BUILD_ACTIONS[@]}"; do
          printf -- '- Missing ACR action: %s\n' "$missing_action"
        done
        printf -- '- Assign Contributor at registry scope, or an equivalent custom role: %s\n' "${LINKS[$index]}"
      else
        printf -- '- %s: %s\n' "${ITEMS[$index]}" "${LINKS[$index]}"
      fi
    done
  fi
}

print_group "$GROUP_COMMON"
print_group "$GROUP_MODULE_01"
print_group "$GROUP_MODULE_02"
print_group "$GROUP_MODULE_03"
print_group "$GROUP_MODULE_04"
print_group "$GROUP_MODULE_06"

FAILED_COUNT=0
SKIPPED_COUNT=0
START_BLOCKER_COUNT=0
for result in "${RESULTS[@]}"; do
  [[ "$result" == "Failed" ]] && ((FAILED_COUNT += 1))
  [[ "$result" == "Skipped" ]] && ((SKIPPED_COUNT += 1))
done

for index in "${!RESULTS[@]}"; do
  if [[ "${RESULTS[$index]}" == "Failed" ]] &&
    [[ "${RESULT_GROUPS[$index]}" == "$GROUP_COMMON" || "${RESULT_GROUPS[$index]}" == "$GROUP_MODULE_01" ]]; then
    ((START_BLOCKER_COUNT += 1))
  fi
done

printf '\nSummary: %b%d passed%b, %b%d skipped%b, %b%d failed%b\n' \
  "$GREEN" "$((${#RESULTS[@]} - FAILED_COUNT - SKIPPED_COUNT))" "$RESET" \
  "$YELLOW" "$SKIPPED_COUNT" "$RESET" \
  "$RED" "$FAILED_COUNT" "$RESET"

if ((START_BLOCKER_COUNT > 0)); then
  printf '%bWorkshop readiness: Not ready to start. Resolve the failed Common and Module 01 prerequisite(s) above.%b\n' "$RED" "$RESET"
else
  printf '%bWorkshop readiness: Ready to start.%b\n' "$GREEN" "$RESET"
fi

for group in "$GROUP_MODULE_02" "$GROUP_MODULE_03" "$GROUP_MODULE_04" "$GROUP_MODULE_06"; do
  group_has_failures=false
  for index in "${!RESULTS[@]}"; do
    if [[ "${RESULT_GROUPS[$index]}" == "$group" && "${RESULTS[$index]}" == "Failed" ]]; then
      group_has_failures=true
      break
    fi
  done
  if $group_has_failures; then
    printf '%bModule notice: Resolve the failed %s prerequisite(s) before starting that module.%b\n' "$YELLOW" "$group" "$RESET"
  fi
done

if ((SKIPPED_COUNT > 0)); then
  printf '%bModule notice: Re-run after Module 01 to validate the skipped ACR permission before Module 03.%b\n' "$YELLOW" "$RESET"
fi

printf 'Module 06: follow its guide to reuse earlier resources; this checker does not repeat resource discovery or permission checks for that module.\n'
printf 'Preflight does not verify secrets, model/Blob calls or live Agent health. Follow the Module 06 deployment and business-flow checks.\n'

if ((START_BLOCKER_COUNT > 0)) || { $STRICT && ((FAILED_COUNT + SKIPPED_COUNT > 0)); }; then
  exit 1
fi
exit 0