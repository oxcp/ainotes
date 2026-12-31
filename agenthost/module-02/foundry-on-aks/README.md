# Module 2 - Option 2: Foundry Hosted Agent on AKS (30 min)

> 🌐 语言 / Language: **English** | [中文](README_CN.md)

[⬆ Back to Module 2](../README.md)

## Overview

This guide walks through how to run a **Microsoft Foundry Hosted Agent on customer-managed Azure Kubernetes Service (BYO-AKS)**. The agent runs in a dedicated Azure Linux `KataVmIsolation` micro-VM sandbox node pool, while agent versions, endpoints, identity, and lifecycle continue to be managed by Microsoft Foundry.

Resource usage:
- Reuse module-01's shared resources (VNet/subnet, UAMI, ACR, Blob private DNS zone, and APIM)
- Create this module's dedicated Foundry account and project, AKS cluster, storage account, as well as the required managed identities and Private Link endpoint
- Reuse module-02's agent source code (the agent source in `../agent-src`)

> [!note]
> **Preview:** Foundry hosted agents on customer-managed AKS are in preview.
> - This module uses the GA `KataVmIsolation` runtime; **no additional AKS preview feature registration is required**.
> - `KataVMIsolationV2Preview` is only for the optional v2 runtime, which this module neither enables nor requires.

## Learning Objectives

- Configure an AKS cluster with an Azure Linux `KataVmIsolation` sandbox node pool, dedicated Private Link snapshot storage, and least-privilege hosting identities
- Create a separate Microsoft Foundry account and project connected to customer-managed AKS, with gateway routing through the shared APIM (`/foundry-aks`)
- Deploy the hosted agent (running on BYO-AKS) as a separate `azd` step and validate AKS sandbox nodes, `azd ai agent doctor` diagnostics, and multi-turn session invocation

---

## Architecture and defaults

| Component | Configuration |
| --- | --- |
| Resource group | Existing module-01 resource group `rg-agenthost-workshop` |
| Region | Automatically resolved from the module-01 resource group by default; must match the shared VNet and AKS |
| VNet | Existing `sboxvnet-<SN>` (`10.40.0.0/16`); AKS uses `foundry-aks-subnet` (`10.40.4.0/22`); private endpoint uses `private-link-subnet` (`10.40.1.0/24`) |
| AKS | `aks-foundry-aks-<SN>`; Kubernetes `1.36.3`, Azure CNI Overlay, Azure network policy, managed identity, Entra authentication / Azure RBAC, OIDC, Workload Identity |
| System node pool | One `Standard_D4ds_v7` node |
| Agent node pool | One `Standard_D8ds_v7` node; User mode, Azure Linux, `KataVmIsolation`, label `agents.ai.azure.com/sandbox-node=true` |
| Pod / service ranges | `10.244.0.0/16` / `10.81.0.0/16`; DNS service IP `10.81.0.10` |
| Session snapshot storage | Dedicated `stfaks<SN>` (StorageV2, Standard LRS, Hot, HTTPS, TLS 1.2, no shared keys, no anonymous blobs, no HNS, public networking disabled; Azure Storage disallows `-`) |
| Storage networking | New Blob Private Endpoint `pe-stfaks<SN>-blob` and DNS zone group using module-01's existing private DNS zone and VNet link |
| ACR | Existing module-01 registry; kubelet receives AcrPull |
| Foundry | New account `foundry-aks-<SN>` and `agent-project` connected to this AKS and hosting / snapshot resources; `gpt-5.4-mini` and the shared hosted-agent code |
| APIM | Existing module-01 APIM; new API `/foundry-aks` and backend point to the new project; module-01's `/foundry` API is unchanged |
| Telemetry | Application Insights is not created by this module |

> [!note]
> - Resource names consistently use module-01's `deploymentSN` (`<SN>`) suffix (`aks-foundry-aks-<SN>`, `foundry-aks-<SN>`, `id-foundry-aks-hosting-<SN>`, `id-foundry-aks-snapshots-<SN>`, `stfaks<SN>`, `pe-stfaks<SN>-blob`), matching the rest of the workshop.
> - AKS also creates its own node resource group.
> - Keep the same subscription, resource group, location, and azd environment on reruns. The script reuses this module's cluster and sandbox pool and validates their critical settings, but does not upgrade existing node pools.
> - **You must still verify regional SKU capacity, quotas, and preview access.**

## Permissions and identity configuration

| Identity | Role / scope |
| --- | --- |
| AKS control-plane UAMI | Existing module-01 UAMI; Network Contributor on `foundry-aks-subnet` |
| Hosting management UAMI (Hosting Identity) | Reader and Kubernetes Extension Contributor on AKS; Managed Identity Federated Identity Credential Contributor on the snapshot workload UAMI |
| Snapshot workload UAMI (Workload Identity) | Storage Blob Data Contributor on the snapshot storage account |
| AKS kubelet identity | AcrPull on the shared ACR |
| Project identity | AcrPull on the shared ACR |
| Deployment principal | Foundry Project Manager on the project; AcrPush and Container Registry Tasks Contributor on ACR; Azure Kubernetes Service RBAC Cluster Admin on AKS |
| Agent instance identity | Sends an Entra token to APIM; no account-level model role is assigned by this script |
| APIM system-assigned identity | Cognitive Services OpenAI User and Foundry User on the new Foundry account |

> [!note]
> - Foundry installs and maintains its extension and federated credentials.
> - Do not manually create snapshot service accounts or alter Foundry-managed Kubernetes resources.
> - The snapshot identity is **not** an application or agent identity.

## Prerequisites

> [!CAUTION]
> Run the commands in this README from this module's directory: `module-02/foundry-on-aks/`.

- Linux/WSL Bash 4+ with `jq` 1.6+, Azure CLI **2.80.0+**, Azure Developer CLI **1.41.0+**, Git; Bicep available through `az bicep`.
- `kubectl` and Azure `kubelogin` for post-provisioning checks.
- Subscription-level **Owner**, or **Contributor + Role Based Access Control Administrator**, including permission to register resource providers.
- Module-01 is deployed in the chosen subscription and resource group, with the original `deploymentSN` tag and default resource names. This module reuses its VNet, UAMI, ACR, Blob DNS zone and APIM.
- AKS / Foundry in the **same subscription and region**, and snapshot storage in the same subscription.
- Sufficient regional VM-family quota and capacity for both node pools and `gpt-5.4-mini` GlobalStandard capacity 50. Verify the Kubernetes version and model are available in the chosen region.
- Sign in to `az` and `azd` as the same principal in the same Entra tenant. The script explicitly selects the supplied subscription for Azure CLI. For a service principal, set `AZURE_DEPLOYER_OBJECT_ID` and `AZURE_DEPLOYER_PRINCIPAL_TYPE=ServicePrincipal`.

Run the subnet check:
```bash
RESOURCE_GROUP='rg-agenthost-workshop'
SN="$(az group show --name "$RESOURCE_GROUP" --query tags.deploymentSN --output tsv)"
az network vnet subnet list --resource-group "$RESOURCE_GROUP" --vnet-name "sboxvnet-$SN" --output table
```
You should see output similar to:
```text
AddressPrefix    Name                 PrivateEndpointNetworkPolicies    PrivateLinkServiceNetworkPolicies    ProvisioningState    ResourceGroup          Purpose
---------------  -------------------  --------------------------------  -----------------------------------  -------------------  ---------------------  ----------------
10.40.16.0/20    aks-subnet           Disabled                          Enabled                              Succeeded            rg-agenthost-workshop
10.40.32.0/23    aca-subnet           Disabled                          Enabled                              Succeeded            rg-agenthost-workshop
10.40.1.0/24     private-link-subnet  Disabled                          Enabled                              Succeeded            rg-agenthost-workshop  PrivateEndpoints
10.40.4.0/22     foundry-aks-subnet   Disabled                          Enabled                              Succeeded            rg-agenthost-workshop
```

If the `foundry-aks-subnet` (`10.40.4.0/22`) subnet already exists, skip this step and continue to [Provision infrastructure](#provision-infrastructure).<details>
<summary>If the `foundry-aks-subnet` subnet does not exist yet, expand here for instructions to add it</summary>

First inspect the VNet and ensure `10.40.4.0/22` does not overlap an existing subnet or other network, then add only the missing subnet:

```bash
RESOURCE_GROUP='rg-agenthost-workshop'
SN="$(az group show --name "$RESOURCE_GROUP" --query tags.deploymentSN --output tsv)"

az network vnet subnet create \
    --resource-group "$RESOURCE_GROUP" \
    --vnet-name "sboxvnet-$SN" \
    --name foundry-aks-subnet \
    --address-prefixes 10.40.4.0/22

# Re-check that foundry-aks-subnet is ready
az network vnet subnet list --resource-group "$RESOURCE_GROUP" --vnet-name "sboxvnet-$SN" --output table
```
</details>

Run once in Linux/WSL Bash:

```bash
azd auth login --use-device-code
az extension add --name aks-preview --upgrade
azd extension install microsoft.foundry --source azd
azd extension install azure.ai.agents
az extension show --name aks-preview --output table
azd extension list
```

## Provision infrastructure

Run the following commands in Linux or WSL to provision the infrastructure and initialize the `azd` environment:

```bash
# Preview without calling Azure.
bash ./setup.sh

# Automatically uses the current Azure CLI subscription and the target resource group's location
export AZURE_RESOURCE_GROUP='rg-agenthost-workshop'
bash ./setup.sh --apply
```
<details>
<summary>For additional parameter overrides, expand to view the full <code>setup.sh</code> argument reference</summary>

[setup.sh](setup.sh) uses **explicit argument > environment variable > built-in default**. For example:
1. Explicit arguments take priority over environment variables:
```bash
bash ./setup.sh --no-apply --location eastus2
bash ./setup.sh --help
```
The full set of overridable arguments is shown below:

```bash
bash ./setup.sh --apply \
    --subscription-id '<subscription-id>' \
    --resource-group 'rg-agenthost-workshop' \
    --location 'eastus2' \
    --kubernetes-version '1.36.3' \
    --system-node-vm-size 'Standard_D4ds_v7' \
    --sandbox-node-vm-size 'Standard_D8ds_v7' \
    --environment-name 'foundry-on-aks'
```
2. Environment-only configuration is also supported:

```bash
APPLY=true bash ./setup.sh
```

3. When no arguments are passed and environment variables are unset, `setup.sh` uses the default values below:

| Bash option | Environment variable | Default |
| --- | --- | --- |
| `--subscription-id` | `AZURE_SUBSCRIPTION_ID` | Current Azure CLI subscription |
| `--resource-group` | `AZURE_RESOURCE_GROUP` | `rg-agenthost-workshop` |
| `--location` | `AZURE_LOCATION` | Location of the target resource group |
| `--kubernetes-version` | `KUBERNETES_VERSION` | `1.36.3` |
| `--system-node-vm-size` | `SYSTEM_NODE_VM_SIZE` | `Standard_D4ds_v7` |
| `--sandbox-node-vm-size` | `SANDBOX_NODE_VM_SIZE` | `Standard_D8ds_v7` |
| `--environment-name` | `AZURE_ENV_NAME` | `foundry-on-aks` |
| `--apply` / `--no-apply` | `APPLY` | `false` |

`APPLY` accepts `true` or `false` (case-insensitive). Explicit `--no-apply` forces preview even if `APPLY=true`. With no apply argument or environment setting, the script only prints the configuration and makes no Azure calls.

</details>

> [!tip]
> A full successful run of `setup.sh` takes approximately **25 minutes** and performs the following provisioning steps:
> - Reuses the VNet and BYO-AKS node subnet created in module-01, creates the AKS cluster, and assigns **Azure Kubernetes Service RBAC Cluster Admin** on AKS to the current deployer
> - Deploys a dedicated Foundry account, project, and model deployment for this module, and installs the Foundry Agent runtime components on BYO-AKS
> - Configures the required managed identities (Hosting Identity and Workload Identity) and assigns the required RBAC roles
> - Reuses the APIM instance created in module-01, configures a dedicated API and backend for this module, and grants permissions to invoke Foundry models
> - Creates a dedicated storage account for this module along with the Private Link endpoint needed to access it
> - Creates/selects the azd environment, binds the Foundry project, and writes the environment variables needed for agent deployment (including model name, dedicated APIM URL, and resource IDs)
> - Note that **RBAC propagation can take several minutes**

After `setup.sh` finishes, inspect the provisioned infrastructure:
1. In the resource group, you should see the newly added resources for Foundry BYO-AKS, including:
- The AKS cluster
- The separate Foundry account and project
- The Hosting Identity and Workload Identity
- The storage account and its Private Link endpoint

![module-02-faks-infra-deploy-resources](../../pic/module-02-faks-infra-deploy-resources.png)

2. In APIM, a new API has been added. Compared to the API added in module-01, this new API uses a different Base URL and points to the separate Foundry project backend:

![module-02-faks-infra-deploy-apim-api](../../pic/module-02-faks-infra-deploy-apim-api.png)

3. A corresponding Backend has also been added for the new API:
![module-02-faks-infra-deploy-apim-backend](../../pic/module-02-faks-infra-deploy-apim-backend.png)

> [!tip]
> - Once deployed, model requests from the agent on Foundry BYO-AKS follow: Agent → `https://<apim-name>.azure-api.net/foundry-aks/openai/v1/responses` → new Foundry project → model
> - The API policy follows module-01: it validates the tenant issuer, then APIM authenticates to Foundry using its system-assigned identity.

## Validate infrastructure

Write the AKS credentials to a dedicated file to avoid overwriting your normal kubeconfig:

```bash
aks_id="$(azd env get-value AKS_RESOURCE_ID)"
aks_name="${aks_id##*/}"
resource_group="$(azd env get-value AZURE_RESOURCE_GROUP)"
subscription_id="$(azd env get-value AZURE_SUBSCRIPTION_ID)"

export KUBECONFIG="$PWD/.azure/foundry-aks-kubeconfig"
az aks get-credentials --subscription "$subscription_id" --resource-group "$resource_group" \
    --name "$aks_name" --file "$KUBECONFIG"
kubelogin convert-kubeconfig -l azurecli
```

- Check sandbox nodes:
```bash
kubectl get nodes -l agents.ai.azure.com/sandbox-node=true
```
Sample output:
```text
NAME                              STATUS   ROLES    AGE   VERSION
aks-sandbox-72039573-vmss000001   Ready    <none>   97m   v1.36.3
```
> [!tip]
> **Requirement:** Sandbox node is `Ready`
---
- Check the `kata-vm-isolation` RuntimeClass:
```bash
kubectl get runtimeclass kata-vm-isolation
```
Sample output:
```text
NAME                HANDLER   AGE
kata-vm-isolation   kata      17h
```
> [!tip]
> **Requirement:** The Kata runtime class exists
---
- Check pod status in the `foundry-system` namespace:
```bash
kubectl -n foundry-system get pods
```
Sample output:
```text
NAME                                            READY   STATUS    RESTARTS   AGE
foundry-activity-service-f979687b4-hnbqf        1/1     Running   0          11h
foundry-certificate-manager-bb95c9cd9-dsb8g     1/1     Running   0          11h
foundry-certificate-manager-bb95c9cd9-t46p9     1/1     Running   0          11h
foundry-controller-56dfbd7b64-drx8v             1/1     Running   0          96m
foundry-controller-56dfbd7b64-k92rv             1/1     Running   0          96m
foundry-egress-proxy-hn9fv                      1/1     Running   0          96m
foundry-identity-proxy-cb9c6458c-4ttd6          1/1     Running   0          11h
foundry-identity-proxy-cb9c6458c-6ch4g          1/1     Running   0          11h
foundry-node-agent-srq64                        2/2     Running   0          96m
foundry-router-84d6487d69-gkf7v                 1/1     Running   0          11h
foundry-router-84d6487d69-q872r                 1/1     Running   0          11h
foundry-router-84d6487d69-szp6f                 1/1     Running   0          11h
foundry-system-log-collector-vxg2r              1/1     Running   0          9m43s
foundry-telemetry-controller-557b99476c-5zsrf   1/1     Running   0          11h
foundry-telemetry-controller-557b99476c-tct7t   1/1     Running   0          11h
foundry-user-telemetry-cx5nr                    1/1     Running   0          9m47s
```
> [!tip]
> **Requirement:** Foundry system pods are healthy
---
- Check the `foundry-router` service:
```bash
kubectl -n foundry-system get svc foundry-router -o yaml
```
You should see output similar to:
```text
apiVersion: v1
kind: Service
metadata:
  annotations:
    meta.helm.sh/release-name: foundry-hosted-agents-93b164bb5b1b
    meta.helm.sh/release-namespace: foundry-system
    service.beta.kubernetes.io/azure-allowed-service-tags: AzureCloud
  creationTimestamp: "2026-12-29T10:21:33Z"
  finalizers:
  - service.kubernetes.io/load-balancer-cleanup
  labels:
    app.kubernetes.io/component: router
    app.kubernetes.io/instance: foundry-hosted-agents-93b164bb5b1b
    app.kubernetes.io/managed-by: Helm
    app.kubernetes.io/name: foundry-hosted-agents
    app.kubernetes.io/part-of: foundry-hosted-agents
    helm.sh/chart: foundry-hosted-agents-0.5.5
  name: foundry-router
  namespace: foundry-system
  resourceVersion: "4745"
  uid: 96795ea3-5e43-4e55-8985-79dc31ecacba
spec:
  allocateLoadBalancerNodePorts: true
  clusterIP: 10.81.89.113
  clusterIPs:
  - 10.81.89.113
  externalTrafficPolicy: Local
  healthCheckNodePort: 31258
  internalTrafficPolicy: Cluster
  ipFamilies:
  - IPv4
  ipFamilyPolicy: SingleStack
  ports:
  - name: https
    nodePort: 32346
    port: 443
    protocol: TCP
    targetPort: https
  selector:
    app.kubernetes.io/component: router
    app.kubernetes.io/instance: foundry-hosted-agents-93b164bb5b1b
    app.kubernetes.io/name: foundry-hosted-agents
  sessionAffinity: None
  type: LoadBalancer
status:
  loadBalancer:
    ingress:
    - ip: 20.94.113.79
      ipMode: VIP
```
> [!tip]
> **Requirement:** `foundry-router` has an assigned load balancer IP
---
> [!tip]
> `setup.sh` assigns **Azure Kubernetes Service RBAC Cluster Admin** on the AKS cluster to the current deployer; other operators need an appropriate AKS Azure RBAC role to run these checks.

## Deploy the agent

Once infrastructure provisioning and validation are complete, deploy the hosted agent as a separate step.

> [!tip]
> - Before running `azd deploy`, you normally need to create/select an `azd` environment, bind the Foundry project with `azd ai project add`, and configure the required `azd` environment variables, including:
>   - `AZURE_SUBSCRIPTION_ID`
>   - `AZURE_RESOURCE_GROUP`
>   - `AZURE_LOCATION`
>   - `AKS_RESOURCE_ID`
>   - `HOSTING_IDENTITY_RESOURCE_ID`
>   - `WORKLOAD_IDENTITY_RESOURCE_ID`
>   - `STORAGE_ACCOUNT_RESOURCE_ID`
>   - `AZURE_CONTAINER_REGISTRY_RESOURCE_ID`
>   - `AZURE_CONTAINER_REGISTRY_ENDPOINT`
>   - `AI_MODEL_DEPLOYMENT_NAME`
>   - `APIM_GATEWAY_URL`
> - **For convenience in this workshop, `setup.sh --apply` in the previous step has already configured the `azd` environment and all of these variables for you**, so you do not need to set them manually.
> - This module fixes `MODEL_ROUTING` to `gateway` in [azure.yaml](azure.yaml). The agent must access models through the APIM gateway.

From this directory in Linux or WSL, run:

```bash
# 1. Optional: inspect the azd environment variables set by setup.sh
azd env get-values

# 2. Stage the shared ../agent-src directory locally
# azure.ai.agents rejects service paths containing '..', so azure.yaml references local ./agent-src; copy the shared source from ../agent-src to ./agent-src before deploying the agent
rm -rf ./agent-src
cp -r ../agent-src ./agent-src
rm -rf ./agent-src/__pycache__

# 3. Enable the ACR-reuse preview flag, then build and deploy the hosted agent with azd
# Note: AZD_ALPHA_ENABLE_* must be exported in the current shell process (not set via 'azd env set')
export AZD_ALPHA_ENABLE_FOUNDRY_ACR_REUSE=true
azd deploy --no-prompt
```

> [!tip]
> - RBAC propagation can take several minutes; if deployment or subsequent invocation fails with an authorization error, wait briefly and rerun `AZD_ALPHA_ENABLE_FOUNDRY_ACR_REUSE=true azd deploy --no-prompt`.
> - When iterating on the agent code in `../agent-src`, you only need to re-copy `./agent-src` and rerun the deploy command without re-running `setup.sh`.

<details>
<summary><span style="color: #cf222e; font-weight: 600;">🔴 Common deployment errors and troubleshooting (403 / 404 / 409)</span></summary>

| Error case | Typical symptom | Likely cause | Resolution |
| --- | --- | --- | --- |
| **RBAC propagation delay** | `403 Forbidden` or authorization failure during deployment or first invocation | Newly created managed identities and ACR / Foundry RBAC role assignments typically take 1–3 minutes to propagate in Azure | Wait a few minutes and rerun `AZD_ALPHA_ENABLE_FOUNDRY_ACR_REUSE=true azd deploy --no-prompt` |
| **Subdomain not ready or stale `.azure/` binding** | `RESPONSE 404: ResourceNotFound — Subdomain does not map to a resource.` | 1) `foundry-aks-<SN>` was just created or recreated after purge and Azure front-end custom subdomain routing has not propagated yet;<br>2) Local `.azure/` still points to a previously deleted `<SN>` account | Run `az cognitiveservices account list -g rg-agenthost-workshop -o table` to verify the account:<br>- If it exists and is `Succeeded`, wait 1–2 minutes and retry `azd deploy --no-prompt`;<br>- If `<SN>` changed or the account does not exist, run `rm -rf ./.azure`, rerun `bash ./setup.sh --apply`, and then deploy again |
| **Project workspace identity conflict** | Repeated retries fail with `RESPONSE 409: conflict — The project workspace identity changed during version creation. Read the current agent and retry.` | After an earlier failed deployment or same-name Foundry project recreation, an unhealthy `foundry-agent-on-aks` entry bound to a stale workspace identity remains in the project and blocks subsequent version creation | Open **`agent-project -> Build -> Agents`** in the Foundry Portal, **delete the unhealthy `foundry-agent-on-aks` agent**, and then rerun `AZD_ALPHA_ENABLE_FOUNDRY_ACR_REUSE=true azd deploy --no-prompt` |

</details>

## Validate the agent

After deployment, check the hosted agent's runtime status:

- Inspect agent status, diagnostics, and invocation:
```bash
# Check hosted-agent status and confirm the JSON output includes instance_identity.principal_id
azd ai agent show --output json
```
Sample output:
```text
{
  "object": "agent.version",
  "id": "foundry-agent-on-aks:1",
  "name": "foundry-agent-on-aks",
  "version": "1",
  "description": "A basic Agent Framework agent hosted by Foundry.",
  "metadata": {
    "enableVnextExperience": "true",
    "tags": "[\"Agent Framework\",\"Foundry Agent Hosting On AKS\",\"Azure AI AgentServer\",\"Responses Protocol\",\"Streaming\"]"
  },
  "created_at": 1798600150,
  "definition": {
    "container_configuration": {
      "image": "acragenthost17fcbb.azurecr.io/foundry-agent-on-aks/foundry-agent-on-aks-foundry-on-aks:azd-deploy-1798600060"
    },
    "container_protocol_versions": [],
    "cpu": "0.5",
    "environment_variables": {
      "AI_MODEL_DEPLOYMENT_NAME": "gpt-5.4-mini",
      "APIM_GATEWAY_URL": "https://apim-agenthost-17fcbb.azure-api.net/foundry-aks",
      "MODEL_ROUTING": "gateway",
      "PYTHONNOUSERSITE": "1"
    },
    "kind": "hosted",
    "memory": "1Gi",
    "protocol_versions": [
      {
        "protocol": "responses",
        "version": "2.0.0"
      }
    ]
  },
  "status": "active",
  "instance_identity": {
    "principal_id": "cecdca0e-9744-4015-a4bf-147192bf512e",
    "client_id": "cecdca0e-9744-4015-a4bf-147192bf512e"
  },
  "blueprint": {
    "principal_id": "6dfaade6-7294-40be-8230-5bc2998da24e",
    "client_id": "ecc0960f-fa88-4660-8619-306ea644c91d"
  },
  "blueprint_reference": {
    "type": "ManagedAgentIdentityBlueprint",
    "blueprint_id": "foundry-agent-on-aks-b5447"
  },
  "agent_guid": "b5447d5f-753c-401d-8d35-95710c0ee849",
  "playground_url": "https://ai.azure.com/nextgen/r/Yk5jghsjSqKzNA9G7FAOzA,rg-agenthost-workshop,,foundry-aks-17fcbb,agent-project/build/agents/foundry-agent-on-aks/build?version=1",
  "agent_endpoints": {
    "responses": "https://foundry-aks-17fcbb.services.ai.azure.com/api/projects/agent-project/agents/foundry-agent-on-aks/endpoint/protocols/openai/responses?api-version=v1"
  }
}
```
> [!tip]
> Confirm the JSON output includes **`instance_identity.principal_id`**

> [!important]
> **Model access note:**
> - This module defaults to `MODEL_ROUTING="gateway"`, so the agent calls models through APIM (`/foundry-aks`) and APIM authenticates to the new Foundry account with its system-assigned identity; you do not need to assign a model role to `instance_identity.principal_id`.
> - If you switch to calling the Foundry project endpoint directly instead of routing through APIM, assign **Cognitive Services OpenAI User** to `instance_identity.principal_id` on the model-hosting Foundry account per the official quickstart.

---

- Check agent readiness and diagnostics (diagnostics do not test model invocation):
```bash
azd ai agent doctor
```
---
- Verify agent execution:

Once `azd ai agent doctor` reports no blocking failures, run a multi-turn invocation test and inspect the logs:

```bash
azd ai agent invoke --new-session "Remember the test word ORCHID. Reply with a brief acknowledgment."
azd ai agent invoke "What test word did I ask you to remember?"
```
Sample output:
```text
Agent:        foundry-agent-on-aks (remote)
Message:      "Remember the test word ORCHID. Reply with a brief acknowledgment."
Session:      (new -- server will assign)
Conversation: conv_03f952ce02c10c7200BqRaJ1EgMTjcFA3mOKsCzrvRZjGz1QdD

Session:      49ace25b78affadeda3c8e7afe4e43555e2971d4df8fc40be5f7c7aa6bbfb41 (assigned by server)
Trace ID:     7b43ec3febffcbd0d3bd124d2073519b
Response:     caresp_03f952ce02c10c7200VdnHlvcQh5EanYu50l29qyPgwYdrnjgG
[foundry-agent-on-aks] Got it — ORCHID.

Client elapsed: 12.503s
Platform latency (cold): response headers 10104 ms
  preprocess 134 ms | infra 8566 ms | readiness 20 ms | container 1384 ms

Next:
......

Agent:        foundry-agent-on-aks (remote)
Message:      "What test word did I ask you to remember?"
Session:      49ace25b78affadeda3c8e7afe4e43555e2971d4df8fc40be5f7c7aa6bbfb41
Conversation: conv_03f952ce02c10c7200BqRaJ1EgMTjcFA3mOKsCzrvRZjGz1QdD

Trace ID:     8ce51fa735618eb5f893c096f5b157f2
Response:     caresp_03f952ce02c10c7200rD3E5bcpHwAfLAyNWWdwy3UNubLf7xFp
[foundry-agent-on-aks] ORCHID

Client elapsed: 2.116s
Platform latency (warm): response headers 327 ms
  preprocess 115 ms | container 212 ms

Next:
......

```
> [!tip]
> - The second reply should include **`ORCHID`**, confirming that the agent is running and the session preserved conversation context.
> - Occasional response errors can occur due to first-time session cold-start timeouts or transient token/APIM delays right after deployment. **Simply retrying** usually resolves it.

```bash
# Inspect system and console logs using the session ID returned above
azd ai agent monitor --session-id "<session-id>" --type system --tail 100
azd ai agent monitor --session-id "<session-id>" --type console --tail 100
```

Also check the agent logs and APIM diagnostics to confirm the request went through APIM's `/foundry-aks` endpoint and reached the new project. You should see an entry similar to:
```text
HTTP Request: POST https://apim-agenthost-17fcbb.azure-api.net/foundry-aks/openai/v1/responses "HTTP/1.1 200 OK"
```

---
- Verify the agent is running on BYO-AKS (rather than Foundry-managed infrastructure):

Check the namespaces in your BYO-AKS cluster:
```bash
kubectl get ns
```

Sample output:
```text
NAME                               STATUS   AGE
default                            Active   17h
foundry-agent-project-378f0f3432   Active   17h
foundry-system                     Active   17h
kube-node-lease                    Active   17h
kube-public                        Active   17h
kube-system                        Active   17h
```
> [!tip]
> You should see a namespace similar to `foundry-agent-project-xxxxxxxxxx`

Check the pods running in the `foundry-agent-project-xxxxxxxxxx` namespace:
```bash
kubectl get pods -n foundry-agent-project-xxxxxxxxxx
```

Sample output:
```text
NAME                                                              READY   STATUS    RESTARTS   AGE
sbx-6f8d89228a6e437f8a5c2ccde6-a39b51ada183063e90b21e7bd58mqhv6   3/3     Running   0          2m3s
```

Inspect the pod details:
```bash
kubectl describe pod sbx-xxxxx -n foundry-agent-project-xxxxxxxxxx
```

Sample detailed output:
```text
Name:                 sbx-6f8d89228a6e437f8a5c2ccde6-a39b51ada183063e90b21e7bd58mqhv6
Namespace:            foundry-agent-project-378f0f3432
Priority:             0
Priority Class Name:  foundry-sandbox-workload
Runtime Class Name:   kata-vm-isolation
Service Account:      foundry-agent-sandbox
Node:                 aks-sandbox-72039573-vmss000001/10.40.4.5
Start Time:           Wed, 30 Dec 2026 04:08:32 +0000
Labels:               agents.ai.azure.com/sandbox=sbx-6f8d89228a6e437f8a5c2ccde6-a39b51ada183063e90b21e7bd5894b55
                      agents.ai.azure.com/scope=foundry-agent-project-378f0f3432
                      agents.ai.azure.com/
......
Status:               Running
SeccompProfile:       RuntimeDefault
IP:                   10.244.1.233
IPs:
  IP:           10.244.1.233
Controlled By:  ReplicaSet/sbx-6f8d89228a6e437f8a5c2ccde6-a39b51ada183063e90b21e7bd5894b55-5f7448cff5
Containers:
  foundry-sandbox-agent:
......
Events:
  Type     Reason                 Age                  From               Message
  ----     ------                 ----                 ----               -------
  Normal   Scheduled              3m2s                 default-scheduler  Successfully assigned foundry-agent-project-378f0f3432/sbx-6f8d89228a6e437f8a5c2ccde6-a39b51ada183063e90b21e7bd58mqhv6 to aks-sandbox-72039573-vmss000001
......
  Normal   Pulled                 3m1s                 kubelet            spec.containers{agent}: Container image "acragenthost17fcbb.azurecr.io/foundry-agent-on-aks/foundry-agent-on-aks-foundry-on-aks@sha256:a225200663af51526c4bc974c170333ffcb5cf8f1ad47ecbff4809b513ca01ce" already present on machine and can be accessed by the pod
......
```
> [!tip]
> Clear evidence proves the **agent is running on BYO-AKS rather than Foundry-managed infrastructure**:
> - `Priority Class Name` and `Runtime Class Name` (`kata-vm-isolation`)
> - `Node`: explicitly points to a node in your BYO-AKS cluster (including its subnet IP)
> - `Pod IP`: falls within the `--pod-cidr` configured when creating BYO-AKS (see `setup.sh`)
> - `Events`: explicitly shows the pod was scheduled to your BYO-AKS node (`Successfully assigned ... to aks-sandbox-72039573-vmss000001`)

---
- Check agent management in Foundry

Open the Foundry project portal and go to **`Build -> Agents`**. You should see `foundry-agent-on-aks` listed with **`Hosted`** type:

![module-02-faks-portal-agent-list](../../pic/module-02-faks-portal-agent-list.png)

Select `foundry-agent-on-aks` to open the Playground and verify that conversations work as expected; also inspect the `Details`, `Traces`, and `Monitor` tabs to confirm that Foundry project management features work properly for the agent.

## Clean up resources

> [!important]
> The resource group and shared resources also serve other modules: do not delete them as module cleanup.

`cleanup.sh` removes only this module's dedicated resources while preserving module-01's shared resources. The dedicated resources removed include:
- Deleting and permanently purging the Foundry account `foundry-aks-<SN>`
- Removing the dedicated APIM API/backend
- Deleting the AKS cluster `aks-foundry-aks-<SN>`
- Deleting the dedicated UAMIs `id-foundry-aks-hosting-<SN>` / `id-foundry-aks-snapshots-<SN>`
- Deleting the Private Endpoint `pe-stfaks<SN>-blob` and dedicated snapshot storage `stfaks<SN>`
- Removing the local generated `.azure/` and staged `agent-src/` directories after cloud cleanup succeeds:

```bash
# Preview resolved resources without deleting anything.
bash ./cleanup.sh

# Execute deletions and permanent Foundry account purge; type "delete foundry-on-aks" when prompted.
bash ./cleanup.sh --execute
```

> [!note]
> A full `cleanup.sh --execute` run typically takes **15–20 minutes**. Most of this time is spent in two asynchronous Azure control-plane stages: first, deleting nested Foundry projects, waiting for backend `capabilityHosts` and the parent Foundry account to settle into a terminal state, and then deleting and purging `foundry-aks-<SN>` (which must finish before AKS deletion so Foundry can cleanly tear down hosted components); second, deleting the AKS cluster `aks-foundry-aks-<SN>` and its managed node resource group (including the Kata sandbox node pool and networking resources). The script prints start/finish timestamps and total elapsed time when done.

## Files in This Module

| File | Description |
| --- | --- |
| `setup.sh` | One-step Linux / WSL infrastructure provisioning and `azd` environment setup script (verifies module-01 resources, deploys Bicep templates, invokes `provision_aks.sh`, assigns RBAC, and sets `azd` variables) |
| `provision_aks.sh` | Linux / WSL script to create or reuse the AKS cluster and Azure Linux `KataVmIsolation` sandbox node pool |
| `cleanup.sh` | Cleanup script that removes only this module's dedicated resources (including permanent Foundry account purge) while preserving module-01 shared resources |
| `resources.bicep` | Reuses module-01 shared VNet, cluster UAMI, ACR, and DNS; creates hosting/snapshot UAMIs, dedicated snapshot storage, and the Blob Private Endpoint |
| `hosting-permissions.bicep` | Assigns required AKS, storage, and ACR RBAC roles to the hosting UAMI, snapshot UAMI, and AKS kubelet identity before Foundry onboarding |
| `foundry.bicep` | Creates the separate Foundry account `foundry-aks-<SN>` with immutable AKS hosting configuration (`ManagedCluster`) |
| `foundry-project.bicep` | Creates the `gpt-5.4-mini` model deployment, `agent-project`, project identity ACR role, and project ACR connection |
| `apim-gateway.bicep` | Adds the dedicated `/foundry-aks` API and backend on the shared APIM instance and grants APIM's system-assigned identity inference roles on the new Foundry account |
| `azure.yaml` | `azd` hosted-agent manifest defining the `foundry-agent-on-aks` service, `gateway` model routing, and container resource settings |

---

[⬆ Back to Module 2](../README.md)

