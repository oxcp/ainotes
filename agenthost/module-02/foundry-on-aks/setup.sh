#!/usr/bin/env bash
set -euo pipefail

# Configuration: explicit arguments override environment variables and defaults.
SUBSCRIPTION_ID="${AZURE_SUBSCRIPTION_ID:-}"
RESOURCE_GROUP="${AZURE_RESOURCE_GROUP:-rg-agenthost-workshop}"
LOCATION="${AZURE_LOCATION:-}"
KUBERNETES_VERSION="${KUBERNETES_VERSION:-1.36.3}"
SYSTEM_NODE_VM_SIZE="${SYSTEM_NODE_VM_SIZE:-Standard_D4ds_v7}"
SANDBOX_NODE_VM_SIZE="${SANDBOX_NODE_VM_SIZE:-Standard_D8ds_v7}"
ENVIRONMENT_NAME="${AZURE_ENV_NAME:-foundry-on-aks}"
APPLY="${APPLY:-false}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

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
Usage: bash setup.sh [options]
  --subscription-id ID       AZURE_SUBSCRIPTION_ID (default: current Azure CLI subscription)
  --resource-group NAME      AZURE_RESOURCE_GROUP
  --location REGION          AZURE_LOCATION (default: location of the target resource group)
  --kubernetes-version VER   KUBERNETES_VERSION
  --system-node-vm-size SKU  SYSTEM_NODE_VM_SIZE
  --sandbox-node-vm-size SKU SANDBOX_NODE_VM_SIZE
  --environment-name NAME    AZURE_ENV_NAME
  --apply                    Provision resources (APPLY=true)
  --no-apply                 Preview only (overrides APPLY)
  --help                     Show help
Priority: command-line argument > environment variable > built-in default.
APPLY accepts true or false (case-insensitive); defaults to false.
USAGE
}

while (( $# > 0 )); do
    case "$1" in
        --apply)
            APPLY=true
            shift
            ;;
        --no-apply)
            APPLY=false
            shift
            ;;
        --help)
            usage
            exit 0
            ;;
        --subscription-id|--resource-group|--location|--kubernetes-version|--system-node-vm-size|--sandbox-node-vm-size|--environment-name)
            (( $# >= 2 )) || fail "Missing value for $1."
            [[ -n "$2" && "$2" != --* ]] || fail "Missing value for $1."
            case "$1" in
                --subscription-id) SUBSCRIPTION_ID="$2" ;;
                --resource-group) RESOURCE_GROUP="$2" ;;
                --location) LOCATION="$2" ;;
                --kubernetes-version) KUBERNETES_VERSION="$2" ;;
                --system-node-vm-size) SYSTEM_NODE_VM_SIZE="$2" ;;
                --sandbox-node-vm-size) SANDBOX_NODE_VM_SIZE="$2" ;;
                --environment-name) ENVIRONMENT_NAME="$2" ;;
            esac
            shift 2
            ;;
        *)
            fail "Unknown option: $1. Use --help."
            ;;
    esac
done

if [[ -n "$LOCATION" ]]; then
    [[ "$LOCATION" =~ ^[a-z0-9]+$ ]] || fail 'Location must be a lowercase Azure region code.'
fi
[[ "$KUBERNETES_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail 'Kubernetes version must be major.minor.patch.'
[[ "$ENVIRONMENT_NAME" =~ ^[a-zA-Z0-9][a-zA-Z0-9-]{0,62}$ ]] || fail 'Invalid azd environment name.'
APPLY="${APPLY,,}"
[[ "$APPLY" == true || "$APPLY" == false ]] || fail 'APPLY must be true or false.'

cat <<PLAN
Subscription: ${SUBSCRIPTION_ID:-<current Azure CLI subscription>}
Resource group: $RESOURCE_GROUP
Region: ${LOCATION:-<from resource group $RESOURCE_GROUP>}
Kubernetes: $KUBERNETES_VERSION
System pool: $SYSTEM_NODE_VM_SIZE (1 node)
Sandbox pool: $SANDBOX_NODE_VM_SIZE (1 node, AzureLinux / KataVmIsolation)
Environment: $ENVIRONMENT_NAME
Reuse module-01 VNet, foundry-aks-subnet, cluster identity, ACR, DNS and APIM.
Create AKS, dedicated snapshot storage and identities, a separate Foundry account,
project and model, and a dedicated APIM API/backend for the agent.
Foundry, APIM and ACR use public endpoints; snapshot storage is private-only.
PLAN

if [[ "$APPLY" == false ]]; then
    echo 'Preview only. Use --apply to provision billable resources.'
    exit 0
fi

start_epoch="$(date +%s)"
start_timestamp="$(date '+%Y-%m-%d %H:%M:%S %Z')"
echo "Started at: $start_timestamp"

for tool in az azd jq; do
    command -v "$tool" >/dev/null 2>&1 || fail "Required tool not found: $tool."
done

if [[ -z "${SUBSCRIPTION_ID//[[:space:]]/}" ]]; then
    SUBSCRIPTION_ID="$(az account show --query id --output tsv 2>/dev/null | tr -d '\r\n' || true)"
fi
[[ -n "${SUBSCRIPTION_ID//[[:space:]]/}" ]] \
    || fail "Specify --subscription-id, set AZURE_SUBSCRIPTION_ID, or sign in with 'az login'."

cd "$SCRIPT_DIR"

# Reuse the module-01 resource group and its shared infrastructure.
az account set --subscription "$SUBSCRIPTION_ID"
group="$(az group show --name "$RESOURCE_GROUP" --output json)" \
    || fail "Module-01 resource group $RESOURCE_GROUP was not found."
if [[ -z "${LOCATION//[[:space:]]/}" ]]; then
    LOCATION="$(jq -er '.location | strings | select(length > 0)' <<< "$group")" \
        || fail "Could not determine location from resource group $RESOURCE_GROUP."
    echo "Resolved location from resource group '$RESOURCE_GROUP': $LOCATION"
fi
[[ "$LOCATION" =~ ^[a-z0-9]+$ ]] || fail 'Location must be a lowercase Azure region code.'
deployment_sn="$(jq -er '.tags.deploymentSN | strings | select(test("^[a-z0-9]+$"))' <<< "$group")" \
    || fail 'The module-01 resource group must have a valid deploymentSN tag.'
vnet_name="sboxvnet-$deployment_sn"
vnet_location="$(az network vnet show \
    --resource-group "$RESOURCE_GROUP" \
    --name "$vnet_name" \
    --query location \
    --output tsv)"
[[ "$vnet_location" == "$LOCATION" ]] \
    || fail "The shared VNet is in $vnet_location, not $LOCATION. Use the module-01 region."
az network vnet subnet show \
    --resource-group "$RESOURCE_GROUP" \
    --vnet-name "$vnet_name" \
    --name foundry-aks-subnet \
    --output none \
    || fail 'foundry-aks-subnet is missing. Follow the existing-deployment instructions in README.'

for provider in \
    Microsoft.ContainerService Microsoft.Network Microsoft.Storage \
    Microsoft.ManagedIdentity Microsoft.ContainerRegistry \
    Microsoft.CognitiveServices Microsoft.KubernetesConfiguration \
    Microsoft.Insights Microsoft.OperationalInsights; do
    az provider register --namespace "$provider" --wait
done

deployment="$(az deployment group create \
    --resource-group "$RESOURCE_GROUP" \
    --name foundry-aks-resources \
    --template-file "$SCRIPT_DIR/resources.bicep" \
    --parameters "location=$LOCATION" "deploymentSN=$deployment_sn" \
    --output json)"

output_value() {
    jq -er --arg key "$1" '.properties.outputs[$key].value | strings | select(length > 0)' <<< "$deployment"
}

aks_name="$(output_value aksName)"
aks_subnet_id="$(output_value aksSubnetId)"
cluster_identity_id="$(output_value clusterIdentityId)"
hosting_identity_id="$(output_value hostingIdentityId)"
workload_identity_id="$(output_value workloadIdentityId)"
storage_account_id="$(output_value storageAccountId)"
acr_id="$(output_value acrId)"
acr_endpoint="$(output_value acrEndpoint)"

clusters="$(az aks list --resource-group "$RESOURCE_GROUP" --output json)"
if jq -e --arg name "$aks_name" 'any(.[]; .name == $name)' <<< "$clusters" >/dev/null; then
    existing_cluster="$(az aks show --resource-group "$RESOURCE_GROUP" --name "$aks_name" --output json)"
    jq -e --arg identity "$cluster_identity_id" --arg subnet "$aks_subnet_id" '
        any(.identity.userAssignedIdentities | keys[]; ascii_downcase == ($identity | ascii_downcase))
        and any(.agentPoolProfiles[]; .mode == "System" and
            (.vnetSubnetId | ascii_downcase) == ($subnet | ascii_downcase))
    ' <<< "$existing_cluster" >/dev/null \
        || fail "Existing AKS cluster does not use this module's cluster identity and subnet; refusing to modify it."
fi

AZURE_SUBSCRIPTION_ID="$SUBSCRIPTION_ID" RESOURCE_GROUP="$RESOURCE_GROUP" \
    AZURE_LOCATION="$LOCATION" AKS_NAME="$aks_name" KUBERNETES_VERSION="$KUBERNETES_VERSION" \
    SYSTEM_NODE_VM_SIZE="$SYSTEM_NODE_VM_SIZE" SANDBOX_NODE_VM_SIZE="$SANDBOX_NODE_VM_SIZE" \
    AKS_SUBNET_ID="$aks_subnet_id" AKS_CLUSTER_IDENTITY_ID="$cluster_identity_id" \
    bash "$SCRIPT_DIR/provision_aks.sh" --apply

# Validate hosting compatibility before granting access or onboarding Foundry.
cluster="$(az aks show --resource-group "$RESOURCE_GROUP" --name "$aks_name" --output json)"
pool="$(az aks nodepool show --resource-group "$RESOURCE_GROUP" --cluster-name "$aks_name" --name sandbox --output json)"

jq -e '.provisioningState == "Succeeded"' <<< "$cluster" >/dev/null \
    || fail 'AKS must report Succeeded before Foundry provisioning.'
jq -e '.provisioningState == "Succeeded"' <<< "$pool" >/dev/null \
    || fail 'Sandbox pool must report Succeeded before Foundry provisioning.'
jq -e --arg location "$LOCATION" --arg identity "$cluster_identity_id" '
    .location == $location
    and .networkProfile.networkPlugin == "azure"
    and .networkProfile.networkPluginMode == "overlay"
    and (.networkProfile.networkPolicy | type == "string" and test("\\S") and . != "none")
    and .oidcIssuerProfile.enabled == true
    and .securityProfile.workloadIdentity.enabled == true
    and .aadProfile.enableAzureRbac == true
    and any(.identity.userAssignedIdentities | keys[]; ascii_downcase == ($identity | ascii_downcase))
' <<< "$cluster" >/dev/null \
    || fail 'Existing cluster does not match the required region, identity, networking, federation or Azure RBAC settings.'
jq -e --arg subnet "$aks_subnet_id" '
    .mode == "User" and .osSku == "AzureLinux"
    and .workloadRuntime == "KataVmIsolation"
    and (.count | type == "number" and . >= 1)
    and .nodeLabels["agents.ai.azure.com/sandbox-node"] == "true"
    and (.vnetSubnetId | ascii_downcase) == ($subnet | ascii_downcase)
' <<< "$pool" >/dev/null \
    || fail 'Sandbox pool does not meet the Foundry hosting requirements.'
jq -e '
    .nodeImageVersion
    | capture("^AKSAzureLinux-V3katagen2-(?<date>[0-9]{6})\\.(?<revision>[0-9]+)\\.(?<patch>[0-9]+)$")
    | [.date, .revision, .patch] | map(tonumber)
    | . >= [202608, 14, 0]
' <<< "$pool" >/dev/null \
    || fail 'Sandbox node image must be AKSAzureLinux-V3katagen2-202608.14.0 or later. Upgrade the node image before retrying.'

aks_id="$(jq -er '.id | strings | select(length > 0)' <<< "$cluster")"
kubelet_principal_id="$(jq -er '.identityProfile.kubeletidentity.objectId | strings | select(length > 0)' <<< "$cluster")"

# Hosting RBAC must exist before account creation.
az deployment group create \
    --resource-group "$RESOURCE_GROUP" \
    --name foundry-aks-permissions \
    --template-file "$SCRIPT_DIR/hosting-permissions.bicep" \
    --parameters \
        "aksName=$aks_name" \
        "hostingIdentityName=${hosting_identity_id##*/}" \
        "workloadIdentityName=${workload_identity_id##*/}" \
        "storageAccountName=${storage_account_id##*/}" \
        "acrName=${acr_id##*/}" \
        "kubeletPrincipalId=$kubelet_principal_id" \
    --output none

extract_arm_error_code() {
    local text="${1:-}"
    if [[ "$text" =~ Code:[[:space:]]*([^[:space:]]+) ]]; then
        printf '%s' "${BASH_REMATCH[1]}"
    elif [[ "$text" =~ \"code\"[[:space:]]*:[[:space:]]*\"([^\"]+)\" ]]; then
        printf '%s' "${BASH_REMATCH[1]}"
    fi
}

err_file="$(mktemp)"
trap 'rm -f "$err_file"' EXIT

account_name="foundry-aks-${deployment_sn}"
project_name="agent-project"
account_id="/subscriptions/$SUBSCRIPTION_ID/resourceGroups/$RESOURCE_GROUP/providers/Microsoft.CognitiveServices/accounts/$account_name"
accounts="$(az cognitiveservices account list --resource-group "$RESOURCE_GROUP" --output json)"
if jq -e --arg name "$account_name" 'any(.[]; (.name | ascii_downcase) == ($name | ascii_downcase))' <<< "$accounts" >/dev/null; then
    account="$(az rest --method get --url "${account_id}?api-version=2026-07-15-preview" --output json)"
    jq -e --arg aks "$aks_id" --arg hosting "$hosting_identity_id" \
        --arg workload "$workload_identity_id" --arg storage "$storage_account_id" '
        .properties.provisioningState == "Succeeded"
        and (.properties.agentHostingConfigurations | length) == 1
        and (.properties.agentHostingConfigurations[0] |
            .name == "default" and .hostingType == "ManagedCluster"
            and (.clusterResourceId | ascii_downcase) == ($aks | ascii_downcase)
            and (.hostingManagementIdentityResourceId | ascii_downcase) == ($hosting | ascii_downcase)
            and (.workloadIdentityResourceId | ascii_downcase) == ($workload | ascii_downcase)
            and (.storageAccountResourceId | ascii_downcase) == ($storage | ascii_downcase))
    ' <<< "$account" >/dev/null \
        || fail "Existing Foundry account $account_name is not Succeeded or has different immutable hosting settings. Inspect it; this script will not delete or repurpose it."
else
    account_created=false
    last_err=""
    for attempt in 1 2 3; do
        if last_err="$(az deployment group create \
            --resource-group "$RESOURCE_GROUP" \
            --name foundry-aks-account \
            --template-file "$SCRIPT_DIR/foundry.bicep" \
            --parameters "location=$LOCATION" "accountName=$account_name" \
                "aksId=$aks_id" "hostingIdentityId=$hosting_identity_id" \
                "workloadIdentityId=$workload_identity_id" "storageAccountId=$storage_account_id" \
            --output none 2>&1)"; then
            account_created=true
            break
        fi
        if (( attempt < 3 )); then
            err_code="$(extract_arm_error_code "$last_err")"
            if [[ -n "$err_code" ]]; then
                echo "Waiting on Foundry account deployment (${err_code}; attempt ${attempt}/3, retrying in 20s)..."
            else
                echo "Foundry account deployment failed (attempt ${attempt}/3); retrying in 20s..."
            fi
            sleep 20
        fi
    done
    if [[ "$account_created" != "true" ]]; then
        if [[ -n "$last_err" ]]; then
            echo "$last_err" >&2
        fi
        fail "Deployment 'foundry-aks-account' failed after 3 attempts."
    fi
    echo "Waiting 15s for newly created Foundry account '$account_name' to settle..."
    sleep 15
fi

# Retry foundry-aks-project to absorb transient preview RP 500s right after account creation/recreation.
foundry_deployment=""
last_err=""
project_url="https://management.azure.com${account_id}/projects/${project_name}?api-version=2026-03-01"
for attempt in 1 2 3; do
    if (( attempt > 1 )); then
        existing_project_state="$(az rest --method get --url "$project_url" \
            --query properties.provisioningState --output tsv 2>/dev/null | tr -d '\r\n' || true)"
        if [[ "$existing_project_state" == "Failed" ]]; then
            echo "Removing failed Foundry project '$project_name' before retry..."
            az rest --method delete --url "$project_url" --output none 2>/dev/null || true
            sleep 10
        fi
        echo "Retrying foundry-aks-project deployment (attempt ${attempt}/3)..."
    fi

    if foundry_deployment="$(az deployment group create \
        --resource-group "$RESOURCE_GROUP" \
        --name foundry-aks-project \
        --template-file "$SCRIPT_DIR/foundry-project.bicep" \
        --parameters "location=$LOCATION" "accountName=$account_name" "projectName=$project_name" \
            "acrName=${acr_id##*/}" "acrEndpoint=$acr_endpoint" \
        --output json 2>"$err_file")"; then
        break
    fi

    foundry_deployment=""
    last_err="$(cat "$err_file" 2>/dev/null || true)"
    if (( attempt < 3 )); then
        err_code="$(extract_arm_error_code "$last_err")"
        if [[ -n "$err_code" ]]; then
            echo "Waiting on Foundry project state (${err_code}; attempt ${attempt}/3, retrying in 20s)..."
        else
            echo "foundry-aks-project deployment failed (attempt ${attempt}/3); waiting 20s before retry..."
        fi
        sleep 20
    fi
done
if [[ -z "$foundry_deployment" ]]; then
    if [[ -n "$last_err" ]]; then
        echo "$last_err" >&2
    fi
    fail "Deployment 'foundry-aks-project' failed after 3 attempts."
fi

project_id="$(jq -er '.properties.outputs.projectId.value | strings | select(length > 0)' <<< "$foundry_deployment")"
project_principal_id="$(jq -er '.properties.outputs.projectPrincipalId.value | strings | select(length > 0)' <<< "$foundry_deployment")"

# Grant AcrPull to the project's system-assigned identity idempotently by principalId
# (avoids RoleAssignmentUpdateNotPermitted when recreating a same-named project).
project_acr_roles="$(az role assignment list --assignee-object-id "$project_principal_id" --scope "$acr_id" --include-inherited --output json)"
if ! jq -e 'any(.[]; (.roleDefinitionId | ascii_downcase | endswith("/7f951dda-4ed3-4680-a7ca-43fe172d538d")))' <<< "$project_acr_roles" >/dev/null; then
    az role assignment create --assignee-object-id "$project_principal_id" --assignee-principal-type ServicePrincipal \
        --role 7f951dda-4ed3-4680-a7ca-43fe172d538d --scope "$acr_id" --output none
fi

# Create a separate API and backend without altering module-01's existing API.
gateway_deployment=""
last_err=""
for attempt in 1 2 3; do
    if gateway_deployment="$(az deployment group create \
        --resource-group "$RESOURCE_GROUP" \
        --name foundry-aks-gateway \
        --template-file "$SCRIPT_DIR/apim-gateway.bicep" \
        --parameters "apimName=apim-agenthost-$deployment_sn" \
            "accountName=$account_name" "projectName=$project_name" \
        --output json 2>"$err_file")"; then
        break
    fi

    gateway_deployment=""
    last_err="$(cat "$err_file" 2>/dev/null || true)"
    if (( attempt < 3 )); then
        err_code="$(extract_arm_error_code "$last_err")"
        if [[ -n "$err_code" ]]; then
            echo "Waiting on APIM gateway deployment (${err_code}; attempt ${attempt}/3, retrying in 15s)..."
        else
            echo "foundry-aks-gateway deployment failed (attempt ${attempt}/3); waiting 15s before retry..."
        fi
        sleep 15
    fi
done
if [[ -z "$gateway_deployment" ]]; then
    if [[ -n "$last_err" ]]; then
        echo "$last_err" >&2
    fi
    fail "Deployment 'foundry-aks-gateway' failed after 3 attempts."
fi
gateway_url="$(jq -er '.properties.outputs.gatewayUrl.value | strings | select(length > 0)' <<< "$gateway_deployment")"

# azd and az must be signed in as the same principal, or provide its object ID.
deployer_id="${AZURE_DEPLOYER_OBJECT_ID:-}"
if [[ -z "$deployer_id" ]]; then
    deployer_id="$(az ad signed-in-user show --query id -o tsv)" \
        || fail 'Set AZURE_DEPLOYER_OBJECT_ID when signed in as a service principal.'
fi
[[ -n "$deployer_id" ]] || fail 'The deployer principal object ID is empty.'
deployer_type="${AZURE_DEPLOYER_PRINCIPAL_TYPE:-User}"
roles="$(az role assignment list --assignee-object-id "$deployer_id" --scope "$project_id" --include-inherited --output json)"
if ! jq -e 'any(.[]; (.roleDefinitionId | ascii_downcase | endswith("/eadc314b-1a2d-4efa-be10-5d325db5065e")))' <<< "$roles" >/dev/null; then
    az role assignment create --assignee-object-id "$deployer_id" --assignee-principal-type "$deployer_type" \
        --role eadc314b-1a2d-4efa-be10-5d325db5065e --scope "$project_id" --output none
fi
for role in 8311e382-0749-4cb8-b61a-304f252e45ec fb382eab-e894-4461-af04-94435c366c3f; do
    roles="$(az role assignment list --assignee-object-id "$deployer_id" --scope "$acr_id" --include-inherited --output json)"
    if ! jq -e --arg role "$role" 'any(.[]; (.roleDefinitionId | ascii_downcase | endswith("/" + $role)))' <<< "$roles" >/dev/null; then
        az role assignment create --assignee-object-id "$deployer_id" --assignee-principal-type "$deployer_type" \
            --role "$role" --scope "$acr_id" --output none
    fi
done
roles="$(az role assignment list --assignee-object-id "$deployer_id" --scope "$aks_id" --include-inherited --output json)"
if ! jq -e 'any(.[]; (.roleDefinitionId | ascii_downcase | endswith("/b1ff04bb-8a4e-4dc4-8eb5-8693973ce19b")))' <<< "$roles" >/dev/null; then
    az role assignment create --assignee-object-id "$deployer_id" --assignee-principal-type "$deployer_type" \
        --role b1ff04bb-8a4e-4dc4-8eb5-8693973ce19b --scope "$aks_id" --output none
fi

environments="$(azd env list --output json)"
environment_exists="$(jq -er --arg name "$ENVIRONMENT_NAME" 'any(.[]; .Name == $name) | tostring' <<< "$environments")"
if [[ "$environment_exists" == true ]]; then
    azd env select "$ENVIRONMENT_NAME"
else
    azd env new "$ENVIRONMENT_NAME" \
        --subscription "$SUBSCRIPTION_ID" \
        --location "$LOCATION" \
        --no-prompt
fi

azd ai project add --project-id "$project_id" --force --no-prompt
azd env set AZURE_SUBSCRIPTION_ID "$SUBSCRIPTION_ID"
azd env set AZURE_RESOURCE_GROUP "$RESOURCE_GROUP"
azd env set AZURE_LOCATION "$LOCATION"
azd env set AKS_RESOURCE_ID "$aks_id"
azd env set HOSTING_IDENTITY_RESOURCE_ID "$hosting_identity_id"
azd env set WORKLOAD_IDENTITY_RESOURCE_ID "$workload_identity_id"
azd env set STORAGE_ACCOUNT_RESOURCE_ID "$storage_account_id"
azd env set AZURE_CONTAINER_REGISTRY_RESOURCE_ID "$acr_id"
azd env set AZURE_CONTAINER_REGISTRY_ENDPOINT "$acr_endpoint"
azd env set AI_MODEL_DEPLOYMENT_NAME "gpt-5.4-mini"
azd env set APIM_GATEWAY_URL "$gateway_url"

end_epoch="$(date +%s)"
end_timestamp="$(date '+%Y-%m-%d %H:%M:%S %Z')"
elapsed_formatted="$(format_duration $(( end_epoch - start_epoch )))"

echo "Infrastructure provisioning and azd environment configuration completed."
echo "Configured APIM gateway URL: $gateway_url"
echo "Next step: stage ../agent-src to ./agent-src and run 'AZD_ALPHA_ENABLE_FOUNDRY_ACR_REUSE=true azd deploy --no-prompt' (see the 'Deploy the agent' section in README)."
echo 'RBAC propagation can take several minutes before agent deployment or invocation succeeds.'
echo "Started at   : $start_timestamp"
echo "Finished at  : $end_timestamp"
echo "Total elapsed: $elapsed_formatted"
