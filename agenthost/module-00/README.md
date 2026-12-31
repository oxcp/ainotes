# Agent Hosting on Azure Workshop Design

> 🌐 语言 / Language: **English** | [中文](README_CN.md)

[Back to Workshop Home](../readme.md)

## Overview

This module establishes the architecture and decision framework for the workshop. It compares Azure agent-hosting options and explains why three representative solutions are selected rather than prescribing one platform for every workload.

The three selected complementary solutions are used to demonstrate these trade-offs:

1. **Foundry Hosted Agent** prioritizes managed operation, governance, and rapid time-to-value.
2. **AKS with agent-sandbox** prioritizes customization, enterprise controls, and micro-VM isolation.
3. **ACA Sandbox** prioritizes memory persistence, long-running agent lifecycle control, and scale-to-zero.

> 📊 **Prefer slides?** 
>
> Open [slides](https://oxcp.github.io/ainotes/agenthost/module-00/design.html) to walkthrough the workshop design.

## 1. Target Scenarios

### 1.1 ToB — Enterprise / Business

**Enterprise deployments prioritize security, governance, and strict tenant isolation. Multi-tenant SaaS platforms and large organizations require strong audit trails, compliance controls, and predictable scaling with reserved capacity.**

| Dimension | Detail |
|---|---|
| Typical users | Enterprise IT, internal dev teams, B2B SaaS platforms |
| Scale | Tens to thousands of named agent instances per tenant |
| Isolation requirement | Strong — tenant/department boundaries, audit trail |
| Auth | Azure Entra ID (AAD) — SSO, RBAC, Conditional Access |
| Compliance | Data residency, private networking (VNet), RBAC |
| Cost model | Reserved capacity or burstable with predictable SLA |
| Priority | Security · Governance · Reliability |

### 1.2 ToC — Consumer / End-user

**Consumer deployments prioritize cost efficiency, speed, and simplicity. High volume of short-lived sessions, lighter isolation requirements, and aggressive scale-to-zero enable pay-per-use pricing models suitable for individual users and small teams.**

| Dimension | Detail |
|---|---|
| Typical users | Individual end-users, small teams, developer playground |
| Scale | Potentially very large number of short-lived sessions |
| Isolation requirement | Medium to Strong user-level isolation. Recommend Micro-VM/Sandbox boundaries |
| Auth | Social login (Entra External ID / B2C) or API key |
| Cost model | Pure pay-per-use, aggressive scale-to-zero |
| Priority | Cost · Speed · Simplicity |

---

## 2. Possible Solutions

### 2.1 Hosting Technique Comparison

| Technique | Isolation | Cold-start | Cost efficiency | Azure fit | Suitable for | Advantage | Weakness |
|---|---|---|---|---|---|---|---|
| **Foundry Hosted Agent** | Strong, Managed (per-agent) | Fast (< 1 s) | Best (pay-per-exec) | Microsoft Foundry | ToB managed | Native agent lifecycle, built-in state & auth; strong governance & security | Limited customisation |
| **Micro-VM** | Strong (hypervisor) | Slow (2–10 s) | Low (always-on VM) | AKS + Kata + agent-sandbox | ToB / ToC | High customisation (enterprise-specific requirements; cost/performance tuning); true kernel isolation | Cost, operational overhead |
| **Session** | Strong (Hyper-V isolated session) | Fast (< 1 s) | Good | ACA Dynamic Sessions | ToC interactive / short-lived jobs | Managed, serverless; ideal for one-time code execution | Limited customisation; not suited for long-running agents |
| **Sandbox** | Strong (service-managed sandbox isolation, micro-VM boundary) | Fast (< 2 s) | Good with scale-to-zero | ACA Sandbox | ToC / ToB long-running agents | Strong isolation with lifecycle control (suspend/resume/snapshots) | Less infrastructure control than AKS |
| **Container** | Medium (namespace) | Fast (< 2 s) | Good with scale-to-zero | ACA, AKS | ToB / ToC | Mature ecosystem, OCI | Shared kernel |
| **Process** | Weak (OS process) | Fastest (< 0.5 s) | Best | App Service, Functions | ToC low-risk | Minimal overhead | Noisy-neighbour risk |
| **Serverless** | Medium | Fast (< 2 s) | Best (pay-per-exec) | Azure Functions, ACA Jobs | ToC stateless | Zero infra ops | Stateless by design |
| **VM** | Strongest | Slowest (> 30 s) | Poorest | Azure VM | Legacy | Full control | Cold-start, cost |

### 2.2 Azure Resource Comparison

| Azure Resource | Technique | Isolation level | Scale-to-zero | State persistence | Entra ID integration | APIM integration | Best for |
|---|---|---|---|---|---|---|---|
| **Foundry Hosted Agent** | Managed agent runtime | Strong, Managed (per-agent) | ✅ Native | ✅ Built-in | ✅ Native | ✅ Native | ToB managed, fastest on-ramp |
| **AKS + agent-sandbox** | Micro-VM or Container | Strong, Micro-VM | ✅ Custom | ✅ Custom | ✅ Workload Identity for Pods | ✅ | ToB: high customisation for enterprise-specific technical requirements; ToC: high customisation for cost/performance tuning |
| **ACA Dynamic Sessions** | Hyper-V isolated session pool | Strong (per-session, Hyper-V boundary) | ✅ Native | ✅ via Blob | ✅ Workload Identity | ✅ | ToC short-lived / one-time code execution; not ideal for persistent long-running agents |
| **ACA Sandbox** | Service-managed sandbox (micro-VM boundary) | Strong, Micro-VM (per-sandbox) | ✅ Native | ✅ via Blob | ✅ Workload Identity | ✅ | ToC / ToB long-running agents; strong isolation + lifecycle control |
| **Azure Container Apps** | Container | Medium (namespace) | ✅ Native | ✅ via Blob | ✅ Workload Identity | ✅ | ToB / ToC general |
| **Azure App Service** | Process / Container | Weak–Medium | ❌ (min 1 instance) | ✅ | ✅ | ✅ | Simple ToC web apps |
| **Azure Functions** | Serverless | Medium | ✅ Native | Limited | ✅ | ✅ | ToC stateless tasks |
| **Virtual Machine** | VM | Strongest | ❌ | ✅ | ✅ | ✅ | Legacy / special hardware |

---

## 3. Solutions Selected and Rationale

Three complementary solutions are recommended, each optimised for a distinct operational profile.

| # | Solution | Scenario | Key reason |
|---|---|---|---|
| **A** | Azure AI Foundry Host Agent | ToB managed | Fully managed; native agent lifecycle, state, auth; built-in governance & security; fastest time-to-value |
| **B** | AKS + agent-sandbox | ToB / ToC | High customisation is the core value. **ToB:** customise to meet enterprise-specific technical requirements (Micro-VM isolation via Kata Containers, custom networking, compliance); **ToC:** customise for cost/performance tuning (Spot node pools, right-sized SKUs, hibernate/scale-to-zero); `Sandbox` CRD lifecycle across both |
| **C** | ACA Sandbox | ToC / ToB long-running agents | Service-managed sandbox isolation (micro-VM boundary); long-running agent support; lifecycle control; true scale-to-zero |

> [!important]
> **Why ACA Sandbox instead of ACA Dynamic Sessions for Solution C?**  
> ACA Dynamic Sessions is optimised for **one-time or short-lived code execution** (e.g. code interpreter tasks, ephemeral sandboxes). It evicts sessions aggressively and is not designed for long-running stateful agents. **ACA Sandbox** provides strong, service-managed sandbox isolation with lifecycle control (create/suspend/resume/delete), making it a better fit for persistent, long-running agent workloads. ACA Sandboxes are generally available; validate regional availability, quotas, service limits, and SLA requirements for production workloads.  
> ACA Dynamic Sessions is retained in the comparison tables (Sections 2.1 and 2.2) as a valid option for short-lived execution scenarios.
>
> **Why not Azure Functions or App Service?**  
> Functions are stateless by design and do not support persistent session contexts without external state management complexity. App Service does not natively scale to zero and carries higher idle cost.

---

## 4. Implemented Features

The table below maps each technical requirement to the implementation approach for all three selected solutions.

| # | Requirement | Foundry Host Agent (A) | AKS + agent-sandbox (B) | ACA Sandbox (C) |
|---|---|---|---|---|
| 1 | **State & context persistence** | Built-in agent state store (Cosmos/Blob) | Azure Blob (per-agent JSON, saved on every change) | Azure Blob (per-agent JSON, saved on every change) |
| 2 | **Fast start / scale-to-zero** | Native agent idle eviction + warm resume | agent-sandbox lifecycle: pause / resume / hibernate; state already durable in Blob; optional SandboxWarmPool | ACA Sandbox container pool; idle timeout = 15 min; state already durable in Blob |
| 3 | **Isolation** | Per-agent managed sandbox | Kata Container Micro-VM per agent; NetworkPolicy + Namespace isolation | Service-managed sandbox isolation (micro-VM boundary) per sandbox |
| 4 | **Entra ID authentication** | Native AAD integration; user-assigned Managed Identity | AAD Workload Identity for Pods | ACA Workload Identity (UAMI) + Entra ID token validation at ingress |
| 5 | **AI Gateway (APIM)** | APIM policy routes all LLM calls | APIM gateway policy; JWT validation | APIM gateway policy; JWT validation |
| 6 | **Cost saving** | Scale-to-zero after 15 min idle | agent-sandbox hibernation; Spot Node Pool for worker nodes; Blob Cool tier for state | True serverless; container destroyed after idle |

---

## 5. Key Technical Considerations

### 5.1 State Persistence Design

```
Lifecycle event          Action
─────────────────────    ─────────────────────────────────────────────────────────
New agent started  →  Load state directly from Azure Blob (per-agent JSON)
Active conversation   →  Persist state to Azure Blob on every change
                         (after each chat turn: message sent + response received)
Scale-to-zero trigger →  No flush needed — latest state is already durable in Blob
New request arrives   →  Restore from Azure Blob
```
> [!note]
> **Single source of truth: Azure Blob Storage.** Each agent stores its state as
> `<AGENT_ID>.json` in the `agent-state` container. There is no separate hot cache
> (no Redis): the agent writes to Blob on every state change, so the latest state
> is always durable and recoverable after a restart, hibernation, or scale-to-zero.
> Use Blob **Cool tier** with **versioning** for cost-effective, recoverable state.

### 5.2 Fast-Start Optimisation (To Be Added)

- **Pre-warmed instance pool**: keep a minimum of 1 standby instance per solution to absorb burst (configurable; set to 0 for pure cost-saving).
- **Lightweight checkpoint format**: serialise only conversation history + tool state; avoid full process memory dumps.
- **Container image caching**: pin base image layers in Azure Container Registry geo-replication.

### 5.3 Entra ID Auth Architecture

> [!note]
> **User → agent authentication is out of scope for this workshop.** Identity is
> only enforced on the hops **between the agent and the model**, described as two
> paths (see [6.0 Two Access Paths](#60-two-access-paths-shared-model)):
>
> - **Path 1** (`Agent → APIM API → LLM`): the agent presents an
>   **agent-generated Entra ID token** to the APIM API, and APIM calls the
>   Foundry LLM with its **managed identity**.
> - **Path 2** (`Agent → Foundry project → LLM`, Solution A
>   only): the hosted agent uses the **Foundry-assigned identity**
>   to call its Foundry project endpoint and invoke the model directly, **without going through the APIM AI gateway**.

```
Path 1 (all solutions)                     Path 2 (Solution A hosted agent only)
──────────────────────────────            ─────────────────────────────────────────
👤 User                                    👤 User
   │ (no auth in workshop)                     │ (no auth in workshop)
   ▼                                           ▼
agent instance                             Foundry hosted agent
   │ agent-generated Entra ID token            │ Foundry-assigned identity
   ▼                                           ▼
APIM API                                Foundry project (direct, bypasses APIM)
   │ validate-jwt                              │ direct model invocation
   │ then APIM managed identity → Foundry      ▼
   ▼                                       LLM in Foundry project
LLM in Foundry project
```

- **ToB**: Entra ID App Registration with RBAC roles; Managed Identity per agent. The agent's UAMI / Workload Identity is used to obtain the token for the APIM API (Path 1).
- **ToC**: Entra External ID (B2C) may front the user-facing app, but user → agent auth is not covered by this workshop; the agent → model hops still use managed identity.

### 5.4 APIM AI Gateway Pattern

Key APIM policies applied to the LLM backend:
1. `validate-jwt` — verify the **agent-generated Entra ID token** on the `Agent → APIM API` hop (Path 1). APIM then calls Foundry with its **UAMI**.
2. `rate-limit-by-key` — per agent instance token quota. (To Be Added)
3. `azure-openai-token-limit` — semantic token counting.
4. `retry` — automatic retry on 429 / 5xx with exponential back-off. (To Be Added)
5. `cache-lookup` / `cache-store` — response caching for identical prompts. (To Be Added)

---

## 6. Solution Architectures

### 6.0 Two Access Paths (shared model)

Every solution routes traffic from the user to the model over one of two paths.
In this workshop, **user → agent authentication is out of scope**; identity is
only enforced on the hops between the agent and the model:

- **Path 1 — `Agent → APIM API → LLM in Foundry project`**
  - `Agent → APIM API`: the agent **dynamically generates an Entra ID token**
    and presents it to the APIM API (`validate-jwt`).
  - `APIM API → LLM in Foundry project`: APIM authenticates to Foundry with
    its **managed identity**.
- **Path 2 — `Agent → Foundry project → LLM in Foundry project` (direct, without APIM AI gateway)**
  - `Agent → Foundry project → LLM`: the hosted agent calls its own Foundry
    project endpoint and model deployment directly using the **identity Foundry
    assigns to the hosted agent**, **without going through the APIM AI gateway**.

| Solution | Path 1 | Path 2 |
|---|:---:|:---:|
| A — Foundry Hosted Agent (Foundry-managed / BYO-AKS) | ✅ | ✅ |
| B — AKS + agent-sandbox | ✅ | — |
| C — ACA Sandbox | ✅ | — |

> [!note]
> Path 2 is available **only to the Foundry hosted agent in Solution A**, because
> only a hosted agent is managed by a Foundry project and receives a
> Foundry-assigned identity (in this workshop, the BYO-AKS option defaults to Path 1). Solutions B and C run the agent outside Foundry, so
> they always reach the model through Path 1.

---

### Solution A — Azure AI Foundry Host Agent (ToB Managed)

Solution A delegates agent versioning, endpoints, identity, and lifecycle management to Microsoft Foundry, with **two runtime hosting options**:
- **Option 1 — Foundry-managed infrastructure**: the agent runs in Microsoft Foundry's managed compute environment out of the box.
- **Option 2 — BYO-AKS (customer-managed AKS)**: the agent runs in an Azure Linux `KataVmIsolation` micro-VM sandbox node pool on a customer-managed AKS cluster (with dedicated Private Link session snapshot storage), while Microsoft Foundry continues to manage the agent.

Model access supports **Path 1 (via APIM API)** and **Path 2 (direct to the Foundry project, without the APIM AI gateway)**; in this workshop, the BYO-AKS option fixes model routing to Path 1 (through the shared APIM `/foundry-aks` route).

```mermaid
flowchart TD
    user["👤 Enterprise User"]
    subgraph runtime["Microsoft Foundry Hosted Agent (managed by Foundry)"]
        hosted["Option 1: Foundry-managed infrastructure"]
        byoaks["Option 2: BYO-AKS (customer-managed AKS)\nAzure Linux KataVmIsolation sandbox node pool"]
    end
    state["State / Snapshot Storage\n(Azure Blob Storage / dedicated BYO-AKS snapshot storage)"]
    foundryproj["Foundry project endpoint\n(Path 2 direct, bypasses APIM)"]
    apimApi["APIM API\n(Path 1: /foundry or /foundry-aks)"]
    llm["LLM in Foundry project"]

    user -->|"HTTPS (no auth in workshop)"| runtime
    runtime <-->|"read/write state & snapshots"| state
    %% Path 1: via APIM AI gateway
    runtime -->|"Path 1 (gateway): agent-generated Entra ID token"| apimApi
    apimApi -->|"validate-jwt + APIM managed identity"| llm
    %% Path 2: direct to Foundry project, without APIM
    runtime -->|"Path 2 (direct): Foundry-assigned identity"| foundryproj
    foundryproj -->|"direct model call (no APIM AI gateway)"| llm
```

**Workflow:**
1. User sends a request to the Foundry hosted agent (user → agent auth is out of scope in this workshop); the agent runs on either **Foundry-managed infrastructure** or a **BYO-AKS sandbox node pool**.
2. The hosted agent loads its instance state from storage (in BYO-AKS mode, dedicated session snapshot storage is accessed over Private Link).
3. The agent reaches the model through either path:
   - **Path 1 (`gateway`):** the agent generates an Entra ID token and calls the **APIM API** (`/foundry` for Option 1, `/foundry-aks` for Option 2 BYO-AKS); after `validate-jwt`, APIM calls the LLM in the Foundry project using its **managed identity**.
   - **Path 2 (`direct`):** the agent uses its Foundry-assigned identity to **call the Foundry project endpoint directly** and invoke the LLM in the project, **without passing through the APIM AI gateway**.
4. The agent persists updated state to storage after each turn; the response streams back to the user.
5. If idle > 15 min, the hosted runtime evicts/reclaims the instance; the latest state is already persisted and restored on the next request.

---

### Solution B — AKS + agent-sandbox (ToB / ToC — High Customisation)

Solution B uses **Path 1 only**.

**Shared infrastructure:** Module 01 creates `sboxvnet-<SN>` (`10.40.0.0/16`), `aks-subnet` (`10.40.16.0/20`), `aca-subnet` (`10.40.32.0/23`, delegated to `Microsoft.App/environments`), and `private-link-subnet` (`10.40.1.0/24`), with Blob Private Endpoint and Private DNS enabled by default. Storage public network access policy is unchanged. Module 03 names the AKS node resource group `<RESOURCE_GROUP>-aks-node-<SN>`.

Module 03 uses Azure CNI Overlay (pods `10.42.0.0/16`, services `10.41.0.0/16`, DNS `10.41.0.10`) and places both system and Kata node pools in `aks-subnet`. A precreated control-plane UAMI receives Network Contributor on the VNet; kubelet receives AcrPull and Storage Blob Data Contributor, while the application UAMI uses Workload Identity for APIM. The app does not register a Foundry agent.

Build the image separately with `build-container-image.sh` in Module 03 before AKS preparation; `prepare-agent-sandbox.sh` no longer builds it. Older auto-VNet AKS clusters require an intentional recreation/migration plan, not an assumed in-place conversion.

> [!tip]
> **Positioning:** The same AKS + agent-sandbox stack serves both audiences through
> its **high customisability**:
> - **ToB** — customise to satisfy enterprise-specific technical requirements
>   (Micro-VM isolation, custom networking, compliance controls).
> - **ToC** — customise for cost and performance tuning (Spot node pools,
>   right-sized SKUs, aggressive hibernate/scale-to-zero).

```mermaid
flowchart TD
    user["👤 Enterprise User"]
    ctrl["agent-sandbox controller\n(Sandbox CRD)"]
    kata["Sandbox pod\n(Kata Container, Micro-VM isolation,\nWorkload Identity)"]
    blob["Azure Blob Storage\n(per-agent JSON state)"]
    apimApi["APIM API\n(Path 1 entry)"]
    llm["LLM in Foundry project"]

    user -->|"HTTP (no auth in workshop)"| kata
    ctrl -->|"reconcile / pause / resume"| kata
    kata <-->|"read/write state"| blob
    kata -->|"Path 1: agent-generated Entra ID token"| apimApi
    apimApi -->|"APIM UAMI"| llm
```

**Workflow:**
1. User sends a request to the agent's Sandbox pod (user → agent auth is out of scope in this workshop).
2. The `agent-sandbox` controller reconciles the `Sandbox` CR for this agent — a stateful, singleton pod with stable identity.
3. If warm/running, the request reaches the existing Sandbox pod (< 1 s) and state is loaded from Blob; if hibernated, the controller resumes the Sandbox, which reloads its state directly from the Blob JSON.
4. The agent reaches the model via **Path 1**: it generates an Entra ID token (backed by AKS Workload Identity) and calls the **APIM API**; APIM then calls the LLM in the Foundry project using its **UAMI**.
5. The agent persists updated state to Blob after each turn.
6. On idle, the Sandbox is paused/hibernated (scale-to-zero); no flush is needed because state was persisted to Blob on every change. An optional `SandboxWarmPool` keeps pre-warmed sandboxes for fast allocation.

---

### Solution C — ACA Sandbox (ToC / ToB Long-Running Agents)

Solution C uses **Path 1 only**.

Module 04 reuses Module 01's VNet, subnet delegation, Blob Private Endpoint and DNS. Only connect the SandboxGroup to the existing `aca-subnet`; no AKS is required. If skipping Module 03, first run `bash ../module-03/build-container-image.sh` from Module 04. This builds `agent-host:${IMAGE_TAG:-latest}` in the shared ACR.

> [!important]
> **Note:** Azure Container Apps Sandboxes are **generally available**. Review the [feature documentation](https://learn.microsoft.com/en-us/azure/container-apps/sandboxes-overview) for regional availability, quotas, service limits, and SLA details before adopting for production workloads.
>
> **ACA Dynamic Sessions vs ACA Sandbox:** ACA Dynamic Sessions is designed for **short-lived, one-time code execution** (e.g. ephemeral code interpreter tasks). Its aggressive session eviction makes it unsuitable for long-running stateful agents. ACA Sandbox provides service-managed sandbox isolation with lifecycle control and persistent state semantics, making it a better fit for long-running agent workloads.

```mermaid
flowchart TD
    user["👤 Consumer / Enterprise User"]
    aca["ACA Sandbox\n(sandbox-isolated instance per agent,\nmicro-VM boundary, UAMI / Workload Identity)"]
    blob["Azure Blob Storage\n(per-agent JSON state)"]
    apimApi["APIM API\n(Path 1 entry)"]
    llm["LLM in Foundry project"]

    user -->|"HTTPS (no auth in workshop)"| aca
    aca <-->|"read/write state"| blob
    aca -->|"Path 1: agent-generated Entra ID token"| apimApi
    apimApi -->|"APIM UAMI"| llm
```

**Workflow:**
1. User sends a request to the agent container (user → agent auth is out of scope in this workshop).
2. ACA resolves the target agent container — resumes an existing (warm) sandbox or starts a new sandbox-isolated instance.
3. The agent container loads its state directly from Azure Blob.
4. The agent reaches the model via **Path 1**: it generates an Entra ID token (backed by its UAMI / Workload Identity) and calls the **APIM API**; APIM then calls the LLM in the Foundry project using its **UAMI**.
5. The agent persists updated state to Blob after each turn.
6. Idle detection: after 15 min, ACA scales the container to zero; no flush needed — state was persisted to Blob on every change.
7. The next request restores state from Azure Blob.

---

*Document version 1.0 — prepared for the Azure AI Agent Hosting Workshop*
