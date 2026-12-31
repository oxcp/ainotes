# Module 2 — Solution A: Foundry Hosted Agent (50 min)

> 🌐 语言 / Language: **English** | [中文](README_CN.md)

[⬆ Back to Workshop Home](../readme.md)

## Overview

This module (Solution A) offers **two deployment options** for running Microsoft Foundry Hosted Agents (allocated **50 minutes** in total: Option 1 takes **20 minutes**, Option 2 takes **30 minutes**):

| Option | Runtime Infrastructure | Management & Governance | Guide |
| --- | --- | --- | --- |
| **Option 1: Foundry Hosted Agent** | Runs in **Foundry-managed infrastructure** (managed sandbox compute, scaling, and lifecycle). | Managed by Microsoft Foundry. | [Jump to Foundry Hosted Agent steps](#foundry-hosted-agent) |
| **Option 2: Foundry Hosted Agent on AKS (BYO-AKS)** | Runs the agent in **customer-managed AKS infrastructure** (dedicated Kata micro-VM sandbox pool). | Agent management (versions, endpoints, identity, and lifecycle) is **still performed by Microsoft Foundry**. | [Foundry Hosted Agent on AKS guide](./foundry-on-aks/README.md) |

For **Option 1**, the Foundry infrastructure — the `foundry-agenthost-<deploymentSN>` account, the `maf-agent-prj` project, the `gpt-5.4-mini` deployment, Defender for AI, the RAI policies, and the APIM AI gateway — is provisioned by **module-01**. This guide deploys the hosted agent itself with `azd`, based on the official Microsoft Foundry hosted-agent sample:

https://github.com/microsoft-foundry/foundry-samples/tree/main/samples/python/hosted-agents/agent-framework/responses/01-basic

## Learning Objectives

- Understand the two hosting options under Solution A: Foundry-managed runtime vs. customer-managed AKS (`foundry-on-aks`)
- Support **two model-routing modes** and switch between them with a single environment variable (`MODEL_ROUTING`):
  - `direct` — the agent calls the Foundry project endpoint directly
  - `gateway` — the agent calls the model through the module-01 APIM AI gateway

<a id="foundry-hosted-agent"></a>
## Option 1 — Foundry Hosted Agent (Foundry-Managed Infrastructure, 20 min)

### Prerequisites

- Module 1 already deployed (Foundry account `foundry-agenthost-<deploymentSN>`, project `maf-agent-prj`, model `gpt-5.4-mini`)
- The module-01 resource group still contains the `deploymentSN` tag
- Azure CLI, Azure Developer CLI installed
- The Microsoft Foundry extension for azd installed: `azd ext install microsoft.foundry`
- You have the "Foundry User" role in your subscription

## Step 1 — Create a working directory

> [!CAUTION]
> Run the commands in this module from a working directory outside the cloned `module-02` directory. The `azd ai agent init` command must not run from the directory that contains the source `azure.yaml` template.

For example, create a working directory under your home directory and switch to it:

```bash
cd ~
mkdir -p workshop/module-02
cd workshop/module-02
```

## Step 2 — Bind the hosted agent to the module-01 Foundry project

### Get deployment suffix from module-01

First, retrieve the `SN` (deployment suffix) from your module-01 deployment. This is used to construct resource names like the APIM gateway URL. You can retrieve it from module-01's resource group tags:

```bash
export RESOURCE_GROUP="rg-agenthost-workshop"
export SN=$(az group show --resource-group "$RESOURCE_GROUP" --query "tags.deploymentSN" --output tsv 2>/dev/null | tr -d "\r\n" || echo "")
echo $SN
```

### Set Foundry project environment variables
> [!NOTE]
> The module-01 already created the Foundry account, the `maf-agent-prj` project, and the `gpt-5.4-mini` deployment. In this module, to **reuse** them instead of provisioning new ones, we initialize the agent with the existing project's **Endpoint** and **ARM resource ID** (`--project-id`). We can get the project endpoint and project ID from the Foundry portal.

In the Foundry portal, in the top-left drop down menu, select **"View all resources"**, and then in the resources list enter your project `maf-agent-prj` whose Parent resource is `foundry-agenthost-<SN>`:
![module-02-resource_list_in_foundry](../pic/module-02-resource_list_in_foundry.png)

In the `maf-agent-prj` project panel, go to **"Manage"** in the top meanu bar, in the **Project details** you will see the **Project endpoint** and **Project ID**：
![module-02-get_prj_endpoint+id_in_foundry](../pic/module-02-get_prj_endpoint+id_in_foundry.png)

Copy the project endpoint and project ID. Use those values to set the environment variables below:

```bash
export PROJECT_ID=<your Foundry project resource id>
export PROJECT_ENDPOINT=<your Foundry project endpoint>
echo "$PROJECT_ID"
echo "$PROJECT_ENDPOINT"

```

### Initialize the agent bound to Foundry project

```bash
azd auth login --use-device-code
# Sign in interactively through your browser using the device code shown by the command.

azd ai agent init -m <your_cloned_module-02_path>/azure.yaml --project-id "$PROJECT_ID"
# note: you need pointing to the right location of azure.yaml file (in the module-02 folder), for example: <your_clone_path>/ainotes/agenthost/module-02/azure.yaml
```
After initialization succeeds, you should see a result similar to the following:
![azd_ai_agent_init](../pic/module-02-azd_ai_agent_init.png)

`azd ai agent init` reads `azure.yaml` in module-02, whose `project: agent-src` points at the agent source under `module-02/agent-src/`. `--project-id` binds `azd` to module-01's existing project, so **no new resource group, Foundry account, or project provisioning is created**.

> [!NOTE]
> **Important:** module-02 **does not run `azd provision`**, so `azd` never creates or reconciles the model deployment. It deploys the agent against module-01's existing `gpt-5.4-mini`. In the `azure.yaml` `environmentVariables` map, make sure `AI_MODEL_DEPLOYMENT_NAME` resolves to `gpt-5.4-mini`.

After you initialize the agent, you will see a new subfolder with the agent name. In this workshop, the default agent name is `maf-agent`. Enter that subfolder and run the remaining steps from there.
```bash
cd maf-agent
```


### Update `azure.yaml` with deployment suffix and routing mode

Open `azure.yaml` in the `maf-agent` folder and make the following updates:

**Set the MODEL_ROUTING mode:**

Find the line:

```yaml
      - name: MODEL_ROUTING
        value: "gateway" # allowed values: "gateway" or "direct"
```

The supported values are `"gateway"` and `"direct"`. Keep `"gateway"` for the default, centrally governed route through APIM, or change it to `"direct"` for the simpler, lower-latency route. If `MODEL_ROUTING` is not set, the agent also defaults to `"gateway"`:

- `"gateway"` (default) — agent calls through the module-01 APIM standalone AI gateway
- `"direct"` — agent calls the Foundry project endpoint directly

> [!TIP]
> `direct` and `gateway` represent two different request paths to the LLM:
> - `direct`: Agent → Foundry project endpoint → LLM deployment
> - `gateway`: Agent → APIM standalone AI gateway (`/foundry`) → Foundry project endpoint → LLM deployment
>
> In `gateway` mode, the client uses a bearer-token provider so Entra tokens can refresh during long-running sessions.
>
> Comparison for the two paths:
>| Aspect | `direct` | `gateway` (default) |
>|---|---|---|
>| Client talks to | `FoundryChatClient` → project endpoint | `OpenAIChatClient` → `<gateway>/openai/v1/responses` |
>| Auth to model | Hosted Agent uses its agent identity for the project endpoint. The project identity needs **Foundry User** on the account; project creation may grant it automatically. | The Agent sends an Entra token to **APIM**, which validates it and re-authenticates to Foundry using its own system-assigned managed identity with Foundry RBAC. |
>| Pros | Fewer hops → lower latency; nothing extra to stand up; simplest RBAC; default policies | Central governance: authentication, rate-limiting, quotas, logging, caching, key rotation; hides the Foundry endpoint; one front door for many callers |
>| Cons | No central throttling/observability; every caller needs direct Foundry RBAC; endpoint exposed to each client | Extra hop → added latency + APIM cost; requires the token authentication; more moving parts to operate |
>| Best for | Simple, low-scale agents | Enterprise gateways, many consumers, policy enforcement |

**Replace the `<SN>` placeholder**:

Find the line:

```yaml
      - name: APIM_GATEWAY_URL
        value: "https://apim-agenthost-<SN>.azure-api.net/foundry"
      - name: FOUNDRY_PROJECT_ENDPOINT
        value: "https://foundry-agenthost-<SN>.services.ai.azure.com/api/projects/maf-agent-prj"        
```

Replace `<SN>` with your deployment suffix. For example, if `SN = "abc123"`, change it to:

```yaml
      - name: APIM_GATEWAY_URL
        value: "https://apim-agenthost-abc123.azure-api.net/foundry"
      - name: FOUNDRY_PROJECT_ENDPOINT
        value: "https://foundry-agenthost-abc123.services.ai.azure.com/api/projects/maf-agent-prj"```
```
Or use bash to replace automatically:

```bash
sed -i "s/<SN>/$SN/g" ./azure.yaml
```

## Step 3 — Bind the azd environment (skip provision)

Point the azd environment at the existing project so `azd deploy` (Step 4) targets it directly:

```bash
azd env set AZURE_TENANT_ID $(az account show --query tenantId -o tsv | tr -d "\r\n")
azd env set AZURE_SUBSCRIPTION_ID $(az account show --query id -o tsv | tr -d "\r\n")
azd env set AZURE_LOCATION $LOCATION
azd env set AZURE_RESOURCE_GROUP $RESOURCE_GROUP
azd env set AZURE_AI_PROJECT_ID  "$PROJECT_ID"
azd env set FOUNDRY_PROJECT_ENDPOINT "$PROJECT_ENDPOINT"
azd env set AI_MODEL_DEPLOYMENT_NAME "gpt-5.4-mini"

azd env get-values

```

<!--
## Step 4 — Run the agent locally

> [!TIP]
> - This step runs and tests the agent locally, so Python 3.13+ must be installed in your environment.
> - If this requirement is not met, install a compatible Python version or skip this local testing step and proceed directly to the next step.

```bash
azd ai agent run
```
![azd_ai_agent_run](../pic/module-02-azd_ai_agent_run.png)
If the command succeeds, you should see `Agent ready`, and the agent will be ready to receive requests on local port 8088.

In another terminal, switch to the same `maf-agent` folder, and invoke it:

```bash
azd ai agent invoke --local "Hi"
```
![azd_ai_agent_invoke_local](../pic/module-02-azd_ai_agent_invoke_local.png)

If the command succeeds, you should see a response.

Back to the terminal you run commend `azd ai agent run`, press Ctrl+C to terminate the agent local run. You will see output like:
```text
^C
Stopping agent...
~/workshop/module-02/maf-agent$ Agent stopped.
``` 
Now we verified the agent can work through end-to-end. Next we will deploy the agent to Microsoft Foundry (Hosted Agent).
-->

## Step 4 — Deploy the hosted agent

```bash
azd deploy
```
![azd_deploying](../pic/module-02-azd_deploying.png)

If the deployment succeeds, you should see:

![azd_deployed_CLI](../pic/module-02-azd_deployed_CLI.png)

> [!tip]
> `azd deploy` deploys the agent to Foundry, where it runs as a Hosted Agent, and checks whether the deployment succeeds. If you see `agent deployment timed out (last status: creating); check agent status manually`, open the Foundry portal and check the agent's status：
> - If the agent is already **Running**, you can safely ignore this error
> - If the agent is not **Running**, then remove the agent from the agent list, and re-run the `azd deploy`

In the Foundry portal, open your Foundry project and go to the **Build → Agents** tab. You should see that your agent has been deployed successfully and its type is `hosted`:

![azd_deployed_portal](../pic/module-02-azd_deployed_portal.png)

Each deployment creates a new hosted-agent version in Foundry. 

## Step 5 — Invoke the deployed agent

```bash
azd ai agent invoke "Hi"
```
If the command succeeds, this time you should see the response from the **remote agent**.
![azd_ai_agent_invoke_remote](../pic/module-02-azd_ai_agent_invoke_remote.png)


Try the agent in Playground; it should work there as well:
![module-02-hosted-agent-playground](../pic/module-02-hosted-agent-playground.png)


## Step 6 — Switch the routing mode in the hosted agent playground

You can create a new version of the hosted agent in the Foundry portal and change its environment variables without modifying the previously deployed version. Use this step to test the routing mode that you did not select earlier (for example if you use `direct` mode when use `azd deploy`, you can test `gateway` mode below, or vice versa).

1. In the Foundry portal, open the `maf-agent-prj` project and select **Agents**.
2. Open the deployed `maf-agent` hosted agent.
3. In the Playground, enter the **"Environment variables / Edit"**, and update the environment variables:
![module-02-hosted-agent-edit-envvars](../pic/module-02-hosted-agent-edit-envvars.png)

  | Routing mode | Environment variables |
  |---|---|
  | `direct` | `MODEL_ROUTING=direct`<br>`FOUNDRY_PROJECT_ENDPOINT=https://foundry-agenthost-<SN>.services.ai.azure.com/api/projects/maf-agent-prj` |
  | `gateway` | `MODEL_ROUTING=gateway`<br>`APIM_GATEWAY_URL=https://apim-agenthost-<SN>.azure-api.net/foundry` |

  > [!IMPORTANT]
  > For `direct` mode, use the **FOUNDRY_PROJECT_ENDPOINT**. `FoundryChatClient` uses this project endpoint to call the model through the Responses protocol.
  >
  > For `gateway` mode, use the **APIM_GATEWAY_URL**. It ends in `/foundry`. Do not append `/openai/v1` or `/responses`. The APIM will handle the API path when works as standalone gateway.

4. Keep `AI_MODEL_DEPLOYMENT_NAME=gpt-5.4-mini`, save the configuration, and it will create a new agent version.

5. Active the new version in the Playground and wait for the new version agent to be activated.
![module-02-hosted-agent-edit-envvars-new-version](../pic/module-02-hosted-agent-edit-envvars-new-version.png)

6. Send test messages to try the new version. Review the hosted-agent log stream to confirm the selected routing path:
  - `direct`: Agent → POST to Foundry project endpoint
  - `gateway`: Agent → POST to standalone APIM gateway

If you are using `direct` mode, the Playground log stream shows that model calls are routed through the PROJECT endpoint (see below):
![module-02-hosted-agent-direct-via-project-endpoint](../pic/module-02-hosted-agent-direct-via-project-endpoint.png)

If you are using `gateway` mode, the Playground log stream shows that model calls are routed through the APIM URL (see below):
![module-02-hosted-agent-gateway-via-apim-url](../pic/module-02-hosted-agent-gateway-via-apim-url.png)

The previous agent version remains available, allowing you to switch between versions and compare the two routing modes.

---
## Architecture

- **Option 1 (Foundry Hosted Agent)** runs in Foundry-managed infrastructure and uses the project and model deployment created in Module 01.
- **Option 2 ([Foundry Hosted Agent on AKS](./foundry-on-aks/README.md))** runs the agent in customer-managed AKS while Foundry continues to manage the agent's lifecycle, identity, and endpoints; it uses `gateway` mode via APIM (`/foundry-aks`), and switching to `direct` mode requires granting each agent's Principal ID the **Foundry User** (formerly **Azure AI User**) RBAC role.
- `MODEL_ROUTING` selects either `gateway` (centralized access through the APIM AI gateway) or `direct` (calling the Foundry project endpoint directly).
- Managed identity and Foundry RBAC provide passwordless access to Azure resources.

![Solution A - Foundry Hosted Agent architecture](../pic/solution-A-foundry-host-agent.png)

---

## Demo

https://github.com/user-attachments/assets/5cf37256-1fc1-43e4-bf64-5d1108b893a0

---

## Files in This Module

| File | Description |
|---|---|
| `azure.yaml` | Foundry agent manifest used by `azd ai agent init` (references `agent-src`) |
| `agent-src/main.py` | Agent, served with `ResponsesHostServer`; `build_client()` selects `FoundryChatClient` (direct) or `OpenAIChatClient` → APIM gateway based on `MODEL_ROUTING` |
| `agent-src/requirements.txt` | Python dependencies for the hosted agent (both `agent-framework-foundry` and `agent-framework-openai`) |
| `agent-src/Dockerfile` | Container build for the hosted agent runtime |
| `ai-gateway-inbound-policy.xml` | `validate-jwt` fragment to paste into the auto-created AI-Gateway API (locks it to the Foundry project managed identity — see the optional section above) |
| `foundry-on-aks/` | Option 2 walkthrough and IaC/scripts to run Foundry Hosted Agent on customer-managed AKS ([README](./foundry-on-aks/README.md)) |
---
## Next Step

Proceed to [Module 3 — Solution B: AKS + agent-sandbox](../module-03/README.md).

---

[⬆ Back to Workshop Home](../readme.md)
