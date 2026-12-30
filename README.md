# AI Notes

> 🌐 语言 / Language: **English** | [中文](README_CN.md)

A collection of hands-on workshops, tools, deployment guides, technical deep dives, and model evaluations focused on AI infrastructure and cloud-native workloads on Azure.

The repository combines runnable scripts and infrastructure templates with detailed documentation. Topics include hosting AI agents, distributed inference and fine-tuning, AKS networking and observability, and comparisons of foundation-model capabilities.

## Browse the Content

The easiest way to explore the repository is through the [AI Notes site](https://oxcp.github.io/ainotes/). Its Markdown viewer provides GitHub-style rendering, code-copy controls, embedded videos, a clickable table of contents for long articles, and navigation for multi-module workshops.

### Local Preview

After cloning the repository, you can browse its contents locally with a display similar to GitHub pages. See the [local preview guide](preview.md) for setup instructions.

### Workshops and Hands-on Guides

| Area | Description |
|---|---|
| [Agent Hosting on Azure](agenthost/readme.md) | A modular workshop with core and extended sections. The core compares Microsoft Foundry hosted agents, AKS with `agent-sandbox`, and Azure Container Apps Sandboxes for enterprise and consumer scenarios, covering shared infrastructure, identity, state persistence, isolation, lifecycle management, cost, and production hardening. The extended section hosts five agents using A2A communication and LangGraph orchestration for data processing, enterprise knowledge bases, business analysis, and planning, with Azure HorizonDB (default) or Azure Database for PostgreSQL Flexible Server for structured and vector data storage and retrieval. |
| [AKS Agent Sandbox and AI Gateway Response Cache Lab](aks-agent-sandbox/README.md) | Validates AKS Kata VM isolation v2, the Agent Sandbox / Pod Snapshot extensions, and APIM AI Gateway with Azure Managed Redis (AMR) as a semantic response cache. Covers warm-pool claims, the management portal, process-state restore, model-answer reuse and cache provenance. After setup, use the [English demo guide](aks-agent-sandbox/demo.md) for Sandbox and snapshots, and the [README cache demo](aks-agent-sandbox/README.md#72-amr-as-the-ai-gateway-response-cache) for AMR. |
| [CetiRun Hands-on Lab](cetirun-lab/README.md) | Hands-on lab for CetiRun, an open-source Agent Runtime on AKS. Guides learners through building an on-call assistant with Hermes, persistent HOME storage, reusable handoff Skills, cross-session memory, suspend/resume lifecycle, AI Gateway model/budget checks, read-only cluster diagnostics, and Azure Agent Identity, along with staged automated installation scripts and slides. Guides are in Chinese. |
| [Azure AI Infrastructure Workshop](azure-ai-infrastructure-workshop/README.md) | End-to-end labs for AKS with KAITO, Anyscale on Azure, Ray Data/Serve/Train, Microsoft Foundry managed compute, partner models, and observability. |
| [Anyscale on AKS](anyscale-on-aks/README.md) | Scripts and guidance for deploying the Anyscale Operator on AKS and running distributed model inference and fine-tuning with Ray. A [Chinese guide](anyscale-on-aks/README_CN.md) is also available. |
| [Anyscale on Azure](anyscale-on-azure/README.md) | Microsoft Entra service principal setup for Anyscale Kubernetes Operator authentication, with a masked example response and a [permission-check script](anyscale-on-azure/check_permission.sh). |
| [CNI on AKS](cni-on-aks/README.md) | A hands-on guide to managing and installing a Container Network Interface (CNI) on AKS, including creating a BYO CNI cluster, installing Cilium, and validating network connectivity. |
| [AKS GitOps with Flux and ACR Artifact Cache](gitops-acr-cache/README.md) | An outbound-first image delivery architecture for restricted enterprise networks, combining Flux image automation, pull-request approval, and on-demand caching from an upstream ACR to a downstream ACR. Includes deployment and verification scripts and a [minimal GitOps demo](gitops-acr-cache/gitops/README.md). Guides are in Chinese. |
| [Azure Metrics to Prometheus and Grafana](azmon-export-to-prometheus/README.md) | A practical guide for exporting Azure Monitor metrics in Prometheus format and visualizing them with Grafana. |
| [Istio Monitoring on AKS](istio-on-aks/monitoring/README.md) | A consolidated observability guide for the AKS Istio add-on, including metrics, access logs, tracing, and supporting tools. |
| [E2B Embed on Azure](e2b-on-azure/Embed/quick-install.md) | Install guides to deploy a single Azure VM Scale Set instance. Links within the guide lead to advanced configurations for an existing VNet or Storage Private Link. |

### Tools

| Tool | Description |
|---|---|
| [Azure Checklist](azure-checklist/README.md) | Best-practice reference checklists for Azure service architecture design, configuration, and operations and maintenance, using data from the Azure-maintained [Azure/review-checklists](https://github.com/Azure/review-checklists/) repository. The [web tool](azure-checklist/web/index.html) fetches and displays the source data, with filtering and locally saved review statuses and comments. A local PowerShell script combines checklist data with an Excel template to generate a new `.xlsm` workbook for local review and use. |

### Technical Notes and Evaluations

| Area | Description |
|---|---|
| [Code Generation Across Models](codegen-compare-across-models/README.md) | General and real-world comparisons of code-generation models, with prompts, generated outputs, examples, and benchmark notes. |
| [Models in Bio and Healthcare](models-healthcare/models-in-Bio-Healthcare-industry.md) | Comparisons of foundation models for biomedical and healthcare scenarios. |
| [Medical Image Model Comparison](models-healthcare/model-4-SKH-TC.md) | Evaluation notes for models used in medical-image scenarios. |
| [Multi-cluster Kubernetes Management](multi-k8s-mgmt/multiclustermgmt.md) | Notes on approaches and tools for managing multiple Kubernetes clusters. |

### Benchmark and Test Reports

| Report | Description | Languages |
|---|---|---|
| AKS + Azure Elastic SAN: 120K-Scale AI Agent Infrastructure Test | Scale validation of 120,000 Pods with persistent volumes, covering resource and capacity design, deployment limits and measured rates, test methodology, per-round volume provisioning and Pod readiness results, and production deployment recommendations. | [English](test-report/AKS+ESAN-AIAgent-benchmark-report-en.md) · [简体中文](test-report/AKS+ESAN-AIAgent-benchmark-report-cn.md) |

## Repository Structure

```text
agenthost/                       Agent-hosting workshop and deployment assets
aks-agent-sandbox/              AKS Agent Sandbox and AI Gateway: Kata v2, snapshot restore, AMR response cache
anyscale-on-aks/                 Anyscale Operator, Ray serving, and training examples
anyscale-on-azure/               Anyscale on Azure introduction, operator identity setup, and permission-check script
azmon-export-to-prometheus/      Azure Monitor metrics exporter guide and manifests
azure-ai-infrastructure-workshop/ Multi-track Azure AI infrastructure labs
azure-checklist/                Azure best-practice checklist web tool and local Excel generation script
cetirun-lab/                    CetiRun on AKS hands-on lab, automated setup scripts, and slides
cni-on-aks/                      AKS CNI management and Cilium installation guide
codegen-compare-across-models/   Code-generation comparisons and source material
e2b-on-azure/Embed/              E2B Embed deployment guides and vendored Azure runtime
gitops-acr-cache/                AKS GitOps, Flux image automation, and ACR Artifact Cache guides and scripts
istio-on-aks/                    AKS Istio observability guidance
models-healthcare/               Healthcare and medical-model evaluations
multi-k8s-mgmt/                  Kubernetes multi-cluster management notes
test-report/                     AI infrastructure benchmark and scale-test reports
index.html                       GitHub Pages landing page
markdown-viewer.html             Shared Markdown renderer for the site
preview.html                     Local file browser with search and multi-select type filters
preview.cjs                      Read-only local HTTP server and repository directory API
code-viewer.html                 Syntax-highlighted code reader and JSON source/formatted/tree views
preview.md                       English local preview guide (Node.js and Docker)
preview_CN.md                    Chinese local preview guide (Node.js and Docker)
```

## Using the Repository

Most documents can be read directly on GitHub. The hands-on sections also include Bash scripts, Bicep templates, Kubernetes manifests, Python examples, and configuration files that can be used from a local clone.

```bash
git clone https://github.com/oxcp/ainotes.git
cd ainotes
```

Review the prerequisites and cleanup instructions in each workshop before deploying resources. Azure services used by the labs may incur charges.
