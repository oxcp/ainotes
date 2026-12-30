# Module 5 — Summary and Resource Cleanup (5 min)

> 🌐 语言 / Language: **English** | [中文](README_CN.md)

[⬆ Back to Workshop Home](../readme.md)

## Overview

Recap the three solutions, review selection guidance, cost optimization, and production-hardening recommendations, then release workshop resources when you are not continuing with Module-06 or have completed it.

---

## Solution Comparison Recap

| Dimension | Solution A — Foundry Hosted Agent | Solution B — AKS + agent-sandbox | Solution C — ACA Sandbox |
|---|---|---|---|
| **Isolation** | Managed (per-agent) | Micro-VM (Kata Containers) | Service-managed sandbox isolation (micro-VM boundary) |
| **Scale-to-zero** | ✅ Native | ✅ agent-sandbox hibernate | ✅ Native |
| **State persistence** | ✅ Built-in | Azure Blob (per-agent JSON) | Azure Blob (per-agent JSON) |
| **Entra ID auth** | ✅ Native | AAD Workload Identity | UAMI Workload Identity |
| **APIM integration** | ✅ Native | ✅ Configurable | ✅ Configurable |
| **Operational complexity** | Low | High | Medium |
| **Cost** | Pay-per-exec | agent-sandbox hibernate + Spot | Serverless |
| **Best for** | ToB managed fast on-ramp; strong governance and security | ToB / ToC — high customization (enterprise-specific requirements; cost/performance tuning) | ToC / ToB long-running, serverless agents |
| **Status** | GA | GA | GA |

---

## Decision Guidance

```
┌─────────────────────────────────────────────────────────────────┐
│  Which solution should I choose?                                │
├─────────────────────────────────────────────────────────────────┤
│  Fastest managed on-ramp for enterprise?                        │
│    → Solution A (Azure AI Foundry Hosted Agent)                 │
│                                                                 │
│  Long-running stateful agents, strong isolation, serverless?    │
│    → Solution C (ACA Sandbox)                                   │
│                                                                 │
│  Maximum customization (enterprise reqs or cost/perf tuning)?   │
│    → Solution B (AKS + agent-sandbox)                           │
│                                                                 │
│  One-time / short-lived code execution (e.g. code interpreter)? │
│    → ACA Dynamic Sessions (not covered in depth, see note)      │
└─────────────────────────────────────────────────────────────────┘
```
> [!IMPORTANT]
> **ACA Dynamic Sessions** is designed for **one-time or short-lived code execution** (e.g. sandboxed code interpreter tasks). Its aggressive session eviction makes it unsuitable for long-running stateful agents. Use **ACA Sandbox** for persistent agent workloads.

---

## Cost Optimization Tips

| Lever | Impact | Applies to |
|---|---|---|
| Scale-to-zero (15-min idle) | Eliminate compute cost during off-hours | A · B · C |
| APIM Basic v2 SKU | Eligible for Foundry native AI Gateway; fixed baseline cost | A · B · C |
| Blob Cool tier for cold state | ~50% cheaper than Hot tier | A · B · C |
| Blob lifecycle management | Auto-tier or expire stale agent state to reduce storage cost | A · B · C |
| AKS Spot Node Pool | Up to 90% discount for interruptible workloads | B |
| Azure OpenAI PTU (reserved throughput) | Predictable cost for high-volume ToB | A · B · C |
| agent-sandbox WarmPool tuning | Balance cold-start latency vs compute savings | B |

---

## Production Hardening Checklist

- [ ] Enable private networking (VNet injection) for APIM and AKS
- [ ] Enable Blob Storage versioning and soft delete for state recovery
- [ ] Apply Azure Policy for resource compliance (tags, SKU restrictions)
- [ ] Set up Azure Monitor alerts for APIM 4xx/5xx error rates
- [ ] Enable Defender for Containers on AKS
- [ ] Configure Conditional Access policies in Entra ID for ToB scenarios
- [ ] Test BCDR: verify agent state restores from Blob after a pod/container restart
- [ ] Validate ACA Sandbox regional availability, quotas, service limits, and SLA before production

---

## Resource Cleanup

> [!WARNING]
> - **Do not release resources yet if you plan to continue with Module-06.** Module-06 depends on the shared infrastructure created by Modules 01–04.
> - If you are not continuing with Module-06, run this module's [cleanup.sh](./cleanup.sh) to release Modules 01–04 resources.
>   - If you deployed **Module-02 Option 2 (Foundry on AKS)**, first run [module-02/foundry-on-aks/cleanup.sh](../module-02/foundry-on-aks/cleanup.sh) (`--execute`, typing `delete foundry-on-aks` when prompted) to delete and permanently purge `foundry-aks-<SN>` and remove `aks-foundry-aks-<SN>` and its dedicated snapshot resources. If you run this module's [cleanup.sh](./cleanup.sh) directly while `aks-foundry-aks-<SN>` is still present, it will refuse to proceed and prompt you to complete the `module-02/foundry-on-aks` cleanup first.
> - If you have started or completed Module-06, first run [cleanup.sh](../module-06/cleanup.sh) following the [Module-06 cleanup instructions](../module-06/readme.md). After it succeeds, run this module's [cleanup.sh](./cleanup.sh) to release Modules 01–04 resources.

Run the commands from the `agenthost` directory in a Bash environment signed in to Azure. First confirm the subscription and preview the cleanup plan:

```bash
az account show --query '{subscription:id,name:name}' -o table
bash module-06/cleanup.sh  # Skip this step if Module-06 resource deployment has not started
bash module-05/cleanup.sh
```

After confirming the targets and backing up important data, execute in order:

```bash
bash module-06/cleanup.sh --execute # Skip this step if Module-06 resource deployment has not started

bash module-05/cleanup.sh --execute # Interactive prompt for Foundry account purge
# Or specify non-interactively:
# bash module-05/cleanup.sh --execute --purge-foundry yes   # Permanently purge soft-deleted Foundry accounts
# bash module-05/cleanup.sh --execute --purge-foundry no    # Keep Foundry accounts soft-deleted (48h)
```

Module-06 requires typing `delete module-06`; this module requires `delete <resource-group-name>`, defaulting to `delete rg-agenthost-workshop`. When `--purge-foundry` is omitted, `--execute` also asks whether to permanently purge soft-deleted Foundry accounts (`foundry-agenthost-<SN>` / `foundry-aks-<SN>`): **if not purged**, they remain in soft-delete for 48 hours (recoverable, but their custom subdomain names stay reserved and cannot be reused with the same `<SN>`); **if purged**, they are permanently deleted and cannot be recovered. Stop on any failure and investigate the error rather than continuing deletion. Use the same environment variables for preview and execution.

The script uses existing environment variables first, applying these defaults when they are unset or empty:

| Environment variable | Default |
|---|---|
| `RESOURCE_GROUP` | `rg-agenthost-workshop` |
| `SUBSCRIPTION_ID` | The active Azure CLI subscription |
| `DEPLOYMENT_SN` | The target resource group's `deploymentSN` tag; an existing value must match the tag or cleanup stops. Required explicitly if the group is already absent |
| `AKS_NAME` | `aks-agenthost-<deploymentSN>` |
| `DEPLOYMENT_NAME` | `main-<deploymentSN>` |
| `PURGE_FOUNDRY` | Unset (prompts interactively during `--execute`, default `no`); accepts `yes` or `no`, overridden by `--purge-foundry` |

For example: `RESOURCE_GROUP=<resource-group> SUBSCRIPTION_ID=<subscription GUID> bash module-05/cleanup.sh`. The script deletes the entire selected resource group and the AKS node resource group shown in the preview; inspect both carefully.

By default, the script cleans up `rg-agenthost-workshop` in this order (environment overrides select the corresponding targets):

1. Delete `aks-agenthost-<deploymentSN>` and wait for completion. Read its node resource group from AKS before deletion; if AKS is already absent, use the workshop convention `<RESOURCE_GROUP>-aks-node-<SN>`. AKS normally deletes its node resource group automatically; explicitly delete it if it remains, and verify it is absent before continuing.
2. Delete the entire `rg-agenthost-workshop` and verify that the group no longer exists. Azure removes its resources and resource-group deployment records together.
3. Handle soft-deleted Foundry accounts (`foundry-agenthost-<SN>` and `foundry-aks-<SN>`): permanently purge them if `--purge-foundry yes` (or `y`/`yes` at the prompt) was chosen, or leave them in 48-hour soft-delete if `no`.
4. Delete only the subscription deployment `main-<deploymentSN>` and verify its removal, leaving unrelated subscription deployment records untouched. Before any deletion, the script reads and saves `deploymentSN` from the resource group's tags. Missing or invalid values stop cleanup instead of guessing a deployment name.

> [!tip]
> If the main group was deleted but a later step failed, rerun with the original `DEPLOYMENT_SN` explicitly set to finish cleanup without needing the deleted tag.

**Resource-group deletion removes every remaining resource and its data in the selected groups, including resources not created by the workshop**; inspect their contents first. Back up valuable Sandbox state outside these groups; group-local snapshots are not an external backup. Deletion or verification failure stops later steps. Deleting deployment records alone does not delete deployed resources. This script does not remove local kubeconfig entries, Entra app registrations, or independent resources in other groups; review those separately.

---

## Next Steps

- Review the [Agent Hosting on Azure Workshop](../module-00/design.html) design document
- Explore the [Azure AI Foundry documentation](https://learn.microsoft.com/en-us/azure/ai-studio/)
- Review [ACA Sandbox overview](https://learn.microsoft.com/en-us/azure/container-apps/sandboxes-overview) for production readiness
- Explore [agent-sandbox](https://github.com/kubernetes-sigs/agent-sandbox) `SandboxWarmPool` for pre-warmed sandboxes in Module 3

---

*Core workshop complete — Agent Hosting on Azure, 135 minutes.*

Continue with [Module 06: Multi-Agent Business Scenarios](../module-06/readme.md) for a suggested
60-minute extension; the core workshop plus this extension totals 195 minutes (3 hours 15 minutes).

---

[⬆ Back to Workshop Home](../readme.md)
