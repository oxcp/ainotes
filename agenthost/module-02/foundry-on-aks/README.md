# Module 2 - Option 2: Foundry Hosted Agent on AKS

[中文](README_CN.md) | [English](README.md)

Create a Foundry BYO-AKS environment using module-01's shared resources and the agent source in `../agent-src`. The Foundry account and project are separate from module-01's account and project.

> **Preview / charges:** Foundry hosted agents on customer-managed AKS are in preview. Running with `--apply` or `APPLY=true` creates billable resources, a model deployment and an agent.

## Architecture and defaults

| Component | Configuration |
| --- | --- |
| Resource group | Existing module-01 resource group `rg-agenthost-workshop` |
| Region | `westus3` by default; must match the shared VNet and AKS |
| VNet | Existing `sboxvnet-<SN>` (`10.40.0.0/16`); AKS uses `foundry-aks-subnet` (`10.40.4.0/22`); private endpoint uses `private-link-subnet` (`10.40.1.0/24`) |
| AKS | `aks-foundry-aks-<SN>`; Kubernetes `1.36.3`, Azure CNI Overlay, Azure network policy, managed identity, Entra authentication / Azure RBAC, OIDC, Workload Identity |
| System node pool | One `Standard_D4ds_v5` node |
| Agent node pool | One `Standard_D8as_v5` node; User mode, Azure Linux, `KataVmIsolation`, label `agents.ai.azure.com/sandbox-node=true` |
| Pod / service ranges | `10.244.0.0/16` / `10.81.0.0/16`; DNS service IP `10.81.0.10` |
| Session snapshot storage | Dedicated `stfaks<SN>` (StorageV2, Standard LRS, Hot, HTTPS, TLS 1.2, no shared keys, no anonymous blobs, no HNS, public networking disabled; Azure Storage disallows `-`) |
| Storage networking | New Blob Private Endpoint `pe-stfaks<SN>-blob` and DNS zone group using module-01's existing private DNS zone and VNet link |
| ACR | Existing module-01 registry; kubelet receives AcrPull |
| Foundry | New account `foundry-aks-<SN>` and `agent-project` connected to this AKS and hosting / snapshot resources; `gpt-5.4-mini` and the shared hosted-agent code |
| APIM | Existing module-01 APIM; new API `/foundry-aks` and backend point to the new project; module-01's `/foundry` API is unchanged |
| Telemetry | Application Insights is not created by this module |

Resource names use module-01's `deploymentSN` (`<SN>`) suffix (`aks-foundry-aks-<SN>`, `foundry-aks-<SN>`, `id-foundry-aks-hosting-<SN>`, `id-foundry-aks-snapshots-<SN>`, `stfaks<SN>`, `pe-stfaks<SN>-blob`), consistent with the rest of the workshop. AKS also creates its own node resource group. Keep the same subscription, resource group, location and azd environment on reruns. Reruns reuse this module's cluster and sandbox pool and validate their critical settings; they do not upgrade existing pools. Do not point the module at unrelated resources or repurpose an existing azd environment. Version and VM defaults follow the current Foundry prerequisites; regional SKU capacity, quotas and preview access still need verification.

### Identity boundaries

| Identity | Role / scope |
| --- | --- |
| AKS control-plane UAMI | Existing module-01 UAMI; Network Contributor on `foundry-aks-subnet` |
| Hosting management UAMI | Reader and Kubernetes Extension Contributor on AKS; Managed Identity Federated Identity Credential Contributor on the snapshot workload UAMI |
| Snapshot workload UAMI | Storage Blob Data Contributor on the snapshot storage account |
| AKS kubelet identity | AcrPull on the shared ACR |
| Project identity | AcrPull on the shared ACR |
| Deployment principal | Foundry Project Manager on the project; AcrPush and Container Registry Tasks Contributor on ACR |
| Agent instance identity | Sends an Entra token to APIM; no account-level model role is assigned by this script |
| APIM system-assigned identity | Cognitive Services OpenAI User and Foundry User on the new Foundry account |

Foundry installs and maintains its extension and federated credentials. Do not manually create snapshot service accounts or alter Foundry-managed Kubernetes resources. The snapshot identity is **not** an application or agent identity.

## Prerequisites

- Linux/WSL Bash 4+ with `jq` 1.6+; Azure CLI **2.80.0+**, Azure Developer CLI **1.41.0+**, Git; Bicep available through `az bicep`. On Windows, PowerShell 7 invokes the same Bash script through WSL; install and sign in to the tools inside WSL.
- `kubectl` and Azure `kubelogin` for post-provisioning checks.
- Subscription-level **Owner**, or **Contributor + Role Based Access Control Administrator**, including permission to register resource providers.
- Module-01 is deployed in the chosen subscription and resource group, with the original `deploymentSN` tag and default resource names. This module reuses its VNet, UAMI, ACR, Blob DNS zone and APIM.
- AKS / Foundry in the **same subscription and region**, and snapshot storage in the same subscription.
- Sufficient regional VM-family quota and capacity for both node pools and `gpt-5.4-mini` GlobalStandard capacity 50. Verify the Kubernetes version and model are available in the chosen region.
- Sign in to `az` and `azd` as the same principal in the same Entra tenant. The script explicitly selects the supplied subscription for Azure CLI. For a service principal, set `AZURE_DEPLOYER_OBJECT_ID` and `AZURE_DEPLOYER_PRINCIPAL_TYPE=ServicePrincipal`.

For an existing module-01 deployment without `foundry-aks-subnet`, first inspect the VNet and ensure `10.40.4.0/22` does not overlap an existing subnet or other network. Then add only the missing subnet:

```bash
RESOURCE_GROUP='rg-agenthost-workshop'
SN="$(az group show --name "$RESOURCE_GROUP" --query tags.deploymentSN --output tsv)"
az network vnet subnet list --resource-group "$RESOURCE_GROUP" --vnet-name "sboxvnet-$SN" --output table
az network vnet subnet create \
    --resource-group "$RESOURCE_GROUP" \
    --vnet-name "sboxvnet-$SN" \
    --name foundry-aks-subnet \
    --address-prefixes 10.40.4.0/22
```

New module-01 deployments already include this subnet. Do not recreate the shared VNet or resource group.

Run once in Linux/WSL Bash:

```bash
az login
azd auth login
az extension add --name aks-preview --upgrade
azd extension install microsoft.foundry --source azd
azd extension install azure.ai.agents
az extension show --name aks-preview --output table
azd extension list
```

The script registers the resource providers, including `Microsoft.KubernetesConfiguration`, before provisioning. **No additional AKS feature registration is required for the GA `KataVmIsolation` runtime used here.** `KataVMIsolationV2Preview` is only for the optional v2 runtime, which this module neither enables nor requires. Do not register obsolete preview flags from older sandbox tutorials.

## Provision

Run the following commands from this directory in Linux or WSL.

[setup.sh](setup.sh) uses **explicit argument > environment variable > built-in default**. Unset or empty environment variables fall back to the defaults below. Subscription ID defaults to the current Azure CLI subscription (resolved via `az account show`), so you do not need to set `AZURE_SUBSCRIPTION_ID`; pass `--subscription-id` only if you want to target a different subscription. These are process environment variables, not values automatically loaded from an azd `.env` file.

| Bash option | Environment variable | Default |
| --- | --- | --- |
| `--subscription-id` | `AZURE_SUBSCRIPTION_ID` | Current Azure CLI subscription |
| `--resource-group` | `AZURE_RESOURCE_GROUP` | `rg-agenthost-workshop` |
| `--location` | `AZURE_LOCATION` | `westus3` |
| `--kubernetes-version` | `KUBERNETES_VERSION` | `1.36.3` |
| `--system-node-vm-size` | `SYSTEM_NODE_VM_SIZE` | `Standard_D4ds_v5` |
| `--sandbox-node-vm-size` | `SANDBOX_NODE_VM_SIZE` | `Standard_D8as_v5` |
| `--environment-name` | `AZURE_ENV_NAME` | `foundry-on-aks` |
| `--apply` / `--no-apply` | `APPLY` | `false` |

`APPLY` accepts `true` or `false` (case-insensitive). Explicit `--no-apply` forces preview even if `APPLY=true`. With no apply argument or environment setting, the script only prints the configuration and makes no Azure calls.

The script creates or selects the azd environment, binds the new project, and sets the model name and dedicated APIM URL before deploying. `MODEL_ROUTING` is fixed to `gateway` in this module.

```bash
# Preview without calling Azure.
bash ./setup.sh

export AZURE_RESOURCE_GROUP='rg-agenthost-workshop'
export AZURE_LOCATION='westus3'
bash ./setup.sh --apply

# Explicit arguments take priority over the exported values.
bash ./setup.sh --no-apply --location westus3
bash ./setup.sh --help
```

Environment-only configuration is also supported:

```bash
APPLY=true bash ./setup.sh
```

Optional overrides:

```bash
bash ./setup.sh --apply \
    --subscription-id '<subscription-id>' \
    --resource-group 'rg-agenthost-workshop' \
    --location 'westus3' \
    --kubernetes-version '1.36.3' \
    --system-node-vm-size 'Standard_D4ds_v5' \
    --sandbox-node-vm-size 'Standard_D8as_v5' \
    --environment-name 'foundry-on-aks'
```

For Windows PowerShell users, [setup.ps1](setup.ps1) remains available and delegates to Bash in WSL (automatically resolving the current Azure CLI subscription by default); for example, `.\setup.ps1 -Apply`.

Execution order:

1. Verify the module-01 resource group, tag, VNet, subnet and region; register providers.
2. Deploy [resources.bicep](resources.bicep): reuse the shared VNet, cluster UAMI, ACR and DNS; create hosting and snapshot UAMIs, dedicated snapshot storage, Blob Private Endpoint and subnet-scoped network permission.
3. Invoke [provision_aks.sh](provision_aks.sh) with `foundry-aks-subnet` and the shared UAMI. Reuse an existing module-owned cluster / pool on reruns. Require `Succeeded`, the hosting label, federation, network policy and Azure Linux Kata node image `AKSAzureLinux-V3katagen2-202608.14.0` or later.
4. Deploy [hosting-permissions.bicep](hosting-permissions.bicep) before Foundry onboarding.
5. Deploy [foundry.bicep](foundry.bicep) to create the account with immutable AKS hosting configuration. An existing account must already be `Succeeded` and have the same hosting configuration, or the script stops; it is not redeployed. Deploy [foundry-project.bicep](foundry-project.bicep) for the model, project, project identity's ACR role and project ACR connection.
6. Deploy [apim-gateway.bicep](apim-gateway.bicep): add the separate API/backend and grant the shared APIM's system identity inference roles on the new account.
7. Grant deployer permissions, create/select the azd environment, bind the project, set the gateway URL and model, and run `azd deploy --no-prompt`. RBAC can take several minutes to propagate.

The request path is Agent → `https://<apim-name>.azure-api.net/foundry-aks/openai/v1/responses` → new Foundry project → model. The API policy follows module-01: it validates the tenant issuer, then APIM authenticates to Foundry with its system-assigned identity. **It does not constrain the JWT audience or caller identity**; tighten those checks before production. It is separate from the optional native AI Gateway policy in `../ai-gateway-inbound-policy.xml`.

Native-command failures stop the script. If RBAC propagation delays cause onboarding to fail, wait and rerun with the same arguments; do not delete resources or switch identities as a workaround. Local azd state stays in ignored `.azure/`.

## Target the Foundry project and deploy the agent

Running `setup.sh --apply` automatically performs the `azd` project binding, environment variable configuration, and deployment steps below. If you provisioned AKS, the Foundry account/project, the model, and the APIM API separately (for example via the Azure portal or step-by-step Bicep deployments), or need to reconfigure and deploy the agent independently, run the following steps from this directory.

### 1. Target the Foundry account and project

Create or select the `azd` environment for this module, then bind the workspace to the project under the target Foundry account connected to AKS (see [Provision Foundry and connect it to AKS](https://learn.microsoft.com/en-us/azure/foundry/agents/quickstarts/quickstart-hosted-agent-own-aks?tabs=portal#provision-foundry-and-connect-it-to-aks)):

```bash
# Create a new environment on first run; use `azd env select foundry-on-aks` if it already exists
azd env new foundry-on-aks \
    --subscription "<subscription-id>" \
    --location "<aks-cluster-region>"

azd ai project add --project-id "<foundry-project-resource-id>"
```

`<foundry-project-resource-id>` uses the format:

```text
/subscriptions/<subscription-id>/resourceGroups/<resource-group>/providers/Microsoft.CognitiveServices/accounts/foundry-aks-<SN>/projects/agent-project
```

> `services.ai-project` in [azure.yaml](azure.yaml) already omits the `agentHosting` block because the AKS hosting connection is configured when the Foundry account is created.

### 2. Set azd environment variables for the agent

Before running `azd deploy`, set the two environment variables referenced by [azure.yaml](azure.yaml) using `azd env set`:

- `AI_MODEL_DEPLOYMENT_NAME`: The deployment name used when deploying the Foundry model (defaults to `gpt-5.4-mini` in this module).
- `APIM_GATEWAY_URL`: The endpoint of the newly added API in APIM (`https://<apim-name>.azure-api.net/foundry-aks`, which defaults to `https://apim-agenthost-<SN>.azure-api.net/foundry-aks` in this module).

```bash
azd env set AI_MODEL_DEPLOYMENT_NAME "<model-deployment-name>"
azd env set APIM_GATEWAY_URL "https://<apim-name>.azure-api.net/foundry-aks"
```

### 3. Deploy and test the hosted agent

After targeting the project and setting the environment variables, build and deploy the hosted agent, check its status, and invoke it (see [Deploy and test the sample agent on Foundry](https://learn.microsoft.com/en-us/azure/foundry/agents/quickstarts/quickstart-hosted-agent-own-aks?tabs=azd#deploy-and-test-the-sample-agent-on-foundry)):

```bash
# Build the image and deploy the hosted agent
azd deploy

# Check hosted-agent status and confirm the JSON output includes instance_identity.principal_id
azd ai agent show --output json

# Check agent readiness and diagnostics (diagnostics do not test model invocation)
azd ai agent doctor
```

> **Model access note:** This module defaults to `MODEL_ROUTING="gateway"`, so the agent calls models through APIM (`/foundry-aks`) and APIM authenticates to the new Foundry account with its system-assigned identity; you do not need to assign a model role to `instance_identity.principal_id`. If you switch to direct Foundry calls instead of routing through APIM, assign **Cognitive Services OpenAI User** to `instance_identity.principal_id` on the model-hosting Foundry account per the official quickstart.

Once RBAC has propagated and `azd ai agent doctor` reports no blocking failures, run a multi-turn invocation test and inspect the logs:

```bash
azd ai agent invoke --new-session "Remember the test word ORCHID. Reply with a brief acknowledgment."
azd ai agent invoke "What test word did I ask you to remember?"

# Inspect system and console logs using the session ID returned above
azd ai agent monitor --session-id "<session-id>" --type system --tail 100
azd ai agent monitor --session-id "<session-id>" --type console --tail 100
```

The second reply should include `ORCHID`, confirming that the agent is running on AKS and that the Foundry session preserved conversation context.

## Networking boundary

**This is not an end-to-end private Foundry deployment.** Snapshot access is private-only, but Foundry API access, the Foundry router load balancer, AKS API access and ACR use public endpoints. This baseline does not configure Foundry VNet injection, ACR Private Link, custom NSGs, a firewall or deny-by-default egress.

- AKS-to-storage resolves through the Blob private DNS zone and stays on Private Link. Storage trusted-services bypass is deliberately not used.
- For the public Foundry router, allow TCP 443 from `AzureMachineLearning` (or its regional service tag); East US 2 / Sweden Central use `AzureCloud` instead. Inspect the router's `service.beta.kubernetes.io/azure-allowed-service-tags` annotation; do not place a TLS-terminating proxy in front.
- Standard AKS outbound connectivity must remain available. If adding a firewall, allow the AKS-required destinations, Kubernetes extension endpoints, MCR, the shared ACR, APIM, Entra endpoints, regional system-log storage, Application Insights and required Foundry / model / tool endpoints. Check the regional system-log storage endpoint in the official network guide below.
- Do not block intra-subnet communication, Azure DNS `168.63.129.16`, or IMDS `169.254.169.254`. Do not TLS-inspect AKS control-plane, MCR or Entra sign-in endpoints.
- A future private-ingress deployment must configure a `/27` or larger subnet delegated to `Microsoft.App/environments` and Foundry network injection **at account creation time**. It is not achieved by merely adding storage Private Link. Review the documented regional networking limitations first.

## Validate in Azure

Provisioning success alone does not establish that an agent can invoke a model. After provisioning, inspect `azd show`, then get AKS credentials into a dedicated file (avoid replacing your normal kubeconfig):

```bash
aks_id="$(azd env get-value AKS_RESOURCE_ID)"
aks_name="${aks_id##*/}"
resource_group="$(azd env get-value AZURE_RESOURCE_GROUP)"
subscription_id="$(azd env get-value AZURE_SUBSCRIPTION_ID)"
export KUBECONFIG="$PWD/.azure/foundry-aks-kubeconfig"
az aks get-credentials --subscription "$subscription_id" --resource-group "$resource_group" \
    --name "$aks_name" --file "$KUBECONFIG"
kubelogin convert-kubeconfig -l azurecli
kubectl get nodes -l agents.ai.azure.com/sandbox-node=true
kubectl get runtimeclass kata-vm-isolation
kubectl -n foundry-system get svc foundry-router -o yaml
kubectl -n foundry-system get pods
```

Require Ready sandbox nodes, the Kata runtime class, healthy Foundry system pods and an assigned router load balancer IP. A cluster operator may need an AKS Azure RBAC read/admin role to run these checks; onboarding permissions do not automatically grant Kubernetes access.

From a VNet-connected host, confirm `<storage-name>.blob.core.windows.net` resolves to the Blob endpoint's private IP. Inspect the private endpoint connection approval and DNS zone group in Azure. Do not enable storage public access to bypass DNS or routing failures.

After RBAC propagates, run `azd ai agent invoke --new-session "Remember the test word ORCHID. Reply with a brief acknowledgment."`. Check the agent logs and APIM diagnostics to confirm the request used `/foundry-aks` and reached the new project; provisioning success alone does not prove this.

## Costs and cleanup

Local checks (no Azure resources created):

```bash
az bicep build --file ./resources.bicep --stdout > /dev/null
az bicep build --file ./hosting-permissions.bicep --stdout > /dev/null
az bicep build --file ./foundry.bicep --stdout > /dev/null
az bicep build --file ./foundry-project.bicep --stdout > /dev/null
az bicep build --file ./apim-gateway.bicep --stdout > /dev/null
```

Linux Bash checks (mocked Azure commands, no deployment):

```bash
bash -n ./setup.sh ./provision_aks.sh ./cleanup.sh
python3 -m unittest discover -s tests -p 'test_module02_foundry_aks.py'
```

AKS, both VM pools, load balancers, snapshot storage, Private Endpoint, shared ACR/APIM and model use incur charges. Use your organization's approved deletion process. `azd down` alone does **not** clean up resources created outside azd. The resource group and shared resources also serve other modules: do not delete them as module cleanup.

To remove only this module's dedicated resources (Foundry account `foundry-aks-<SN>` delete + permanent purge, dedicated APIM API/backend, AKS cluster `aks-foundry-aks-<SN>`, UAMIs `id-foundry-aks-hosting-<SN>` / `id-foundry-aks-snapshots-<SN>`, Private Endpoint `pe-stfaks<SN>-blob`, and dedicated snapshot storage `stfaks<SN>`) while preserving module-01's shared resources:

```bash
# Preview resolved resources without deleting anything.
bash ./cleanup.sh

# Execute deletions and permanent Foundry account purge.
bash ./cleanup.sh --apply
```

## Official references

- [BYO-AKS quickstart](https://learn.microsoft.com/en-us/azure/foundry/agents/quickstarts/quickstart-hosted-agent-own-aks?tabs=azd)
- [Manually prepared hosting resources](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/manually-prepare-hosted-agent-own-aks-resources?tabs=powershell)
- [Prerequisites, versions and identities](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/hosted-agent-own-aks-prerequisites)
- [Network and firewall rules](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/byo-aks-network-and-firewall-rules)
- [Feature availability and regional limitations](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks-feature-availability)
- [AKS Pod sandboxing and optional v2 feature registration](https://learn.microsoft.com/en-us/azure/aks/use-pod-sandboxing)
- [Azure CNI Overlay](https://learn.microsoft.com/en-us/azure/aks/azure-cni-overlay)
- [AKS Workload Identity / OIDC](https://learn.microsoft.com/en-us/azure/aks/workload-identity-deploy-cluster)
- [AKS managed Entra integration](https://learn.microsoft.com/en-us/azure/aks/enable-authentication-microsoft-entra-id)
- [ACR reuse and build permissions](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/deploy-hosted-agent-private-azure-container-registry)
- [Storage Private Endpoints](https://learn.microsoft.com/en-us/azure/storage/common/storage-private-endpoints)
