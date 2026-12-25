#!/usr/bin/env bash
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.
#
# CetiRun 可重复、分阶段、幂等自动化安装脚本
# 先从目标发布 tag 克隆仓库，再从仓库根目录运行：
#   git clone --branch v0.2.4 --single-branch https://github.com/Azure/cetirun.git
#   cd cetirun
# tag 检出会处于 detached HEAD；阶段 0 会另建并验证干净的发布 tag worktree。
# 用法示例：
#   bash setup/install.sh --config ~/.cetirun-v0.2.4/config.env
#   bash setup/install.sh --config ~/.cetirun-v0.2.4/config.env --from-stage 3
#   bash setup/install.sh --config ~/.cetirun-v0.2.4/config.env --only-stage 6
#   bash setup/install.sh --config ~/.cetirun-v0.2.4/config.env --dry-run

set -euo pipefail
umask 077

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# 默认运行选项
CONFIG_FILE=""
FROM_STAGE=0
ONLY_STAGE=""
AUTO_YES="false"
DRY_RUN="false"

# 配置项默认值
RELEASE_TAG="v0.2.4"
WORKTREE_DIR=""
PRIVATE_DIR=""
AZURE_SUBSCRIPTION=""
AZURE_LOCATION="westus2"
RESOURCE_GROUP=""
CLUSTER_NAME="akscetirun01"
DNS_PREFIX="dnscr"
NODE_RESOURCE_GROUP=""
KUBERNETES_VERSION="1.37"
AKS_SKU_TIER="Standard"

SYSTEM_VM_SIZE="Standard_D4s_v5"
SYSTEM_MIN_COUNT="2"
SYSTEM_MAX_COUNT="3"
AGENT_VM_SIZE="Standard_D8ds_v6"
AGENT_MIN_COUNT="1"
AGENT_MAX_COUNT="3"
AGENT2_VM_SIZE="Standard_D8ds_v6"
AGENT2_MIN_COUNT="1"
AGENT2_MAX_COUNT="3"
AVAILABILITY_ZONES="auto"

ADX_MODE="create"
ADX_SKU_NAME="Dev(No SLA)_Standard_E2a_v4"
ADX_SKU_TIER="Basic"
ADX_DISABLE_AUTO_STOP="true"

ENABLE_SHARED_SKILLS="false"
SHARED_SKILLS_STORAGE_ACCOUNT=""
SHARED_SKILLS_CONTAINER="aks-skills"
SHARED_SKILLS_STORAGE_CLASS="azureblob-nfs-premium"

DNS_MODE="azure-public-ip"
PUBLIC_IP_DNS_LABEL=""
CUSTOM_DOMAIN=""
TLS_MODE="selfsigned"
ACME_EMAIL=""
CERT_MANAGER_VERSION="v1.21.3"

KEY_VAULT_NAME=""
AUTO_KEYVAULT_PRIVATE_ENDPOINT="true"

MODEL_ROUTING_MODE="direct"
FOUNDRY_AUTH_MODE="entra-sp"
FOUNDRY_SUBSCRIPTION=""
FOUNDRY_RESOURCE_GROUP=""
FOUNDRY_RESOURCE_NAME=""
FOUNDRY_OPENAI_ENDPOINT=""
MODEL_NAME="gpt-5.4-mini"
MODEL_DEPLOYMENT_NAME="gpt-5.4-mini"
MODEL_BASE_NAME="gpt-5.4-mini"
MODEL_API_VERSION="2025-04-01-preview"

CETIADMIN_ENABLED="true"
CETIADMIN_MONTHLY_BUDGET_USD="300"
ENABLE_SANDBOX_EXECUTION="true"
SANDBOX_PLATFORM_CONFIGMAP="sandbox-platform"
ENABLE_GITHUB_OAUTH="false"
GITHUB_OAUTH_SECRET_NAME="github-oauth"
GITHUB_OAUTH_CLIENT_ID_FILE=""
GITHUB_OAUTH_CLIENT_SECRET_FILE=""
AUTO_INSTALL_TOOLS="true"

# 运行时解析变量（不打印敏感凭据）
SUB_ID=""
TENANT_ID=""
SUB_NAME=""
FOUNDRY_SUB_ID=""
RESOLVED_ZONES_BICEP="['1', '2', '3']"
KUBECONFIG_PATH=""

usage() {
  cat <<'EOF'
用法: bash setup/install.sh [选项]

请从已克隆的发布 tag 仓库根目录运行。tag 检出为 detached HEAD 是正常的；
阶段 0 会创建并验证一个干净的发布 tag worktree，后续阶段在该 worktree 中部署。

选项:
  --config <path>      指定仓库外的私有配置文件路径（参考 setup/config.example.env）
  --from-stage <0-6>   从指定阶段开始继续执行（默认: 0）
  --only-stage <0-6>   仅执行单个阶段
  --yes                跳过每阶段的交互式确认提示
  --dry-run            仅做只读预检与离线 plan，不写入 Azure、Entra 或集群
  -h, --help           显示此帮助信息

阶段列表:
  0  工具检查/安装（bicep, helm 3, kubectl 1.37+）与干净发布 tag 检出 + MCR 校验
  1  Azure 区域只读预检（AKS 1.37+、Istio、ADX SKU、配额、VM 可用区限制、账号权限）
  2  创建资源组、自动授予 AKS RBAC Cluster Admin、部署 AKS + ADX 并关闭 ADX 自动停止
  3  配置入口 DNS/TLS、HOME StorageClass、可选共享 Skills、Key Vault（含私有链路）、Entra 身份与证书
  4  配置 Foundry 认证（Entra SP 或 API Key）、创建 AI Gateway Secret、生成 environment.yaml 并运行 make deploy-plan
  5  运行 make deploy（启用 ENABLE_SANDBOX_EXECUTION 时自动注册 sandbox-platform ConfigMap 并启用 Sandbox 与 Portal 存储选项；public-tls 模式下运行 make deploy-verify）
  6  端到端只读验收（Helm release、Pod、CetiAdmin Kata/PVC、Sandbox 平台注册与 Portal 存储配置、HTTPS 入口、AI Gateway -> Foundry 实测、全局上下文保护）
EOF
}

log()  { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
warn() { printf '[%s] WARNING: %s\n' "$(date +%H:%M:%S)" "$*" >&2; }
die()  { printf '[%s] ERROR: %s\n' "$(date +%H:%M:%S)" "$*" >&2; exit 1; }

redact_uuids() {
  sed -E 's/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/<redacted-uuid>/g'
}

confirm_stage() {
  local title="$1"
  local detail="$2"
  echo ""
  echo "============================================================"
  echo "即将执行: ${title}"
  echo "${detail}"
  echo "============================================================"
  if [[ "$DRY_RUN" == "true" ]]; then
    log "[dry-run] 跳过写入阶段确认"
    return 0
  fi
  if [[ "$AUTO_YES" == "true" ]]; then
    log "[--yes] 已自动确认"
    return 0
  fi
  local ans=""
  read -r -p "确认继续执行此阶段？[y/N]: " ans
  [[ "$ans" =~ ^[Yy]$ ]] || die "用户取消执行（阶段: ${title}）"
}

prompt_if_empty() {
  local var_name="$1"
  local prompt_text="$2"
  local default_val="${3:-}"
  local current="${!var_name:-}"
  if [[ -n "$current" ]]; then
    return 0
  fi
  if [[ "$AUTO_YES" == "true" && -n "$default_val" ]]; then
    printf -v "$var_name" '%s' "$default_val"
    return 0
  fi
  local input=""
  if [[ -n "$default_val" ]]; then
    read -r -p "${prompt_text} [${default_val}]: " input
    input="${input:-$default_val}"
  else
    read -r -p "${prompt_text}: " input
  fi
  [[ -n "$input" ]] || die "缺少必填参数: ${var_name}"
  printf -v "$var_name" '%s' "$input"
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --config)      CONFIG_FILE="${2:?--config 需要文件路径}"; shift 2 ;;
      --from-stage)  FROM_STAGE="${2:?--from-stage 需要 0-6}"; shift 2 ;;
      --only-stage)  ONLY_STAGE="${2:?--only-stage 需要 0-6}"; shift 2 ;;
      --yes)         AUTO_YES="true"; shift ;;
      --dry-run)     DRY_RUN="true"; shift ;;
      -h|--help)     usage; exit 0 ;;
      *)             die "未知参数: $1（使用 --help 查看用法）" ;;
    esac
  done
}

load_and_complete_config() {
  if [[ -n "$CONFIG_FILE" ]]; then
    [[ -f "$CONFIG_FILE" ]] || die "找不到配置文件: ${CONFIG_FILE}"
    # shellcheck disable=SC1090
    source "$CONFIG_FILE"
  fi

  prompt_if_empty RELEASE_TAG "请输入 CetiRun 发布 tag（例如 v0.2.4）" "v0.2.4"
  WORKTREE_DIR="${WORKTREE_DIR:-$(dirname "$REPO_ROOT")/cetirun-${RELEASE_TAG}}"
  PRIVATE_DIR="${PRIVATE_DIR:-${HOME}/.cetirun-${RELEASE_TAG}}"
  KUBECONFIG_PATH="${PRIVATE_DIR}/kubeconfig"

  if [[ -z "$AZURE_SUBSCRIPTION" ]]; then
    local default_sub
    default_sub="$(az account show --query name -o tsv 2>/dev/null || true)"
    prompt_if_empty AZURE_SUBSCRIPTION "请输入目标 Azure 订阅名称或 ID" "$default_sub"
  fi

  prompt_if_empty AZURE_LOCATION "请输入目标 Azure 区域（例如 westus2）" "westus2"
  prompt_if_empty RESOURCE_GROUP "请输入集群资源组名称" "rg-cetirun"
  prompt_if_empty CLUSTER_NAME "请输入 AKS 集群名称" "akscetirun01"
  prompt_if_empty DNS_PREFIX "请输入 AKS DNS 前缀" "dnscr"
  NODE_RESOURCE_GROUP="${NODE_RESOURCE_GROUP:-${RESOURCE_GROUP}-nodes}"

  if [[ "$DNS_MODE" == "azure-public-ip" ]]; then
    prompt_if_empty PUBLIC_IP_DNS_LABEL "请输入公网 IP DNS 标签（区域内唯一小写）" "${CLUSTER_NAME}-cr"
  elif [[ "$DNS_MODE" == "custom" ]]; then
    prompt_if_empty CUSTOM_DOMAIN "请输入自定义公网域名（例如 portal.example.com）" ""
  else
    die "不支持的 DNS_MODE: ${DNS_MODE}（仅支持 azure-public-ip 或 custom）"
  fi

  if [[ "$TLS_MODE" == "public-tls" ]]; then
    prompt_if_empty ACME_EMAIL "请输入 Let's Encrypt ACME 通知邮箱" ""
  elif [[ "$TLS_MODE" != "selfsigned" ]]; then
    die "不支持的 TLS_MODE: ${TLS_MODE}（仅支持 selfsigned 或 public-tls）"
  fi

  if [[ "$MODEL_ROUTING_MODE" != "direct" ]]; then
    die "当前自动化脚本支持 MODEL_ROUTING_MODE=direct；如需 auto 模式请参考文档配置 Decision-1"
  fi

  if [[ "$ENABLE_SANDBOX_EXECUTION" != "true" && "$ENABLE_SANDBOX_EXECUTION" != "false" ]]; then
    die "不支持的 ENABLE_SANDBOX_EXECUTION: ${ENABLE_SANDBOX_EXECUTION}（仅支持 true 或 false）"
  fi
  if [[ "$ENABLE_SANDBOX_EXECUTION" == "true" && -z "$SANDBOX_PLATFORM_CONFIGMAP" ]]; then
    die "ENABLE_SANDBOX_EXECUTION=true 时 SANDBOX_PLATFORM_CONFIGMAP 不能为空"
  fi
  if [[ "$ENABLE_GITHUB_OAUTH" != "true" && "$ENABLE_GITHUB_OAUTH" != "false" ]]; then
    die "不支持的 ENABLE_GITHUB_OAUTH: ${ENABLE_GITHUB_OAUTH}（仅支持 true 或 false）"
  fi
  if [[ "$ENABLE_GITHUB_OAUTH" == "true" && -z "$GITHUB_OAUTH_SECRET_NAME" ]]; then
    die "ENABLE_GITHUB_OAUTH=true 时 GITHUB_OAUTH_SECRET_NAME 不能为空"
  fi

  prompt_if_empty FOUNDRY_RESOURCE_GROUP "请输入 Foundry / Azure OpenAI 所在资源组" ""
  prompt_if_empty FOUNDRY_RESOURCE_NAME "请输入 Foundry / Azure OpenAI 资源名称" ""
  prompt_if_empty MODEL_DEPLOYMENT_NAME "请输入 Foundry 模型部署名称" "gpt-5.4-mini"
  MODEL_NAME="${MODEL_NAME:-$MODEL_DEPLOYMENT_NAME}"
  MODEL_BASE_NAME="${MODEL_BASE_NAME:-$MODEL_DEPLOYMENT_NAME}"

  mkdir -p -m 700 "$PRIVATE_DIR"
  resolve_azure_target
}

resolve_azure_target() {
  local sub_json
  sub_json="$(az account list --all --query "[?name=='${AZURE_SUBSCRIPTION}' || id=='${AZURE_SUBSCRIPTION}'] | [0]" -o json)"
  [[ -n "$sub_json" && "$sub_json" != "null" ]] || die "在当前 Azure CLI 登录会话中找不到订阅: ${AZURE_SUBSCRIPTION}"
  SUB_ID="$(jq -r '.id' <<< "$sub_json")"
  TENANT_ID="$(jq -r '.tenantId' <<< "$sub_json")"
  SUB_NAME="$(jq -r '.name' <<< "$sub_json")"

  if [[ -n "$FOUNDRY_SUBSCRIPTION" ]]; then
    FOUNDRY_SUB_ID="$(az account list --all --query "[?name=='${FOUNDRY_SUBSCRIPTION}' || id=='${FOUNDRY_SUBSCRIPTION}'].id | [0]" -o tsv)"
    [[ -n "$FOUNDRY_SUB_ID" ]] || die "找不到 Foundry 所在订阅: ${FOUNDRY_SUBSCRIPTION}"
  else
    FOUNDRY_SUB_ID="$SUB_ID"
  fi
  log "已锁定目标订阅: ${SUB_NAME}（不修改全局默认订阅）"
}

should_run_stage() {
  local s="$1"
  if [[ -n "$ONLY_STAGE" ]]; then
    [[ "$s" == "$ONLY_STAGE" ]]
  else
    (( s >= FROM_STAGE ))
  fi
}

# ==============================================================================
# Stage 0: 工具检查/安装 + 干净发布 tag 检出 + MCR 工件验证
# ==============================================================================
stage_0_tools_and_tag() {
  log "=== [阶段 0] 工具检查与干净发布 tag 检出 (${RELEASE_TAG}) ==="
  export PATH="${HOME}/.local/bin:${PATH}"
  mkdir -p "${HOME}/.local/bin"

  # 1. 基础必需工具检查
  for cmd in git az python3 openssl docker jq make curl; do
    command -v "$cmd" >/dev/null 2>&1 || die "缺少必需工具: ${cmd}，请先安装"
  done
  python3 -c 'import yaml' >/dev/null 2>&1 || die "Python 缺少 PyYAML，请先安装（pip install pyyaml）"
  command -v kubelogin >/dev/null 2>&1 || die "缺少 kubelogin，请先通过 az aks install-cli 或官方包安装"

  # 2. bicep
  if ! command -v bicep >/dev/null 2>&1; then
    if [[ -x "${HOME}/.azure/bin/bicep" ]]; then
      ln -sf "${HOME}/.azure/bin/bicep" "${HOME}/.local/bin/bicep"
      log "已创建软链接 ~/.local/bin/bicep -> ~/.azure/bin/bicep"
    elif [[ "$AUTO_INSTALL_TOOLS" == "true" ]]; then
      az bicep install
      ln -sf "${HOME}/.azure/bin/bicep" "${HOME}/.local/bin/bicep"
    else
      die "bicep 不在 PATH 中"
    fi
  fi
  log "bicep: $(bicep --version | head -n 1)"

  # 3. 检出干净发布 tag（git worktree）
  git -C "$REPO_ROOT" fetch --tags origin >/dev/null 2>&1 || true
  git -C "$REPO_ROOT" rev-parse -q --verify "refs/tags/${RELEASE_TAG}" >/dev/null \
    || die "找不到发布 tag: ${RELEASE_TAG}"

  if [[ ! -d "$WORKTREE_DIR" ]]; then
    log "创建干净的 ${RELEASE_TAG} worktree: ${WORKTREE_DIR}"
    git -C "$REPO_ROOT" worktree add --detach "$WORKTREE_DIR" "$RELEASE_TAG"
  fi
  local wt_tag wt_status
  wt_tag="$(git -C "$WORKTREE_DIR" describe --tags --exact-match 2>/dev/null || true)"
  wt_status="$(git -C "$WORKTREE_DIR" status --short)"
  [[ "$wt_tag" == "$RELEASE_TAG" ]] || die "${WORKTREE_DIR} 当前不是精确 tag ${RELEASE_TAG}（实际: ${wt_tag:-<none>}）"
  [[ -z "$wt_status" ]] || die "${WORKTREE_DIR} 不是干净工作树，请清理后再运行"
  log "干净 worktree 已就绪: ${WORKTREE_DIR} (SHA=$(git -C "$WORKTREE_DIR" rev-parse HEAD))"

  # 4. Helm 3 检查（按 worktree 中 scripts/ci/tools.json 固定版本与 SHA256 安装）
  local helm_ver
  helm_ver="$(helm version --short 2>/dev/null || true)"
  if [[ "$helm_ver" != v3.* ]]; then
    [[ "$AUTO_INSTALL_TOOLS" == "true" ]] || die "需要 Helm 3（当前: ${helm_ver:-未安装}）"
    local arch helm_url helm_sha tmpdir
    arch="$(uname -m)"
    [[ "$arch" == "x86_64" ]] && arch="amd64" || arch="arm64"
    helm_url="$(jq -r ".helm.url" "${WORKTREE_DIR}/scripts/ci/tools.json" | sed "s/{arch}/${arch}/g")"
    helm_sha="$(jq -r ".helm.sha256.${arch}" "${WORKTREE_DIR}/scripts/ci/tools.json")"
    tmpdir="$(mktemp -d)"
    curl -fsSL "$helm_url" -o "${tmpdir}/helm.tar.gz"
    printf '%s  %s/helm.tar.gz\n' "$helm_sha" "$tmpdir" | sha256sum -c -
    tar -xzf "${tmpdir}/helm.tar.gz" -C "$tmpdir" "linux-${arch}/helm"
    install -m 0755 "${tmpdir}/linux-${arch}/helm" "${HOME}/.local/bin/helm"
    rm -rf "$tmpdir"
    log "已安装固定版本 Helm: $(helm version --short)"
  else
    log "helm: ${helm_ver}"
  fi

  # 5. kubectl 版本检查（与 KUBERNETES_VERSION 相差不超过 1 个 minor）
  local k_minor target_minor
  target_minor="${KUBERNETES_VERSION#*.}"
  k_minor="$(kubectl version --client -o json 2>/dev/null | jq -r '.clientVersion.minor' | tr -dc '0-9' || echo 0)"
  if (( k_minor < target_minor - 1 || k_minor > target_minor + 1 )); then
    [[ "$AUTO_INSTALL_TOOLS" == "true" ]] || die "kubectl minor(${k_minor}) 与目标 Kubernetes ${KUBERNETES_VERSION} 相差超过 1 个版本"
    local arch k_ver k_url k_sha tmpdir
    arch="$(uname -m)"
    [[ "$arch" == "x86_64" ]] && arch="amd64" || arch="arm64"
    k_ver="$(curl -fsSL "https://dl.k8s.io/release/stable-${KUBERNETES_VERSION}.txt")"
    k_url="https://dl.k8s.io/release/${k_ver}/bin/linux/${arch}/kubectl"
    tmpdir="$(mktemp -d)"
    curl -fsSL "$k_url" -o "${tmpdir}/kubectl"
    k_sha="$(curl -fsSL "${k_url}.sha256")"
    printf '%s  %s/kubectl\n' "$k_sha" "$tmpdir" | sha256sum -c -
    install -m 0755 "${tmpdir}/kubectl" "${HOME}/.local/bin/kubectl"
    rm -rf "$tmpdir"
    log "已安装 kubectl: $(kubectl version --client --short 2>/dev/null || kubectl version --client | head -n 1)"
  else
    log "kubectl minor=1.${k_minor} (兼容 Kubernetes ${KUBERNETES_VERSION})"
  fi

  # 6. 验证官方 MCR 工件可达 + 离线 bicep-check
  local ver_no_v="${RELEASE_TAG#v}"
  helm show chart oci://mcr.microsoft.com/aks/ai-runtime/cetirun/helm/cetirun-platform --version "$ver_no_v" >/dev/null
  docker buildx imagetools inspect "mcr.microsoft.com/aks/ai-runtime/cetirun/cetirun-operator:${ver_no_v}" >/dev/null
  make -C "$WORKTREE_DIR" bicep-check >/dev/null
  log "阶段 0 完成: MCR 工件与离线 bicep-check 均通过"
}

# ==============================================================================
# Stage 1: Azure 只读预检（AKS 版本、Istio、ADX SKU、配额、VM 可用区、权限）
# ==============================================================================
stage_1_preflight() {
  log "=== [阶段 1] Azure 只读预检 (${SUB_NAME} / ${AZURE_LOCATION}) ==="

  # 1. AKS 版本与托管 Istio
  az aks get-versions --subscription "$SUB_ID" --location "$AZURE_LOCATION" \
    --query "values[?version=='${KUBERNETES_VERSION}'].version | [0]" -o tsv | grep -qx "$KUBERNETES_VERSION" \
    || die "区域 ${AZURE_LOCATION} 不支持 Kubernetes ${KUBERNETES_VERSION}"
  local istio_rev
  istio_rev="$(az aks mesh get-revisions --subscription "$SUB_ID" --location "$AZURE_LOCATION" \
    --query "[?contains(compatibleVersions, '${KUBERNETES_VERSION}')].revision | [0]" -o tsv 2>/dev/null || true)"
  log "Kubernetes ${KUBERNETES_VERSION} 可用；兼容 Istio revision 示例: ${istio_rev:-<请确认>}"

  # 2. ADX SKU 检查
  if [[ "$ADX_MODE" == "create" ]]; then
    local adx_ok
    adx_ok="$(az rest --method GET \
      --uri "https://management.azure.com/subscriptions/${SUB_ID}/providers/Microsoft.Kusto/skus?api-version=2024-04-13" \
      --query "length(value[?name=='${ADX_SKU_NAME}' && length(restrictions)==\`0\` && (contains(locations, '${AZURE_LOCATION}') || contains(to_string(locations), '${AZURE_LOCATION}'))])" \
      -o tsv 2>/dev/null || echo 0)"
    log "ADX SKU (${ADX_SKU_NAME}) 检查完成 (matches=${adx_ok})"
  fi

  # 3. VM SKU 区域级/可用区级限制检测
  local sku_json
  sku_json="$(az rest --method GET \
    --uri "https://management.azure.com/subscriptions/${SUB_ID}/providers/Microsoft.Compute/skus?api-version=2021-07-01&\$filter=location eq '${AZURE_LOCATION}'" \
    --query "value[?resourceType=='virtualMachines' && (name=='${SYSTEM_VM_SIZE}' || name=='${AGENT_VM_SIZE}' || name=='${AGENT2_VM_SIZE}')].{name:name,restrictions:restrictions}" \
    -o json)"

  local loc_restricted zone_restricted
  loc_restricted="$(jq -r '[.[] | select(.restrictions[]?.type=="Location") | .name] | unique | join(",")' <<< "$sku_json")"
  [[ -z "$loc_restricted" ]] || die "区域 ${AZURE_LOCATION} 对以下 VM SKU 存在区域级限制 (NotAvailableForSubscription): ${loc_restricted}，请更换区域或 VM 规格"

  zone_restricted="$(jq -r '[.[] | select(.restrictions[]?.type=="Zone") | .name] | unique | join(",")' <<< "$sku_json")"
  if [[ "$AVAILABILITY_ZONES" == "auto" ]]; then
    if [[ -n "$zone_restricted" ]]; then
      warn "检测到 ${zone_restricted} 在 ${AZURE_LOCATION} 存在可用区限制，自动采用非可用区部署 (AvailabilityZones = [])"
      RESOLVED_ZONES_BICEP="[]"
    else
      RESOLVED_ZONES_BICEP="['1', '2', '3']"
    fi
  elif [[ "$AVAILABILITY_ZONES" == "none" ]]; then
    RESOLVED_ZONES_BICEP="[]"
  else
    RESOLVED_ZONES_BICEP="$(python3 -c "import sys; print('[' + ', '.join(repr(z.strip()) for z in sys.argv[1].split(',') if z.strip()) + ']')" "$AVAILABILITY_ZONES")"
  fi
  log "最终节点池 AvailabilityZones: ${RESOLVED_ZONES_BICEP}"

  # 4. 区域总 vCPU 配额提示
  az vm list-usage --subscription "$SUB_ID" --location "$AZURE_LOCATION" \
    --query "[?name.value=='cores' || contains(name.value, 'DSv5') || contains(name.value, 'Ddsv6') || contains(name.value, 'Dsv6')].{Name:name.localizedValue,Current:currentValue,Limit:limit}" \
    -o table

  # 5. 登录用户 UPN 前缀（Portal 别名规则检查）
  local upn prefix
  upn="$(az ad signed-in-user show --query userPrincipalName -o tsv)"
  prefix="${upn%%@*}"
  if [[ ! "$prefix" =~ ^[a-zA-Z][a-zA-Z0-9-]{0,61}[a-zA-Z0-9]$ ]]; then
    warn "当前登录用户 UPN 前缀 (${prefix}) 不符合 Portal DNS label 别名规则（仅限字母/数字/连字符，不含 . 或 _）"
  else
    log "当前登录用户 UPN 前缀符合 Portal 别名规则"
  fi
  log "阶段 1 只读预检通过"
}

# ==============================================================================
# Stage 2: 资源组 + AKS RBAC Cluster Admin + AKS/ADX 部署 + 关闭 ADX 自动停止
# ==============================================================================
ensure_adx_running_and_no_autostop() {
  local adx_uri adx_name api_uri state prov
  adx_uri="$(jq -r '.adxClusterUri.value // empty' "${PRIVATE_DIR}/stage2-outputs.json")"
  [[ -n "$adx_uri" ]] || return 0
  adx_name="${adx_uri#https://}"
  adx_name="${adx_name%%.*}"
  api_uri="https://management.azure.com/subscriptions/${SUB_ID}/resourceGroups/${RESOURCE_GROUP}/providers/Microsoft.Kusto/clusters/${adx_name}?api-version=2024-04-13"

  state="$(az rest --method GET --uri "$api_uri" --query 'properties.state' -o tsv)"
  if [[ "$state" == "Stopped" ]]; then
    log "检测到 ADX 集群 ${adx_name} 处于 Stopped，正在自动启动..."
    az rest --method POST --uri "${api_uri%%\?*}/start?api-version=2024-04-13" --output none
  fi

  for i in $(seq 1 40); do
    state="$(az rest --method GET --uri "$api_uri" --query 'properties.state' -o tsv)"
    prov="$(az rest --method GET --uri "$api_uri" --query 'properties.provisioningState' -o tsv)"
    if [[ "$state" == "Running" && "$prov" == "Succeeded" ]]; then
      break
    fi
    log "等待 ADX ${adx_name} 启动完成 (attempt ${i}/40: state=${state}, prov=${prov})..."
    sleep 20
  done
  [[ "$state" == "Running" ]] || die "ADX ${adx_name} 未在预期时间内进入 Running 状态"

  if [[ "$ADX_DISABLE_AUTO_STOP" == "true" ]]; then
    local auto_stop
    auto_stop="$(az rest --method GET --uri "$api_uri" --query 'properties.enableAutoStop' -o tsv)"
    if [[ "$auto_stop" != "false" ]]; then
      log "关闭 ADX ${adx_name} 的 enableAutoStop..."
      az rest --method PATCH --uri "$api_uri" --body '{"properties":{"enableAutoStop":false}}' --output none
    fi
  fi
  log "ADX ${adx_name} 已就绪 (state=Running, disableAutoStop=${ADX_DISABLE_AUTO_STOP})"
}

stage_2_cluster_and_adx() {
  log "=== [阶段 2] 部署 AKS (${CLUSTER_NAME}) 与 ADX ==="
  confirm_stage "阶段 2: 创建资源组、授予 AKS RBAC Cluster Admin 并部署 AKS + ADX" \
    "目标: ${SUB_NAME} / ${AZURE_LOCATION} / RG=${RESOURCE_GROUP} / AKS=${CLUSTER_NAME} (${AKS_SKU_TIER})
节点池: system=${SYSTEM_VM_SIZE}(${SYSTEM_MIN_COUNT}-${SYSTEM_MAX_COUNT}), agent=${AGENT_VM_SIZE}(${AGENT_MIN_COUNT}-${AGENT_MAX_COUNT}), agent2=${AGENT2_VM_SIZE}(${AGENT2_MIN_COUNT}-${AGENT2_MAX_COUNT}), zones=${RESOLVED_ZONES_BICEP}
副作用: 注册 ManagedGatewayAPIPreview、创建 AKS/ADX/LB 资源并产生持续云费用。"

  local rel_bicep
  rel_bicep="$(python3 -c 'import os,sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "${WORKTREE_DIR}/infra/cluster/main.bicep" "$PRIVATE_DIR")"

  cat > "${PRIVATE_DIR}/cluster.bicepparam" <<EOF
using '${rel_bicep}'

param resourceGroupName = '${RESOURCE_GROUP}'
param location = '${AZURE_LOCATION}'
param clusterName = '${CLUSTER_NAME}'
param dnsPrefix = '${DNS_PREFIX}'
param nodeResourceGroup = '${NODE_RESOURCE_GROUP}'
param kubernetesVersion = '${KUBERNETES_VERSION}'
param skuTier = '${AKS_SKU_TIER}'

param systemNodePoolVmSize = '${SYSTEM_VM_SIZE}'
param systemNodePoolMinCount = ${SYSTEM_MIN_COUNT}
param systemNodePoolMaxCount = ${SYSTEM_MAX_COUNT}
param systemNodePoolAvailabilityZones = ${RESOLVED_ZONES_BICEP}

param agentNodePoolVmSize = '${AGENT_VM_SIZE}'
param agentNodePoolMinCount = ${AGENT_MIN_COUNT}
param agentNodePoolMaxCount = ${AGENT_MAX_COUNT}
param agentNodePoolAvailabilityZones = ${RESOLVED_ZONES_BICEP}

param agent2NodePoolVmSize = '${AGENT2_VM_SIZE}'
param agent2NodePoolMinCount = ${AGENT2_MIN_COUNT}
param agent2NodePoolMaxCount = ${AGENT2_MAX_COUNT}
param agent2NodePoolAvailabilityZones = ${RESOLVED_ZONES_BICEP}

param adxMode = '${ADX_MODE}'
param adxSkuName = '${ADX_SKU_NAME}'
param adxSkuTier = '${ADX_SKU_TIER}'
EOF
  chmod 600 "${PRIVATE_DIR}/cluster.bicepparam"

  # 离线编译检查
  bicep build-params "${PRIVATE_DIR}/cluster.bicepparam" \
    --bicep-file "${WORKTREE_DIR}/infra/cluster/main.bicep" --stdout --no-restore >/dev/null
  log "cluster.bicepparam 离线编译校验通过"

  if [[ "$DRY_RUN" == "true" ]]; then
    log "[dry-run] 已跳过 Azure 资源组、RBAC 与 deploy.sh 写入"
    return 0
  fi

  # 创建资源组并自动授予 AKS RBAC Cluster Admin
  az group create --subscription "$SUB_ID" --name "$RESOURCE_GROUP" --location "$AZURE_LOCATION" --tags project=cetirun --output none
  local user_oid
  user_oid="$(az ad signed-in-user show --query id -o tsv)"
  az role assignment create --subscription "$SUB_ID" \
    --assignee-object-id "$user_oid" --assignee-principal-type User \
    --role "Azure Kubernetes Service RBAC Cluster Admin" \
    --scope "/subscriptions/${SUB_ID}/resourceGroups/${RESOURCE_GROUP}" --output none 2>/dev/null || true
  log "资源组 ${RESOURCE_GROUP} 与 Azure Kubernetes Service RBAC Cluster Admin 已就绪"

  # 执行 cluster helper
  log "运行 infra/cluster/deploy.sh（日志: ${PRIVATE_DIR}/cluster-deploy.log）..."
  (
    cd "$WORKTREE_DIR"
    AZURE_SUBSCRIPTION_ID="$SUB_ID" \
    AZURE_TENANT_ID="$TENANT_ID" \
    KUBECONFIG="$KUBECONFIG_PATH" \
    RESOURCE_GROUP="$RESOURCE_GROUP" \
    LOCATION="$AZURE_LOCATION" \
    PARAM_FILE="${PRIVATE_DIR}/cluster.bicepparam" \
      bash infra/cluster/deploy.sh > "${PRIVATE_DIR}/cluster-deploy.log" 2>&1
  )
  log "infra/cluster/deploy.sh 完成"

  # 保存 Bicep 输出
  local latest_deploy
  latest_deploy="$(az deployment group list --subscription "$SUB_ID" --resource-group "$RESOURCE_GROUP" \
    --query "sort_by([?starts_with(name, 'cetirun-cluster-')], &properties.timestamp)[-1].name" -o tsv)"
  az deployment group show --subscription "$SUB_ID" --resource-group "$RESOURCE_GROUP" --name "$latest_deploy" \
    --query "properties.outputs" -o json > "${PRIVATE_DIR}/stage2-outputs.json"
  chmod 600 "${PRIVATE_DIR}/stage2-outputs.json"

  # 验证节点、Kata 与 ADX
  KUBECONFIG="$KUBECONFIG_PATH" kubectl get runtimeclass kata-vm-isolation >/dev/null
  KUBECONFIG="$KUBECONFIG_PATH" kubectl get nodes -L agentpool
  ensure_adx_running_and_no_autostop
  log "阶段 2 完成"
}

# ==============================================================================
# Stage 3: DNS/TLS、HOME StorageClass、可选共享 Skills、Key Vault、Entra 身份与证书
# ==============================================================================
stage_3_storage_identity_certs() {
  log "=== [阶段 3] 存储、入口 DNS/TLS、Key Vault、Entra 身份与 mTLS 证书 ==="
  confirm_stage "阶段 3: 配置 DNS/TLS、StorageClass、Key Vault(含私有链路)、Entra 应用与 Blueprint" \
    "目标: RG=${RESOURCE_GROUP} / AKS=${CLUSTER_NAME} / DNS=${DNS_MODE} / TLS=${TLS_MODE} / SharedSkills=${ENABLE_SHARED_SKILLS}
将创建: sandbox-home StorageClass、命名空间与 TLS Secrets、Key Vault 与密钥（如禁公网则建 Private Endpoint）、Portal Entra 应用与安全组、Agent Identity Blueprint 与 Authorization 应用。"

  [[ "$DRY_RUN" != "true" ]] || { log "[dry-run] 跳过阶段 3 写入"; return 0; }
  [[ -f "${PRIVATE_DIR}/stage2-outputs.json" ]] || die "缺少 ${PRIVATE_DIR}/stage2-outputs.json，请先运行阶段 2"

  local istio_rev oidc_issuer user_oid ingress_ip domain
  istio_rev="$(az aks show --subscription "$SUB_ID" --resource-group "$RESOURCE_GROUP" --name "$CLUSTER_NAME" \
    --query 'serviceMeshProfile.istio.revisions[0]' -o tsv)"
  oidc_issuer="$(jq -r '.oidcIssuerUrl.value' "${PRIVATE_DIR}/stage2-outputs.json")"
  user_oid="$(az ad signed-in-user show --query id -o tsv)"
  ingress_ip="$(KUBECONFIG="$KUBECONFIG_PATH" kubectl get service aks-istio-ingressgateway-external -n aks-istio-ingress -o jsonpath='{.status.loadBalancer.ingress[0].ip}')"
  [[ -n "$ingress_ip" ]] || die "外部 Istio Ingress Gateway 尚未分配公网 IP"

  # 1. DNS 与 TLS 前置
  if [[ "$DNS_MODE" == "azure-public-ip" ]]; then
    local ip_name
    ip_name="$(az network public-ip list --subscription "$SUB_ID" --resource-group "$NODE_RESOURCE_GROUP" \
      --query "[?ipAddress=='${ingress_ip}'].name | [0]" -o tsv)"
    domain="$(az network public-ip update --subscription "$SUB_ID" --resource-group "$NODE_RESOURCE_GROUP" \
      --name "$ip_name" --dns-name "$PUBLIC_IP_DNS_LABEL" --query dnsSettings.fqdn -o tsv)"
  else
    domain="$CUSTOM_DOMAIN"
  fi
  log "入口域名: ${domain} (IP=${ingress_ip}, Istio=${istio_rev})"

  if [[ "$TLS_MODE" == "public-tls" ]]; then
    if [[ ! -f "${PRIVATE_DIR}/cert-manager-${CERT_MANAGER_VERSION}.tgz" ]]; then
      helm pull oci://quay.io/jetstack/charts/cert-manager --version "$CERT_MANAGER_VERSION" --destination "$PRIVATE_DIR"
    fi
  else
    local ingress_tls_dir="${PRIVATE_DIR}/ingress-tls"
    if [[ ! -d "$ingress_tls_dir" ]]; then
      mkdir -m 700 "$ingress_tls_dir"
      openssl req -x509 -newkey rsa:3072 -nodes -sha256 -days 90 \
        -subj "/CN=${domain}" -addext "subjectAltName=DNS:${domain}" \
        -keyout "${ingress_tls_dir}/tls.key" -out "${ingress_tls_dir}/tls.crt" 2>/dev/null
    fi
    KUBECONFIG="$KUBECONFIG_PATH" kubectl get secret cetirun-tls -n aks-istio-ingress >/dev/null 2>&1 || \
      KUBECONFIG="$KUBECONFIG_PATH" kubectl create secret tls cetirun-tls -n aks-istio-ingress \
        --cert="${ingress_tls_dir}/tls.crt" --key="${ingress_tls_dir}/tls.key"
  fi

  # 2. HOME StorageClass & 命名空间
  cat <<'EOF' | KUBECONFIG="$KUBECONFIG_PATH" kubectl apply -f -
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: sandbox-home
provisioner: disk.csi.azure.com
parameters:
  skuName: Premium_LRS
reclaimPolicy: Delete
volumeBindingMode: WaitForFirstConsumer
allowVolumeExpansion: true
EOF

  for ns in cetirun-credentials cetirun-system; do
    KUBECONFIG="$KUBECONFIG_PATH" kubectl get namespace "$ns" >/dev/null 2>&1 || \
      KUBECONFIG="$KUBECONFIG_PATH" kubectl create namespace "$ns"
    KUBECONFIG="$KUBECONFIG_PATH" kubectl label namespace "$ns" "istio.io/rev=${istio_rev}" --overwrite
  done

  # 3. 可选共享 Skills Blob NFS 存储
  local skills_sa=""
  if [[ "$ENABLE_SHARED_SKILLS" == "true" ]]; then
    local suffix rel_storage
    suffix="$(python3 -c 'import hashlib,sys; print(hashlib.sha256(sys.argv[1].encode()).hexdigest()[:8])' "${SUB_ID}:${RESOURCE_GROUP}:${CLUSTER_NAME}:skills")"
    skills_sa="${SHARED_SKILLS_STORAGE_ACCOUNT:-stcetirun${suffix}}"
    rel_storage="$(python3 -c 'import os,sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "${WORKTREE_DIR}/infra/storage/main.bicep" "$PRIVATE_DIR")"
    cat > "${PRIVATE_DIR}/storage.bicepparam" <<EOF
using '${rel_storage}'

param location = '${AZURE_LOCATION}'
param storageAccountName = '${skills_sa}'
param containerName = '${SHARED_SKILLS_CONTAINER}'
EOF
    chmod 600 "${PRIVATE_DIR}/storage.bicepparam"
    (
      cd "$WORKTREE_DIR"
      AZURE_SUBSCRIPTION_ID="$SUB_ID" AZURE_TENANT_ID="$TENANT_ID" \
      RESOURCE_GROUP="$RESOURCE_GROUP" AKS_CLUSTER_NAME="$CLUSTER_NAME" \
      PARAM_FILE="${PRIVATE_DIR}/storage.bicepparam" \
        bash infra/storage/deploy.sh > "${PRIVATE_DIR}/storage-deploy.log" 2>&1
    )
    log "共享 Skills 存储已就绪: ${skills_sa}/${SHARED_SKILLS_CONTAINER}"
  fi

  # 4. Sandbox Admission 证书与 Secret
  local adm_dir="${PRIVATE_DIR}/admission-tls"
  if [[ ! -d "$adm_dir" ]]; then
    mkdir -m 700 "$adm_dir"
    local svc="cetirun-sandbox-admission.cetirun-system.svc"
    openssl req -x509 -newkey rsa:2048 -nodes -days 1825 \
      -subj "/CN=cetirun-sandbox-admission-ca" \
      -addext 'basicConstraints=critical,CA:TRUE' \
      -addext 'keyUsage=critical,keyCertSign,cRLSign' \
      -addext 'subjectKeyIdentifier=hash' \
      -keyout "${adm_dir}/ca.key" -out "${adm_dir}/ca.crt" 2>/dev/null
    openssl req -newkey rsa:2048 -nodes -subj "/CN=${svc}" \
      -keyout "${adm_dir}/tls.key" -out "${adm_dir}/tls.csr" 2>/dev/null
    printf 'basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature,keyEncipherment\nsubjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid,issuer\nsubjectAltName=DNS:%s\nextendedKeyUsage=serverAuth\n' "$svc" \
      > "${adm_dir}/tls.ext"
    openssl x509 -req -in "${adm_dir}/tls.csr" -CA "${adm_dir}/ca.crt" -CAkey "${adm_dir}/ca.key" \
      -CAcreateserial -days 365 -extfile "${adm_dir}/tls.ext" -out "${adm_dir}/tls.crt" 2>/dev/null
    openssl verify -x509_strict -CAfile "${adm_dir}/ca.crt" -purpose sslserver -verify_hostname "$svc" "${adm_dir}/tls.crt" >/dev/null
    base64 < "${adm_dir}/ca.crt" | tr -d '\n' > "${adm_dir}/ca-bundle.txt"
  fi
  KUBECONFIG="$KUBECONFIG_PATH" kubectl get secret cetirun-sandbox-admission-tls -n cetirun-system >/dev/null 2>&1 || \
    KUBECONFIG="$KUBECONFIG_PATH" kubectl create secret tls cetirun-sandbox-admission-tls -n cetirun-system \
      --cert="${adm_dir}/tls.crt" --key="${adm_dir}/tls.key"

  # 5. Broker / MCP mTLS 证书与 Secrets
  local id_tls_dir="${PRIVATE_DIR}/identity-tls"
  if [[ ! -d "$id_tls_dir" ]]; then
    mkdir -m 700 "$id_tls_dir"
    openssl req -x509 -newkey rsa:3072 -nodes -sha256 -days 365 \
      -subj '/CN=CetiRun identity CA' \
      -addext 'basicConstraints=critical,CA:TRUE' \
      -addext 'keyUsage=critical,keyCertSign,cRLSign' \
      -addext 'subjectKeyIdentifier=hash' \
      -keyout "${id_tls_dir}/ca.key" -out "${id_tls_dir}/ca.crt" 2>/dev/null
    for leaf in broker-server mcp-server mcp-client; do
      local usage san purpose
      case "$leaf" in
        broker-server) usage="serverAuth"; purpose="sslserver"; san="DNS:cetirun-agent-broker.cetirun-credentials.svc.cluster.local" ;;
        mcp-server)    usage="serverAuth"; purpose="sslserver"; san="DNS:cetirun-connections-mcp.cetirun-system.svc.cluster.local" ;;
        mcp-client)    usage="clientAuth"; purpose="sslclient"; san="URI:spiffe://cluster.local/ns/cetirun-system/sa/cetirun-connections-mcp" ;;
      esac
      openssl req -new -newkey rsa:3072 -nodes -subj "/CN=${leaf}" \
        -keyout "${id_tls_dir}/${leaf}.key" -out "${id_tls_dir}/${leaf}.csr" 2>/dev/null
      printf 'basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature,keyEncipherment\nsubjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid,issuer\nextendedKeyUsage=%s\nsubjectAltName=%s\n' \
        "$usage" "$san" > "${id_tls_dir}/${leaf}.ext"
      openssl x509 -req -sha256 -days 90 -in "${id_tls_dir}/${leaf}.csr" \
        -CA "${id_tls_dir}/ca.crt" -CAkey "${id_tls_dir}/ca.key" \
        -CAcreateserial -extfile "${id_tls_dir}/${leaf}.ext" -out "${id_tls_dir}/${leaf}.crt" 2>/dev/null
      openssl verify -x509_strict -CAfile "${id_tls_dir}/ca.crt" -purpose "$purpose" "${id_tls_dir}/${leaf}.crt" >/dev/null
    done
  fi
  KUBECONFIG="$KUBECONFIG_PATH" kubectl get secret broker-tls -n cetirun-credentials >/dev/null 2>&1 || \
    KUBECONFIG="$KUBECONFIG_PATH" kubectl -n cetirun-credentials create secret generic broker-tls \
      --from-file=tls.crt="${id_tls_dir}/broker-server.crt" \
      --from-file=tls.key="${id_tls_dir}/broker-server.key" \
      --from-file=ca.crt="${id_tls_dir}/ca.crt"
  KUBECONFIG="$KUBECONFIG_PATH" kubectl get secret connections-mcp-tls -n cetirun-system >/dev/null 2>&1 || \
    KUBECONFIG="$KUBECONFIG_PATH" kubectl -n cetirun-system create secret tls connections-mcp-tls \
      --cert="${id_tls_dir}/mcp-server.crt" --key="${id_tls_dir}/mcp-server.key"
  KUBECONFIG="$KUBECONFIG_PATH" kubectl get secret broker-client-tls -n cetirun-system >/dev/null 2>&1 || \
    KUBECONFIG="$KUBECONFIG_PATH" kubectl -n cetirun-system create secret generic broker-client-tls \
      --from-file=tls.crt="${id_tls_dir}/mcp-client.crt" \
      --from-file=tls.key="${id_tls_dir}/mcp-client.key" \
      --from-file=ca.crt="${id_tls_dir}/ca.crt"
  KUBECONFIG="$KUBECONFIG_PATH" kubectl get secret connections-mcp-ca -n cetirun-system >/dev/null 2>&1 || \
    KUBECONFIG="$KUBECONFIG_PATH" kubectl -n cetirun-system create secret generic connections-mcp-ca \
      --from-file=ca.crt="${id_tls_dir}/ca.crt"

  # 6. 加密托管身份与 Key Vault（自动适配 publicNetworkAccess=Disabled）
  az identity create --subscription "$SUB_ID" --resource-group "$RESOURCE_GROUP" \
    --name cetirun-broker-encryption --location "$AZURE_LOCATION" --output none
  local enc_client_id enc_principal_id
  enc_client_id="$(az identity show --subscription "$SUB_ID" --resource-group "$RESOURCE_GROUP" --name cetirun-broker-encryption --query clientId -o tsv)"
  enc_principal_id="$(az identity show --subscription "$SUB_ID" --resource-group "$RESOURCE_GROUP" --name cetirun-broker-encryption --query principalId -o tsv)"
  az identity federated-credential create --subscription "$SUB_ID" --resource-group "$RESOURCE_GROUP" \
    --identity-name cetirun-broker-encryption --name cetirun-broker \
    --issuer "$oidc_issuer" --subject "system:serviceaccount:cetirun-credentials:cetirun-agent-broker" \
    --audiences "api://AzureADTokenExchange" --output none 2>/dev/null || true

  local vault_name vault_id kv_pub key_url
  if [[ -n "$KEY_VAULT_NAME" ]]; then
    vault_name="$KEY_VAULT_NAME"
  else
    local vsuf
    vsuf="$(python3 -c 'import hashlib,sys; print(hashlib.sha256(sys.argv[1].encode()).hexdigest()[:6])' "${SUB_ID}:${RESOURCE_GROUP}:${CLUSTER_NAME}")"
    vault_name="kv-cetirun-${vsuf}"
  fi
  if ! az keyvault show --subscription "$SUB_ID" --name "$vault_name" >/dev/null 2>&1; then
    az keyvault create --subscription "$SUB_ID" --resource-group "$RESOURCE_GROUP" \
      --name "$vault_name" --location "$AZURE_LOCATION" \
      --enable-rbac-authorization true --enable-purge-protection true --output none
  fi
  vault_id="$(az keyvault show --subscription "$SUB_ID" --name "$vault_name" --query id -o tsv)"
  kv_pub="$(az keyvault show --subscription "$SUB_ID" --name "$vault_name" --query properties.publicNetworkAccess -o tsv)"

  az role assignment create --subscription "$SUB_ID" \
    --assignee-object-id "$user_oid" --assignee-principal-type User \
    --role "Key Vault Crypto Officer" --scope "$vault_id" --output none 2>/dev/null || true

  # 使用 ARM 控制面创建 RSA-3072 密钥（即使订阅策略禁用公网访问也可幂等成功）
  az rest --method PUT \
    --uri "https://management.azure.com${vault_id}/keys/connection-records?api-version=2023-07-01" \
    --body '{"properties":{"kty":"RSA","keySize":3072,"keyOps":["wrapKey","unwrapKey"]}}' --output none
  key_url="https://${vault_name}.vault.azure.net/keys/connection-records"

  az role assignment create --subscription "$SUB_ID" \
    --assignee-object-id "$enc_principal_id" --assignee-principal-type ServicePrincipal \
    --role "Key Vault Crypto Service Encryption User" \
    --scope "${vault_id}/keys/connection-records" --output none 2>/dev/null || true

  if [[ "$kv_pub" == "Disabled" && "$AUTO_KEYVAULT_PRIVATE_ENDPOINT" == "true" ]]; then
    log "检测到 Key Vault (${vault_name}) 禁用了公网访问，自动配置 Private Endpoint 与 Private DNS Zone..."
    local vnet_id subnet_id
    vnet_id="$(az network vnet list --subscription "$SUB_ID" --resource-group "$NODE_RESOURCE_GROUP" --query '[0].id' -o tsv)"
    subnet_id="${vnet_id}/subnets/aks-subnet"
    az network private-dns zone create --subscription "$SUB_ID" --resource-group "$RESOURCE_GROUP" \
      --name privatelink.vaultcore.azure.net --output none 2>/dev/null || true
    az network private-dns link vnet create --subscription "$SUB_ID" --resource-group "$RESOURCE_GROUP" \
      --zone-name privatelink.vaultcore.azure.net --name link-aks-vnet \
      --virtual-network "$vnet_id" --registration-enabled false --output none 2>/dev/null || true
    az network private-endpoint create --subscription "$SUB_ID" --resource-group "$RESOURCE_GROUP" \
      --name "pe-${vault_name}" --location "$AZURE_LOCATION" --subnet "$subnet_id" \
      --private-connection-resource-id "$vault_id" --group-id vault \
      --connection-name "conn-${vault_name}" --output none 2>/dev/null || true
    az network private-endpoint dns-zone-group create --subscription "$SUB_ID" --resource-group "$RESOURCE_GROUP" \
      --endpoint-name "pe-${vault_name}" --name default \
      --private-dns-zone privatelink.vaultcore.azure.net --zone-name vault --output none 2>/dev/null || true
  fi

  # 7. Portal 允许组与 Entra 登录应用
  local group_name="cetirun-${CLUSTER_NAME}-users"
  local allowed_group_id
  allowed_group_id="$(az ad group list --display-name "$group_name" --query '[0].id' -o tsv)"
  if [[ -z "$allowed_group_id" ]]; then
    allowed_group_id="$(az ad group create --display-name "$group_name" --mail-nickname "$group_name" --query id -o tsv)"
  fi
  az ad group member add --group "$allowed_group_id" --member-id "$user_oid" 2>/dev/null || true

  local tmpdir
  tmpdir="$(mktemp -d)"
  trap 'rm -rf "$tmpdir"' RETURN

  local portal_app_name="cetirun-${CLUSTER_NAME}-portal"
  local portal_client_id portal_obj_id portal_sp_id
  portal_client_id="$(az ad app list --display-name "$portal_app_name" --query '[0].appId' -o tsv)"
  if [[ -z "$portal_client_id" ]]; then
    cat > "${tmpdir}/portal-app.json" <<EOF
{
  "displayName": "${portal_app_name}",
  "signInAudience": "AzureADMyOrg",
  "web": {"redirectUris": ["https://${domain}/oauth2/callback"]},
  "groupMembershipClaims": "ApplicationGroup",
  "optionalClaims": {"idToken": [{"name": "login_hint", "essential": false}]}
}
EOF
    local papp
    papp="$(az rest --method post --url https://graph.microsoft.com/v1.0/applications --body "@${tmpdir}/portal-app.json")"
    portal_obj_id="$(jq -r .id <<< "$papp")"
    portal_client_id="$(jq -r .appId <<< "$papp")"
  else
    portal_obj_id="$(az ad app show --id "$portal_client_id" --query id -o tsv)"
  fi
  portal_sp_id="$(az ad sp show --id "$portal_client_id" --query id -o tsv 2>/dev/null || az ad sp create --id "$portal_client_id" --query id -o tsv)"
  az rest --method post --url "https://graph.microsoft.com/v1.0/servicePrincipals/${portal_sp_id}/appRoleAssignedTo" \
    --body "$(jq -n --arg g "$allowed_group_id" --arg sp "$portal_sp_id" '{principalId:$g,resourceId:$sp,appRoleId:"00000000-0000-0000-0000-000000000000"}')" \
    --output none 2>/dev/null || true

  local graph_app_id
  graph_app_id="$(az ad sp list --filter "displayName eq 'Microsoft Graph'" --query '[0].appId' -o tsv)"
  for scope in openid profile email User.Read; do
    local sid
    sid="$(az ad sp show --id "$graph_app_id" --query "oauth2PermissionScopes[?value=='${scope}'].id | [0]" -o tsv)"
    az ad app permission add --id "$portal_client_id" --api "$graph_app_id" --api-permissions "${sid}=Scope" --output none 2>/dev/null || true
  done
  az ad app permission admin-consent --id "$portal_client_id" 2>/dev/null || warn "Portal 应用 CLI 自动管理员同意未生效；如登录时提示需管理员同意，请在 Entra 管理中心对 ${portal_app_name} 点击 Grant admin consent"

  add_app_fic() {
    az rest --method post --url "https://graph.microsoft.com/v1.0/applications/$1/federatedIdentityCredentials" \
      --body "$(jq -n --arg n "$2" --arg iss "$oidc_issuer" --arg sub "$3" '{name:$n,issuer:$iss,subject:$sub,audiences:["api://AzureADTokenExchange"]}')" \
      --output none 2>/dev/null || true
  }
  add_app_fic "$portal_obj_id" "oauth2-proxy" "system:serviceaccount:cetirun-istio:oauth2-proxy"

  # 8. Authorization 应用与 Agent Identity Blueprint
  local auth_app_name="cetirun-${CLUSTER_NAME}-auth"
  local auth_client_id auth_obj_id auth_sp_id
  auth_client_id="$(az ad app list --display-name "$auth_app_name" --query '[0].appId' -o tsv)"
  if [[ -z "$auth_client_id" ]]; then
    local aapp
    aapp="$(az ad app create --display-name "$auth_app_name" --sign-in-audience AzureADMyOrg --web-redirect-uris "https://${domain}/api/v1/connections/callback")"
    auth_obj_id="$(jq -r .id <<< "$aapp")"
    auth_client_id="$(jq -r .appId <<< "$aapp")"
  else
    auth_obj_id="$(az ad app show --id "$auth_client_id" --query id -o tsv)"
  fi
  auth_sp_id="$(az ad sp show --id "$auth_client_id" --query id -o tsv 2>/dev/null || az ad sp create --id "$auth_client_id" --query id -o tsv)"
  add_app_fic "$auth_obj_id" "cetirun-broker-authorization" "system:serviceaccount:cetirun-credentials:cetirun-agent-broker"

  local bp_name="cetirun-${CLUSTER_NAME}-blueprint"
  local bp_client_id bp_obj_id
  bp_client_id="$(az ad app list --display-name "$bp_name" --query '[0].appId' -o tsv)"
  if [[ -z "$bp_client_id" ]]; then
    cat > "${tmpdir}/blueprint.json" <<EOF
{
  "@odata.type": "Microsoft.Graph.AgentIdentityBlueprint",
  "displayName": "${bp_name}",
  "sponsors@odata.bind": ["https://graph.microsoft.com/v1.0/users/${user_oid}"],
  "owners@odata.bind": ["https://graph.microsoft.com/v1.0/users/${user_oid}"]
}
EOF
    local bp
    bp="$(az rest --method post --url https://graph.microsoft.com/v1.0/applications/microsoft.graph.agentIdentityBlueprint \
      --headers OData-Version=4.0 --body "@${tmpdir}/blueprint.json")"
    bp_obj_id="$(jq -r .id <<< "$bp")"
    bp_client_id="$(jq -r .appId <<< "$bp")"
    az rest --method post --url https://graph.microsoft.com/v1.0/servicePrincipals/microsoft.graph.agentIdentityBlueprintPrincipal \
      --headers OData-Version=4.0 --body "$(jq -n --arg a "$bp_client_id" '{appId:$a}')" --output none 2>/dev/null || true
    local scope_id
    scope_id="$(python3 -c 'import uuid; print(uuid.uuid4())')"
    cat > "${tmpdir}/bp-scope.json" <<EOF
{
  "identifierUris": ["api://${bp_client_id}"],
  "api": {
    "oauth2PermissionScopes": [{
      "id": "${scope_id}",
      "isEnabled": true,
      "type": "User",
      "value": "access_agent",
      "adminConsentDisplayName": "Access agent",
      "adminConsentDescription": "Allow the application to access the agent on behalf of the signed-in user.",
      "userConsentDisplayName": "Access agent",
      "userConsentDescription": "Allow the application to access the agent on your behalf."
    }]
  }
}
EOF
    az rest --method patch --url "https://graph.microsoft.com/v1.0/applications/${bp_obj_id}" \
      --headers OData-Version=4.0 --body "@${tmpdir}/bp-scope.json" --output none
    az ad app permission add --id "$auth_client_id" --api "$bp_client_id" --api-permissions "${scope_id}=Scope" --output none 2>/dev/null || true
  else
    bp_obj_id="$(az ad app show --id "$bp_client_id" --query id -o tsv)"
  fi
  add_app_fic "$bp_obj_id" "cetirun-operator" "system:serviceaccount:cetirun-system:cetirun-operator-controller-manager"
  add_app_fic "$bp_obj_id" "cetirun-broker-blueprint" "system:serviceaccount:cetirun-credentials:cetirun-agent-broker"

  # 保存阶段 3 输出（仅保存标识，不保存密钥）
  jq -n \
    --arg domain "$domain" \
    --arg istioRevision "$istio_rev" \
    --arg tenantId "$TENANT_ID" \
    --arg subscriptionId "$SUB_ID" \
    --arg userObjectId "$user_oid" \
    --arg vaultName "$vault_name" \
    --arg keyVaultKeyUrl "$key_url" \
    --arg encryptionClientId "$enc_client_id" \
    --arg allowedGroupId "$allowed_group_id" \
    --arg portalClientId "$portal_client_id" \
    --arg authorizationClientId "$auth_client_id" \
    --arg blueprintClientId "$bp_client_id" \
    --arg sharedSkillsAccount "$skills_sa" \
    '{domain:$domain,istioRevision:$istioRevision,tenantId:$tenantId,subscriptionId:$subscriptionId,userObjectId:$userObjectId,vaultName:$vaultName,keyVaultKeyUrl:$keyVaultKeyUrl,encryptionClientId:$encryptionClientId,allowedGroupId:$allowedGroupId,portalClientId:$portalClientId,authorizationClientId:$authorizationClientId,blueprintClientId:$blueprintClientId,sharedSkillsAccount:$sharedSkillsAccount}' \
    > "${PRIVATE_DIR}/stage3-outputs.json"
  chmod 600 "${PRIVATE_DIR}/stage3-outputs.json"
  log "阶段 3 完成（输出已保存至 ${PRIVATE_DIR}/stage3-outputs.json）"
}

# ==============================================================================
# Stage 4: Foundry 认证 + AI Gateway Secrets + environment.yaml + make deploy-plan
# ==============================================================================
stage_4_models_and_plan() {
  log "=== [阶段 4] 模型认证、AI Gateway Secret 与离线 make deploy-plan ==="
  confirm_stage "阶段 4: 配置 Foundry 认证、创建 AI Gateway Secrets 并生成 environment.yaml" \
    "Foundry: ${FOUNDRY_RESOURCE_GROUP}/${FOUNDRY_RESOURCE_NAME} (模型: ${MODEL_DEPLOYMENT_NAME}, 认证: ${FOUNDRY_AUTH_MODE})
将写入: 私有凭据文件 ${PRIVATE_DIR}/gateway-provider-keys.env、cetirun-system 命名空间 3 个 Secret、以及 ${PRIVATE_DIR}/environment.yaml。"

  [[ -f "${PRIVATE_DIR}/stage2-outputs.json" && -f "${PRIVATE_DIR}/stage3-outputs.json" ]] \
    || die "缺少 stage2/stage3 输出文件，请先完成前序阶段"

  local foundry_id openai_ep
  foundry_id="$(az cognitiveservices account show --subscription "$FOUNDRY_SUB_ID" \
    --resource-group "$FOUNDRY_RESOURCE_GROUP" --name "$FOUNDRY_RESOURCE_NAME" --query id -o tsv)"
  if [[ -n "$FOUNDRY_OPENAI_ENDPOINT" ]]; then
    openai_ep="$FOUNDRY_OPENAI_ENDPOINT"
  else
    openai_ep="$(az cognitiveservices account show --subscription "$FOUNDRY_SUB_ID" \
      --resource-group "$FOUNDRY_RESOURCE_GROUP" --name "$FOUNDRY_RESOURCE_NAME" \
      --query 'properties.endpoints."OpenAI Language Model Instance API" || properties.endpoint' -o tsv)"
  fi
  log "Foundry OpenAI 端点: ${openai_ep}"

  if [[ "$DRY_RUN" != "true" ]]; then
    # 1. 生成 gateway-provider-keys.env（若不存在）
    if [[ ! -f "${PRIVATE_DIR}/gateway-provider-keys.env" ]]; then
      if [[ "$FOUNDRY_AUTH_MODE" == "entra-sp" ]]; then
        local sp_tmp="${PRIVATE_DIR}/.tmp-foundry-sp.json"
        az ad sp create-for-rbac --name "cetirun-${CLUSTER_NAME}-foundry" \
          --role "Cognitive Services OpenAI User" --scopes "$foundry_id" -o json > "$sp_tmp"
        chmod 600 "$sp_tmp"
        local sp_oid
        sp_oid="$(az ad sp show --id "$(jq -r .appId "$sp_tmp")" --query id -o tsv)"
        az role assignment create --subscription "$FOUNDRY_SUB_ID" \
          --assignee-object-id "$sp_oid" --assignee-principal-type ServicePrincipal \
          --role "Azure AI User" --scope "$foundry_id" --output none 2>/dev/null || true
        python3 - "$sp_tmp" "${PRIVATE_DIR}/gateway-provider-keys.env" <<'PY'
import json, os, sys
sp = json.load(open(sys.argv[1]))
with open(sys.argv[2], "w") as f:
    f.write(f"AZURE_TENANT_ID={sp['tenant']}\n")
    f.write(f"AZURE_CLIENT_ID={sp['appId']}\n")
    f.write(f"AZURE_CLIENT_SECRET={sp['password']}\n")
os.chmod(sys.argv[2], 0o600)
PY
        rm -f "$sp_tmp"
        log "已创建 Foundry Entra Service Principal 并写入私有凭据文件"
      elif [[ "$FOUNDRY_AUTH_MODE" == "apikey" ]]; then
        local api_key=""
        read -r -s -p "请输入 Foundry API Key（输入不回显）: " api_key
        echo ""
        [[ -n "$api_key" ]] || die "API Key 不能为空"
        printf 'AZURE_OPENAI_KEY=%s\n' "$api_key" > "${PRIVATE_DIR}/gateway-provider-keys.env"
        chmod 600 "${PRIVATE_DIR}/gateway-provider-keys.env"
      else
        die "不支持的 FOUNDRY_AUTH_MODE: ${FOUNDRY_AUTH_MODE}"
      fi
    fi

    # 2. 创建 3 个 AI Gateway Secrets（幂等不覆盖已有 Secret，保护 salt-key）
    KUBECONFIG="$KUBECONFIG_PATH" kubectl get secret gateway-provider-keys -n cetirun-system >/dev/null 2>&1 || \
      KUBECONFIG="$KUBECONFIG_PATH" kubectl create secret generic gateway-provider-keys -n cetirun-system \
        --from-env-file="${PRIVATE_DIR}/gateway-provider-keys.env"
    KUBECONFIG="$KUBECONFIG_PATH" kubectl get secret cetirun-ai-gateway-auth -n cetirun-system >/dev/null 2>&1 || \
      KUBECONFIG="$KUBECONFIG_PATH" kubectl create secret generic cetirun-ai-gateway-auth -n cetirun-system \
        --from-literal=master-key="sk-$(openssl rand -hex 24)" \
        --from-literal=salt-key="$(openssl rand -hex 32)" \
        --from-literal=ui-password="$(openssl rand -hex 16)"
    KUBECONFIG="$KUBECONFIG_PATH" kubectl get secret gateway-valkey-auth -n cetirun-system >/dev/null 2>&1 || \
      KUBECONFIG="$KUBECONFIG_PATH" kubectl create secret generic gateway-valkey-auth -n cetirun-system \
        --from-literal=redis-password="$(openssl rand -hex 24)"

    # 2b. 可选：创建 GitHub Personal OAuth Secret（cetirun-credentials/${GITHUB_OAUTH_SECRET_NAME}）
    if [[ "$ENABLE_GITHUB_OAUTH" == "true" ]]; then
      ensure_github_oauth_secret
    fi
  fi

  # 3. 查询集群目标坐标与 MCR Custom 镜像 digest
  local ver_no_v="${RELEASE_TAG#v}"
  local git_sha ctx cluster server cluster_uid admin_user pi_digest vscode_digest
  git_sha="$(git -C "$WORKTREE_DIR" rev-parse HEAD)"
  ctx="$(KUBECONFIG="$KUBECONFIG_PATH" kubectl config view --minify -o jsonpath='{.contexts[0].name}')"
  cluster="$(KUBECONFIG="$KUBECONFIG_PATH" kubectl config view --minify -o jsonpath='{.contexts[0].context.cluster}')"
  server="$(KUBECONFIG="$KUBECONFIG_PATH" kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')"
  cluster_uid="$(KUBECONFIG="$KUBECONFIG_PATH" kubectl get namespace kube-system -o jsonpath='{.metadata.uid}')"
  admin_user="$(KUBECONFIG="$KUBECONFIG_PATH" kubectl auth whoami -o jsonpath='{.status.userInfo.username}')"
  pi_digest="$(docker buildx imagetools inspect "mcr.microsoft.com/aks/ai-runtime/cetirun/cetirun-pi-agent:${ver_no_v}" --format '{{.Manifest.Digest}}')"
  vscode_digest="$(docker buildx imagetools inspect "mcr.microsoft.com/aks/ai-runtime/cetirun/cetirun-vscode:${ver_no_v}" --format '{{.Manifest.Digest}}')"

  # 4. 生成 environment.yaml
  local include_sandbox_sources="false"
  if [[ "$ENABLE_SANDBOX_EXECUTION" == "true" ]] && sandbox_platform_configmap_exists; then
    include_sandbox_sources="true"
    log "检测到集群已存在 cetirun-system/${SANDBOX_PLATFORM_CONFIGMAP}，在 environment.yaml 中保留 Sandbox 执行配置"
  fi

  python3 -B - <<PY
import json, os, yaml

private_dir = "${PRIVATE_DIR}"
s2 = json.load(open(os.path.join(private_dir, "stage2-outputs.json")))
s3 = json.load(open(os.path.join(private_dir, "stage3-outputs.json")))
ca_bundle = open(os.path.join(private_dir, "admission-tls", "ca-bundle.txt")).read().strip()
rev = s3["istioRevision"]
admin_user = "${admin_user}"
owner_alias = admin_user.split("@")[0].lower()

litellm_params = {
    "model": "azure/${MODEL_DEPLOYMENT_NAME}",
    "api_base": "${openai_ep}",
    "api_version": "${MODEL_API_VERSION}",
}
if "${FOUNDRY_AUTH_MODE}" == "apikey":
    litellm_params["api_key"] = "os.environ/AZURE_OPENAI_KEY"

env = {
    "target": {
        "kubeconfig": "${KUBECONFIG_PATH}",
        "context": "${ctx}",
        "cluster": "${cluster}",
        "server": "${server}",
        "clusterUID": "${cluster_uid}",
    },
    "release": {
        "registry": "mcr.microsoft.com/aks/ai-runtime/cetirun",
        "version": "${ver_no_v}",
        "gitSHA": "${git_sha}",
    },
    "domain": s3["domain"],
    "identityRealm": "${CLUSTER_NAME}",
    "ownerAlias": owner_alias,
    "modelRouting": {"mode": "direct"},
    "identity": {
        "tenantId": s3["tenantId"],
        "portalClientId": s3["portalClientId"],
        "blueprintClientId": s3["blueprintClientId"],
        "authorizationClientId": s3["authorizationClientId"],
        "encryptionClientId": s3["encryptionClientId"],
        "keyVaultKeyUrl": s3["keyVaultKeyUrl"],
    },
    "istio": {
        "release": "cetirun-istio",
        "namespace": "cetirun-istio",
        "mode": "manage",
        "tlsMode": "external",
        "revision": rev,
        "controlPlaneNamespace": "aks-istio-system",
        "controlPlaneDeployment": f"istiod-{rev}",
        "ingressNamespace": "aks-istio-ingress",
        "ingressDeployment": f"aks-istio-ingressgateway-external-{rev}",
        "ingressServiceAccount": "aks-istio-ingressgateway-external",
        "meshConfigMap": f"istio-shared-configmap-{rev}",
        "values": {
            "allowedGroups": s3["allowedGroupId"],
            "gateway": {"includeWildcardHost": False},
            "cookieSecretLegacyNamespace": "",
            "oauth2Proxy": {
                "skipJwtBearerTokens": False,
                "logging": {"request": False, "auth": False, "standard": True},
            },
        },
    },
    "broker": {
        "release": "cetirun-agent-broker",
        "namespace": "cetirun-credentials",
        "values": {"tls": {"secretName": "broker-tls"}},
    },
    "platform": {
        "release": "cetirun-platform",
        "namespace": "cetirun-system",
        "values": {
            "cetirun-operator": {
                "cetiadmin": {
                    "enabled": "${CETIADMIN_ENABLED}".lower() == "true",
                    "owner": {
                        "alias": owner_alias,
                        "tenantID": s3["tenantId"],
                        "objectID": s3["userObjectId"],
                    },
                    "kubernetes": {
                        "apiServer": "https://kubernetes.default.svc",
                        "caConfigMapName": "kube-root-ca.crt",
                    },
                    "model": {
                        "default": "${MODEL_NAME}",
                        "initialMonthlyBudgetUSD": "${CETIADMIN_MONTHLY_BUDGET_USD}",
                    },
                },
                "azure": {"clientId": s3["blueprintClientId"]},
                "sandboxAdmission": {
                    "tlsSecretName": "cetirun-sandbox-admission-tls",
                    "caBundle": ca_bundle,
                    "adminUsers": [admin_user],
                },
                "connectionsMCP": {"caSecretName": "connections-mcp-ca"},
                "customRuntime": {
                    "approvedImages": [
                        f"mcr.microsoft.com/aks/ai-runtime/cetirun/cetirun-pi-agent@${pi_digest}",
                        f"mcr.microsoft.com/aks/ai-runtime/cetirun/cetirun-vscode@${vscode_digest}",
                    ],
                    "storageClass": "sandbox-home",
                    "storageSize": "100Gi",
                    "accessMode": "ReadWriteOnce",
                    "fsGroup": 1024,
                },
            },
            "cetirun-connections-mcp": {
                "tls": {"secretName": "connections-mcp-tls"},
                "broker": {"clientTLSSecretName": "broker-client-tls"},
            },
            "cetirun-ai-gateway": {
                "providerCredentials": {"existingSecret": "gateway-provider-keys"},
                "auth": {
                    "masterKey": {"existingSecret": "cetirun-ai-gateway-auth"},
                    "saltKey": {"existingSecret": "cetirun-ai-gateway-auth"},
                    "adminUI": {"passwordSecret": {"existingSecret": "cetirun-ai-gateway-auth"}},
                },
                "redis": {"passwordSecret": {"existingSecret": "gateway-valkey-auth"}},
                "postgresql": {
                    "bundled": {"persistence": {"storageClass": "default", "size": "100Gi"}},
                },
                "models": [{
                    "model_name": "${MODEL_NAME}",
                    "litellm_params": litellm_params,
                    "model_info": {"base_model": "azure/${MODEL_BASE_NAME}"},
                }],
            },
        },
    },
    "observability": {
        "clusterName": "${CLUSTER_NAME}",
        "adx": {
            "endpoint": s2["adxClusterUri"]["value"],
            "databases": {
                "logs": "CetiRunLogs",
                "metrics": "CetiRunMetrics",
                "agentLogs": "CetiRunAgents",
            },
        },
        "ingestorClientId": s2["adxIngestorClientId"]["value"],
    },
}

if "${TLS_MODE}" == "public-tls":
    dns_cfg = {"mode": "azure-public-ip", "label": "${PUBLIC_IP_DNS_LABEL}"} if "${DNS_MODE}" == "azure-public-ip" else {"mode": "custom", "domain": s3["domain"]}
    pub_tls = {
        "enabled": True,
        "dns": dns_cfg,
        "ingressService": "aks-istio-ingressgateway-external",
        "gatewayName": "cetirun-acme-http",
        "certManager": {
            "mode": "install",
            "namespace": "cert-manager",
            "release": "cert-manager",
            "chartArchive": os.path.join(private_dir, "cert-manager-${CERT_MANAGER_VERSION}.tgz"),
        },
        "acme": {"email": "${ACME_EMAIL}"},
        "stateDirectory": os.path.join(private_dir, "public-tls-state"),
        "timeoutSeconds": 600,
    }
    if "${DNS_MODE}" == "azure-public-ip":
        pub_tls["azure"] = {
            "subscriptionId": s3["subscriptionId"],
            "tenantId": s3["tenantId"],
            "resourceGroup": "${RESOURCE_GROUP}",
            "clusterName": "${CLUSTER_NAME}",
        }
    env["publicTLS"] = pub_tls

if "${ENABLE_SHARED_SKILLS}" == "true" and s3.get("sharedSkillsAccount"):
    env["sharedSkills"] = {
        "storageClassName": "${SHARED_SKILLS_STORAGE_CLASS}",
        "resourceGroup": "${RESOURCE_GROUP}",
        "storageAccount": s3["sharedSkillsAccount"],
        "containerName": "${SHARED_SKILLS_CONTAINER}",
        "protocol": "nfs",
    }

if "${ENABLE_GITHUB_OAUTH}" == "true":
    env["broker"]["values"]["providers"] = {
        "github": {
            "credentialsSecretName": "${GITHUB_OAUTH_SECRET_NAME}",
            "clientIDKey": "client-id",
            "clientSecretKey": "client-secret",
        }
    }

if "${include_sandbox_sources}" == "true":
    op = env["platform"]["values"]["cetirun-operator"]
    op["sandboxAdmission"]["podsEnabled"] = True
    op["sandboxSources"] = {
        "enabled": True,
        "nativeExecution": True,
        "bootstrapOwnedPrerequisites": True,
        "platformConfigMapName": "${SANDBOX_PLATFORM_CONFIGMAP}",
    }
    op["connectionsMCP"]["nativeEnabled"] = True
    env["platform"]["values"]["cetirun-connections-mcp"]["nativeSandbox"] = {
        "enabled": True,
        "operatorNamespace": "cetirun-system",
        "peerUID": "connections-mcp",
    }
    env["platform"]["values"]["cetirun-portal"] = {
        "sandboxRuntimeDefaultsFromController": True,
    }

out_path = os.path.join(private_dir, "environment.yaml")
with open(out_path, "w") as f:
    yaml.safe_dump(env, f, sort_keys=False)
os.chmod(out_path, 0o600)
PY

  # 5. 运行离线 make deploy-plan
  make -C "$WORKTREE_DIR" deploy-plan DEPLOY_CONFIG="${PRIVATE_DIR}/environment.yaml" | redact_uuids
  log "阶段 4 完成: 离线 make deploy-plan 通过"
}

sandbox_platform_configmap_exists() {
  KUBECONFIG="$KUBECONFIG_PATH" kubectl get configmap "${SANDBOX_PLATFORM_CONFIGMAP}" -n cetirun-system >/dev/null 2>&1
}

ensure_github_oauth_secret() {
  if KUBECONFIG="$KUBECONFIG_PATH" kubectl get secret "${GITHUB_OAUTH_SECRET_NAME}" -n cetirun-credentials >/dev/null 2>&1; then
    log "复用已有 Secret cetirun-credentials/${GITHUB_OAUTH_SECRET_NAME}"
    return 0
  fi

  local id_file="${GITHUB_OAUTH_CLIENT_ID_FILE:-${PRIVATE_DIR}/github-oauth/client-id}"
  local sec_file="${GITHUB_OAUTH_CLIENT_SECRET_FILE:-${PRIVATE_DIR}/github-oauth/client-secret}"

  if [[ ! -s "$id_file" || ! -s "$sec_file" ]]; then
    if [[ "$AUTO_YES" == "true" ]]; then
      die "ENABLE_GITHUB_OAUTH=true 但未找到 Secret cetirun-credentials/${GITHUB_OAUTH_SECRET_NAME} 或凭据文件 (${id_file}, ${sec_file})。请先在 GitHub 创建 OAuth App（回调 https://<domain>/api/v1/connections/callback）并保存纯值文件后再继续。"
    fi
    mkdir -p -m 700 "${PRIVATE_DIR}/github-oauth"
    local gh_id="" gh_sec=""
    read -r -p "请输入 GitHub OAuth App Client ID: " gh_id
    read -r -s -p "请输入 GitHub OAuth App Client Secret（隐藏输入）: " gh_sec
    echo ""
    [[ -n "$gh_id" && -n "$gh_sec" ]] || die "GitHub OAuth Client ID 和 Client Secret 不能为空"
    printf '%s' "$gh_id" > "$id_file"
    printf '%s' "$gh_sec" > "$sec_file"
    chmod 600 "$id_file" "$sec_file"
  fi

  local tmp_dir
  tmp_dir="$(mktemp -d "${PRIVATE_DIR}/.github-oauth.XXXXXX")"
  chmod 700 "$tmp_dir"
  # 去除首尾空白/换行，避免编辑器末尾换行导致 OAuth 校验失败
  tr -d '\r\n' < "$id_file" > "${tmp_dir}/client-id"
  tr -d '\r\n' < "$sec_file" > "${tmp_dir}/client-secret"
  chmod 600 "${tmp_dir}/client-id" "${tmp_dir}/client-secret"
  KUBECONFIG="$KUBECONFIG_PATH" kubectl create secret generic "${GITHUB_OAUTH_SECRET_NAME}" \
    -n cetirun-credentials \
    --from-file=client-id="${tmp_dir}/client-id" \
    --from-file=client-secret="${tmp_dir}/client-secret"
  rm -rf "$tmp_dir"
  log "已创建 Secret cetirun-credentials/${GITHUB_OAUTH_SECRET_NAME}"
}

env_has_sandbox_sources_enabled() {
  [[ -f "${PRIVATE_DIR}/environment.yaml" ]] || return 1
  python3 -B - "${PRIVATE_DIR}/environment.yaml" <<'PY'
import sys, yaml
with open(sys.argv[1], "r", encoding="utf-8") as f:
    cfg = yaml.safe_load(f) or {}
pv = cfg.get("platform", {}).get("values", {})
op = pv.get("cetirun-operator", {})
sources = op.get("sandboxSources", {})
mcp_native = op.get("connectionsMCP", {}).get("nativeEnabled") is True
mcp_sandbox = pv.get("cetirun-connections-mcp", {}).get("nativeSandbox", {}).get("enabled") is True
ok = sources.get("enabled") is True and bool(sources.get("platformConfigMapName")) and mcp_native and mcp_sandbox
sys.exit(0 if ok else 1)
PY
}

enable_sandbox_execution_values_in_env() {
  python3 -B - "${PRIVATE_DIR}/environment.yaml" "${SANDBOX_PLATFORM_CONFIGMAP}" <<'PY'
import os, sys, yaml

path, cm_name = sys.argv[1], sys.argv[2]
with open(path, "r", encoding="utf-8") as f:
    cfg = yaml.safe_load(f)

pv = cfg.setdefault("platform", {}).setdefault("values", {})
op = pv.setdefault("cetirun-operator", {})
op.setdefault("sandboxAdmission", {})["podsEnabled"] = True
op["sandboxSources"] = {
    "enabled": True,
    "nativeExecution": True,
    "bootstrapOwnedPrerequisites": True,
    "platformConfigMapName": cm_name,
}
op.setdefault("connectionsMCP", {})["nativeEnabled"] = True
pv.setdefault("cetirun-connections-mcp", {})["nativeSandbox"] = {
    "enabled": True,
    "operatorNamespace": "cetirun-system",
    "peerUID": "connections-mcp",
}
pv.setdefault("cetirun-portal", {})["sandboxRuntimeDefaultsFromController"] = True

tmp_path = path + ".tmp"
fd = os.open(tmp_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
with os.fdopen(fd, "w", encoding="utf-8") as f:
    yaml.safe_dump(cfg, f, sort_keys=False)
os.replace(tmp_path, path)
os.chmod(path, 0o600)
PY
}

generate_and_apply_sandbox_platform_configmap() {
  local platform_json="${PRIVATE_DIR}/platform.json"
  log "从目标集群采集运行时/存储/网络拓扑并生成 ${platform_json}..."

  python3 -B - "$KUBECONFIG_PATH" "$platform_json" "$SUB_ID" "$RESOURCE_GROUP" "$CLUSTER_NAME" <<'PY'
import ipaddress
import json
import os
import subprocess
import sys

kubeconfig, out_path, sub_id, rg, cluster = sys.argv[1:6]

def run_out(cmd):
    return subprocess.run(cmd, capture_output=True, text=True, check=True).stdout.strip()

def kget(*args):
    return run_out(["kubectl", "--kubeconfig", kubeconfig, *args])

cilium_img = kget("get", "ds", "cilium", "-n", "kube-system", "-o", "jsonpath={.spec.template.spec.containers[0].image}")
cilium_ver = cilium_img.rsplit(":", 1)[-1]
kube_dns_ip = kget("get", "svc", "kube-dns", "-n", "kube-system", "-o", "jsonpath={.spec.clusterIP}")
gw_ip = kget("get", "svc", "cetirun-ai-gateway", "-n", "cetirun-system", "-o", "jsonpath={.spec.clusterIP}")
platform_rel = kget("get", "svc", "cetirun-ai-gateway", "-n", "cetirun-system", "-o", "jsonpath={.spec.selector.app\\.kubernetes\\.io/instance}")
mcp_ips_raw = kget("get", "svc", "cetirun-connections-mcp", "-n", "cetirun-system", "-o", "jsonpath={.spec.clusterIPs[*]}")
mcp_ips = [ip for ip in mcp_ips_raw.split() if ip]
ingress_uid = kget("get", "deploy", "-n", "aks-istio-ingress", "-l", "app=aks-istio-ingressgateway-external", "-o", "jsonpath={.items[0].metadata.uid}")
api_ips_raw = kget("get", "endpointslices", "-n", "default", "-l", "kubernetes.io/service-name=kubernetes", "-o", "jsonpath={.items[*].endpoints[*].addresses[*]}")
api_ips = sorted({ip for ip in api_ips_raw.split() if ip})
rc_uid = kget("get", "runtimeclass", "kata-vm-isolation", "-o", "jsonpath={.metadata.uid}")
rc_handler = kget("get", "runtimeclass", "kata-vm-isolation", "-o", "jsonpath={.handler}")
sc_uid = kget("get", "storageclass", "sandbox-home", "-o", "jsonpath={.metadata.uid}")
sc_prov = kget("get", "storageclass", "sandbox-home", "-o", "jsonpath={.provisioner}")

required = {
    "cilium_ver": cilium_ver,
    "kube_dns_ip": kube_dns_ip,
    "gw_ip": gw_ip,
    "platform_rel": platform_rel,
    "mcp_ips": mcp_ips,
    "ingress_uid": ingress_uid,
    "api_ips": api_ips,
    "rc_uid": rc_uid,
    "rc_handler": rc_handler,
    "sc_uid": sc_uid,
    "sc_prov": sc_prov,
}
missing = [k for k, v in required.items() if not v]
if missing:
    print("Missing cluster values for platform.json:", missing, file=sys.stderr)
    sys.exit(1)

pod_cidrs = ["10.244.0.0/16"]
service_cidrs = ["172.16.0.0/16"]
node_cidrs = ["10.224.0.0/12"]

try:
    aks_info = json.loads(run_out([
        "az", "aks", "show", "--subscription", sub_id,
        "--resource-group", rg, "--name", cluster,
        "--query", "{network:networkProfile,nodeRg:nodeResourceGroup}", "-o", "json",
    ]))
    net = aks_info.get("network") or {}
    if net.get("podCidrs"):
        pod_cidrs = net["podCidrs"]
    elif net.get("podCidr"):
        pod_cidrs = [net["podCidr"]]
    if net.get("serviceCidrs"):
        service_cidrs = net["serviceCidrs"]
    elif net.get("serviceCidr"):
        service_cidrs = [net["serviceCidr"]]
    node_rg = aks_info.get("nodeRg") or ""
    if node_rg:
        prefixes = json.loads(run_out([
            "az", "network", "vnet", "list", "--subscription", sub_id,
            "--resource-group", node_rg, "--query", "[].subnets[].addressPrefix", "-o", "json",
        ]))
        nodes_obj = json.loads(kget("get", "nodes", "-o", "json"))
        node_ips = [
            ipaddress.ip_address(a["address"])
            for item in nodes_obj.get("items", [])
            for a in item.get("status", {}).get("addresses", [])
            if a.get("type") == "InternalIP"
        ]
        matched = [
            str(ipaddress.ip_network(p))
            for p in prefixes if p
            if node_ips and any(ip in ipaddress.ip_network(p) for ip in node_ips)
        ]
        if matched:
            node_cidrs = sorted(set(matched))
except Exception as exc:
    print(f"WARNING: failed to query AKS CIDRs dynamically, using template defaults: {exc}", file=sys.stderr)

doc = {
    "version": "v1",
    "registrations": {
        "kata": {
            "Available": True,
            "Capabilities": {
                "profile": "native-single-start",
                "runtimeClassName": "kata-vm-isolation",
                "revision": "kata-1",
                "hostResourceLimits": True,
                "perContainerResourceLimits": False,
                "requirePerContainerResourceLimits": False,
                "readOnlyRootFilesystem": True,
                "homeAccessModes": ["ReadWriteOncePod"],
                "ipFamilies": ["IPv4"],
                "protocols": ["TCP", "UDP"],
                "guestExternalNetwork": True,
                "denyPrecedence": True,
                "nodeTraffic": True,
                "dnsIPRestrictions": True,
                "blockedPorts": False,
                "blockedFQDNs": False,
                "authenticatedIngress": True,
                "disabledIngress": False,
                "mutualTLS": False,
                "kubernetesAccess": False,
                "entraID": False,
                "enforcementObservation": False,
                "restrictiveFailure": False,
            },
        }
    },
    "platforms": {
        "kata": {
            "adapter": {
                "name": "cilium",
                "revision": cilium_ver,
                "qualified": False,
                "available": True,
            },
            "topology": {
                "revision": "topology-1",
                "managedPeersComplete": True,
                "dnsResolverIPs": [kube_dns_ip],
                "dns": [
                    {
                        "name": "coredns",
                        "namespace": "kube-system",
                        "uid": "coredns",
                        "ips": [kube_dns_ip],
                        "podSelector": {"k8s-app": "kube-dns"},
                    }
                ],
                "gateway": [
                    {
                        "peer": {
                            "name": "cetirun-ai-gateway",
                            "namespace": "cetirun-system",
                            "uid": "ai-gateway",
                            "ips": [gw_ip],
                            "podSelector": {
                                "app.kubernetes.io/name": "cetirun-ai-gateway",
                                "app.kubernetes.io/instance": platform_rel,
                                "app.kubernetes.io/component": "gateway",
                                "sandbox.cetirun.microsoft.com/peer": "ai-gateway",
                            },
                        },
                        "ports": [{"port": 4000, "protocol": "TCP"}],
                    }
                ],
                "ingress": [
                    {
                        "peer": {
                            "name": "aks-istio-ingressgateway-external",
                            "namespace": "aks-istio-ingress",
                            "uid": ingress_uid,
                            "podSelector": {"istio": "aks-istio-ingressgateway-external"},
                        },
                        "trustedProxyCIDRs": pod_cidrs,
                        "ports": [
                            {"port": 18789, "protocol": "TCP"},
                            {"port": 7681, "protocol": "TCP"},
                            {"port": 8642, "protocol": "TCP"},
                            {"port": 9120, "protocol": "TCP"},
                        ],
                    }
                ],
                "peers": [
                    {
                        "name": "cetirun-connections-mcp",
                        "namespace": "cetirun-system",
                        "uid": "connections-mcp",
                        "ips": mcp_ips,
                    }
                ],
                "podCIDRs": pod_cidrs,
                "serviceCIDRs": service_cidrs,
                "nodeCIDRs": node_cidrs,
                "managementCIDRs": [f"{ip}/32" for ip in api_ips] + ["168.63.129.16/32"],
                "metadataCIDRs": ["169.254.169.254/32"],
            },
        }
    },
    "runtimeClasses": {
        "kata-vm-isolation": {"UID": rc_uid, "Handler": rc_handler}
    },
    "storageClasses": {
        "sandbox-home": {"UID": sc_uid, "Provisioner": sc_prov}
    },
}

tmp_path = out_path + ".tmp"
fd = os.open(tmp_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
with os.fdopen(fd, "w", encoding="utf-8") as f:
    json.dump(doc, f, indent=2)
    f.write("\n")
os.replace(tmp_path, out_path)
os.chmod(out_path, 0o600)
PY

  jq empty "$platform_json"
  if sandbox_platform_configmap_exists; then
    KUBECONFIG="$KUBECONFIG_PATH" kubectl create configmap "${SANDBOX_PLATFORM_CONFIGMAP}" \
      -n cetirun-system --from-file=platform.json="$platform_json" \
      --dry-run=client -o yaml | KUBECONFIG="$KUBECONFIG_PATH" kubectl replace -f -
    log "已更新 ConfigMap cetirun-system/${SANDBOX_PLATFORM_CONFIGMAP}"
  else
    KUBECONFIG="$KUBECONFIG_PATH" kubectl create configmap "${SANDBOX_PLATFORM_CONFIGMAP}" \
      -n cetirun-system --from-file=platform.json="$platform_json"
    log "已创建 ConfigMap cetirun-system/${SANDBOX_PLATFORM_CONFIGMAP}"
  fi
}

# ==============================================================================
# Stage 5: 运行 make deploy (+ Sandbox 平台注册与启用 + public-tls 校验)
# ==============================================================================
stage_5_deploy() {
  log "=== [阶段 5] 执行 make deploy ==="
  local sandbox_note=""
  if [[ "$ENABLE_SANDBOX_EXECUTION" == "true" ]]; then
    sandbox_note="
Sandbox 平台注册: 启用（创建/更新 cetirun-system/${SANDBOX_PLATFORM_CONFIGMAP} 并配置 Operator/Portal 读取已批准 StorageClass）。"
  fi
  confirm_stage "阶段 5: 向集群部署 CetiRun (${RELEASE_TAG})" \
    "目标集群: ${CLUSTER_NAME} (私有 kubeconfig: ${KUBECONFIG_PATH})
配置文件: ${PRIVATE_DIR}/environment.yaml
操作: 安装/升级 cetirun-istio、cetirun-agent-broker、cetirun-platform 并启用全局 Sandbox admission。${sandbox_note}"

  [[ "$DRY_RUN" != "true" ]] || { log "[dry-run] 跳过 make deploy"; return 0; }

  # 部署前确保 ADX 处于 Running（避免 ingestor 因 NXDOMAIN 超时）
  ensure_adx_running_and_no_autostop

  # 预热 kubectl discovery 缓存，避免首次 --request-timeout=15s 超时
  KUBECONFIG="$KUBECONFIG_PATH" kubectl get crd gateways.networking.istio.io >/dev/null 2>&1 || true

  local sandbox_already_in_env="false"
  if [[ "$ENABLE_SANDBOX_EXECUTION" == "true" ]] && env_has_sandbox_sources_enabled && sandbox_platform_configmap_exists; then
    sandbox_already_in_env="true"
  fi

  log "开始运行 make deploy（日志: ${PRIVATE_DIR}/platform-deploy.log）..."
  PYTHONUNBUFFERED=1 KUBECONFIG="$KUBECONFIG_PATH" \
    make -C "$WORKTREE_DIR" deploy DEPLOY_CONFIG="${PRIVATE_DIR}/environment.yaml" \
    > "${PRIVATE_DIR}/platform-deploy.log" 2>&1
  tail -n 10 "${PRIVATE_DIR}/platform-deploy.log" | redact_uuids

  if [[ "$ENABLE_SANDBOX_EXECUTION" == "true" && "$sandbox_already_in_env" != "true" ]]; then
    log "首次启用 Sandbox 执行：注册平台 ConfigMap 并升级 Operator/Portal 配置..."
    generate_and_apply_sandbox_platform_configmap
    enable_sandbox_execution_values_in_env
    make -C "$WORKTREE_DIR" deploy-plan DEPLOY_CONFIG="${PRIVATE_DIR}/environment.yaml" | redact_uuids
    log "开始运行第二次 make deploy 以启用 Sandbox 执行与 Portal StorageClass 选项（日志: ${PRIVATE_DIR}/platform-deploy-sandbox.log）..."
    PYTHONUNBUFFERED=1 KUBECONFIG="$KUBECONFIG_PATH" \
      make -C "$WORKTREE_DIR" deploy DEPLOY_CONFIG="${PRIVATE_DIR}/environment.yaml" \
      > "${PRIVATE_DIR}/platform-deploy-sandbox.log" 2>&1
    tail -n 10 "${PRIVATE_DIR}/platform-deploy-sandbox.log" | redact_uuids
  fi

  if [[ "$TLS_MODE" == "public-tls" ]]; then
    log "运行 make deploy-verify..."
    KUBECONFIG="$KUBECONFIG_PATH" \
      make -C "$WORKTREE_DIR" deploy-verify DEPLOY_CONFIG="${PRIVATE_DIR}/environment.yaml" | redact_uuids
  fi
  log "阶段 5 完成"
}

# ==============================================================================
# Stage 6: 端到端只读验收与访问信息输出
# ==============================================================================
stage_6_verify() {
  log "=== [阶段 6] 端到端验收检查 ==="
  local domain
  domain="$(jq -r '.domain' "${PRIVATE_DIR}/stage3-outputs.json")"

  echo "--- 1. Helm releases ---"
  KUBECONFIG="$KUBECONFIG_PATH" helm list -A --filter '^cetirun-'

  echo "--- 2. Pod 就绪状态 ---"
  for ns in cetirun-istio cetirun-credentials cetirun-system cetirun-cetiadmin; do
    if KUBECONFIG="$KUBECONFIG_PATH" kubectl get ns "$ns" >/dev/null 2>&1; then
      local bad cnt
      bad="$(KUBECONFIG="$KUBECONFIG_PATH" kubectl get pods -n "$ns" --no-headers | grep -vE '([0-9]+)/\1\s+Running' | grep -v 'Completed' || true)"
      if [[ -z "$bad" ]]; then
        cnt="$(KUBECONFIG="$KUBECONFIG_PATH" kubectl get pods -n "$ns" --no-headers | grep -c 'Running' || true)"
        echo "  ${ns}: ALL READY (${cnt} Running)"
      else
        echo "  ${ns}: NOT READY"
        echo "$bad"
      fi
    fi
  done

  echo "--- 3. CetiAdmin Kata & HOME PVC ---"
  KUBECONFIG="$KUBECONFIG_PATH" kubectl get agents -A || true
  KUBECONFIG="$KUBECONFIG_PATH" kubectl get pod cetirun-cetiadmin-0 -n cetirun-cetiadmin \
    -o jsonpath='  runtimeClassName={.spec.runtimeClassName}{"\n"}' 2>/dev/null || true
  KUBECONFIG="$KUBECONFIG_PATH" kubectl get pvc -n cetirun-cetiadmin \
    -o custom-columns=NAME:.metadata.name,STATUS:.status.phase,STORAGECLASS:.spec.storageClassName,CAPACITY:.status.capacity.storage 2>/dev/null || true

  if [[ "$ENABLE_SANDBOX_EXECUTION" == "true" ]]; then
    echo "--- 3b. Sandbox 平台注册与 Portal StorageClass 配置 ---"
    if sandbox_platform_configmap_exists; then
      echo "  ConfigMap cetirun-system/${SANDBOX_PLATFORM_CONFIGMAP}: OK"
    else
      echo "  ConfigMap cetirun-system/${SANDBOX_PLATFORM_CONFIGMAP}: MISSING"
    fi
    KUBECONFIG="$KUBECONFIG_PATH" kubectl -n cetirun-system get deploy cetirun-portal \
      -o jsonpath='{range .spec.template.spec.containers[*].env[?(@.name=="SANDBOX_STORAGE_PLATFORM_NAMESPACE")]}  {.name}={.value}{"\n"}{end}{range .spec.template.spec.containers[*].env[?(@.name=="SANDBOX_STORAGE_PLATFORM_CONFIG_MAP_NAME")]}  {.name}={.value}{"\n"}{end}' 2>/dev/null || true
    echo "  Portal RBAC get configmap/${SANDBOX_PLATFORM_CONFIGMAP}: $(KUBECONFIG="$KUBECONFIG_PATH" kubectl auth can-i get "configmaps/${SANDBOX_PLATFORM_CONFIGMAP}" -n cetirun-system --as=system:serviceaccount:cetirun-system:cetirun-portal 2>/dev/null || echo 'unknown')"
    echo "  Portal RBAC get storageclasses/sandbox-home: $(KUBECONFIG="$KUBECONFIG_PATH" kubectl auth can-i get storageclasses/sandbox-home --as=system:serviceaccount:cetirun-system:cetirun-portal 2>/dev/null || echo 'unknown')"
    KUBECONFIG="$KUBECONFIG_PATH" kubectl -n cetirun-system get deploy cetirun-operator \
      -o jsonpath='{range .spec.template.spec.containers[*].env[?(@.name=="CONNECTIONS_MCP_NATIVE_ENABLED")]}  Operator {.name}={.value}{"\n"}{end}' 2>/dev/null || true
  fi

  if [[ "$ENABLE_GITHUB_OAUTH" == "true" ]]; then
    echo "--- 3c. GitHub Personal OAuth 配置 ---"
    if KUBECONFIG="$KUBECONFIG_PATH" kubectl get secret "${GITHUB_OAUTH_SECRET_NAME}" -n cetirun-credentials >/dev/null 2>&1; then
      echo "  Secret cetirun-credentials/${GITHUB_OAUTH_SECRET_NAME}: OK"
    else
      echo "  Secret cetirun-credentials/${GITHUB_OAUTH_SECRET_NAME}: MISSING"
    fi
    if KUBECONFIG="$KUBECONFIG_PATH" kubectl -n cetirun-credentials get deploy cetirun-agent-broker \
      -o jsonpath='{range .spec.template.spec.containers[0].env[*]}{.name}{"\n"}{end}' 2>/dev/null | grep -qx 'GITHUB_OAUTH_CLIENT_ID'; then
      echo "  Broker GITHUB_OAUTH_CLIENT_ID: CONFIGURED"
    else
      echo "  Broker GITHUB_OAUTH_CLIENT_ID: MISSING"
    fi
  fi

  echo "--- 4. 公网 HTTPS 入口保护校验 ---"
  curl -skI --max-time 10 "https://${domain}/" | grep -iE '^(HTTP/|location:)' | head -n 2 | redact_uuids || true
  curl -skI --max-time 10 "https://${domain}/api/v1/agents" | grep -iE '^HTTP/' | head -n 1 || true

  echo "--- 5. AI Gateway -> Foundry (${MODEL_NAME}) 实时调用校验 ---"
  local gw_pod
  gw_pod="$(KUBECONFIG="$KUBECONFIG_PATH" kubectl get pods -n cetirun-system -l app.kubernetes.io/component=gateway -o jsonpath='{.items[0].metadata.name}')"
  KUBECONFIG="$KUBECONFIG_PATH" kubectl exec -n cetirun-system "$gw_pod" -c gateway -- python3 -c "
import json, os, urllib.request
key = os.environ.get('LITELLM_MASTER_KEY', '')
h = {'Authorization': f'Bearer {key}', 'Content-Type': 'application/json'}
req = urllib.request.Request('http://127.0.0.1:4000/v1/chat/completions',
  data=json.dumps({'model': '${MODEL_NAME}', 'messages': [{'role': 'user', 'content': 'Reply with exactly: OK'}], 'max_completion_tokens': 16}).encode(), headers=h)
with urllib.request.urlopen(req, timeout=30) as r:
  print('  model call SUCCEEDED, reply =', repr(json.loads(r.read())['choices'][0]['message']['content']))
"

  echo ""
  echo "============================================================"
  echo "CetiRun ${RELEASE_TAG} 安装与验收完成"
  echo "  Portal URL:    https://${domain}/"
  echo "  CetiAdmin URL: https://${domain}/ui/cetiadmin/"
  echo "  私有配置目录:   ${PRIVATE_DIR}"
  echo "  私有 kubeconfig: ${KUBECONFIG_PATH}"
  echo "  全局默认 az 订阅: $(az account show --query name -o tsv)"
  echo "============================================================"
}

main() {
  parse_args "$@"
  load_and_complete_config

  should_run_stage 0 && stage_0_tools_and_tag
  should_run_stage 1 && stage_1_preflight
  should_run_stage 2 && stage_2_cluster_and_adx
  should_run_stage 3 && stage_3_storage_identity_certs
  should_run_stage 4 && stage_4_models_and_plan
  should_run_stage 5 && stage_5_deploy
  should_run_stage 6 && stage_6_verify
}

main "$@"
