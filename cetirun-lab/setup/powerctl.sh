#!/usr/bin/env bash
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.
#
# CetiRun AKS & ADX (Azure Data Explorer) 启动/停止控制脚本
# 用法:
#   bash setup/powerctl.sh <start|stop|status> [选项]
#
# 特性:
#   - 显式传递 --subscription，不修改全局默认 az 订阅
#   - 自动发现订阅、资源组、AKS 与 ADX 资源名并缓存至 setup/power.conf（缺失时交互提示并保存）
#   - 启动/停止前先检测状态，已处于目标状态时打印信息并跳过
#   - 定时轮询状态，具备重试次数与超时双重上限，输出完成情况与起止时间戳/总耗时
#   - 注意: setup/power.conf 仅保存非敏感资源定位信息（不含密钥/凭据），但请勿提交到公开仓库

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEFAULT_CONFIG_FILE="${SCRIPT_DIR}/power.conf"
ADX_API_VERSION="2024-04-13"
CETIADMIN_WEBHOOK_NAME="cetirun-cetiadmin-admission"
ADMISSION_NAMESPACE="cetirun-system"
ADMISSION_DEPLOY_NAME="cetirun-sandbox-admission"

# 运行参数默认值
ACTION=""
TARGET="all"          # all | aks | adx
CONFIG_FILE="${DEFAULT_CONFIG_FILE}"
POLL_INTERVAL=15      # 轮询间隔（秒）
MAX_RETRIES=40        # 最大轮询次数
TIMEOUT_SECONDS=900   # 单服务超时上限（秒）
FORCE_DISCOVER="false"
SKIP_WEBHOOK="false"

# 资源配置（从配置文件加载 / 自动发现 / 用户输入）
SUBSCRIPTION_ID=""
SUBSCRIPTION_NAME=""
RESOURCE_GROUP=""
AKS_CLUSTER_NAME=""
ADX_CLUSTER_NAME=""
KUBECONFIG_PATH=""
WEBHOOK_BACKUP_FILE=""

# 汇总结果记录
ADX_RESULT="NOT_RUN"
ADX_INIT_STATE="-"
ADX_FINAL_STATE="-"
ADX_ELAPSED=0

AKS_RESULT="NOT_RUN"
AKS_INIT_STATE="-"
AKS_FINAL_STATE="-"
AKS_ELAPSED=0
WEBHOOK_STATUS="-"

now_ts() {
  date '+%Y-%m-%d %H:%M:%S %Z'
}

log() {
  printf '[%s] [INFO] %s\n' "$(now_ts)" "$*"
}

warn() {
  printf '[%s] [WARN] %s\n' "$(now_ts)" "$*" >&2
}

err() {
  printf '[%s] [ERROR] %s\n' "$(now_ts)" "$*" >&2
}

die() {
  err "$*"
  exit 1
}

format_duration() {
  local total="${1:-0}"
  local mins=$((total / 60))
  local secs=$((total % 60))
  if (( mins > 0 )); then
    printf '%dm %ds (%ds)' "$mins" "$secs" "$total"
  else
    printf '%ds' "$secs"
  fi
}

usage() {
  cat <<'EOF'
用法:
  bash setup/powerctl.sh <start|stop|status> [选项]

动作:
  start                    启动目标服务（默认先启动 ADX，再启动 AKS）
  stop                     停止目标服务（默认先停止 AKS，再停止 ADX）
  status                   仅查询并展示当前状态（只读，不做启停）

选项:
  --target <all|aks|adx>   目标服务范围（默认: all）
  --config <path>          配置文件路径（默认: setup/power.conf）
  --poll-interval <秒>     状态轮询间隔秒数（默认: 15）
  --max-retries <次>       单服务最大轮询次数（默认: 40）
  --timeout <秒>           单服务超时上限秒数（默认: 900）
  --skip-webhook           跳过 cetirun-cetiadmin-admission Webhook 自动备份/移除/恢复
  --discover               重新自动发现资源并覆盖配置文件
  -h, --help               显示此帮助信息

示例:
  bash setup/powerctl.sh status
  bash setup/powerctl.sh start
  bash setup/powerctl.sh stop --target adx
  bash setup/powerctl.sh start --poll-interval 20 --max-retries 45 --timeout 1200
EOF
}

require_cmd() {
  local cmd="$1"
  command -v "$cmd" >/dev/null 2>&1 || die "缺少必要命令: ${cmd}，请先安装后再运行。"
}

parse_args() {
  if (( $# == 0 )); then
    usage
    exit 1
  fi

  while (( $# > 0 )); do
    case "$1" in
      start|stop|status)
        [[ -z "$ACTION" ]] || die "重复指定动作: $1（已有: ${ACTION}）"
        ACTION="$1"
        shift
        ;;
      --target)
        [[ $# -ge 2 ]] || die "--target 需要参数 (all|aks|adx)"
        TARGET="$2"
        shift 2
        ;;
      --config)
        [[ $# -ge 2 ]] || die "--config 需要文件路径参数"
        CONFIG_FILE="$2"
        shift 2
        ;;
      --poll-interval)
        [[ $# -ge 2 ]] || die "--poll-interval 需要正整数参数"
        POLL_INTERVAL="$2"
        shift 2
        ;;
      --max-retries)
        [[ $# -ge 2 ]] || die "--max-retries 需要正整数参数"
        MAX_RETRIES="$2"
        shift 2
        ;;
      --timeout)
        [[ $# -ge 2 ]] || die "--timeout 需要正整数参数"
        TIMEOUT_SECONDS="$2"
        shift 2
        ;;
      --skip-webhook)
        SKIP_WEBHOOK="true"
        shift
        ;;
      --discover)
        FORCE_DISCOVER="true"
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        die "未知参数: $1（使用 --help 查看用法）"
        ;;
    esac
  done

  [[ -n "$ACTION" ]] || die "必须指定动作: start | stop | status"
  case "$TARGET" in
    all|aks|adx) ;;
    *) die "无效的 --target 值: ${TARGET}（仅支持 all | aks | adx）" ;;
  esac
  [[ "$POLL_INTERVAL" =~ ^[1-9][0-9]*$ ]] || die "--poll-interval 必须为正整数: ${POLL_INTERVAL}"
  [[ "$MAX_RETRIES" =~ ^[1-9][0-9]*$ ]] || die "--max-retries 必须为正整数: ${MAX_RETRIES}"
  [[ "$TIMEOUT_SECONDS" =~ ^[1-9][0-9]*$ ]] || die "--timeout 必须为正整数: ${TIMEOUT_SECONDS}"
}

# 安全读取 key=value 配置文件（不执行任意 shell 代码）
load_config_file() {
  local file="$1"
  [[ -f "$file" ]] || return 0

  local line key val
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
    if [[ "$line" =~ ^[[:space:]]*([A-Z0-9_]+)=(.*)$ ]]; then
      key="${BASH_REMATCH[1]}"
      val="${BASH_REMATCH[2]}"
      # 去掉首尾成对引号
      if [[ "$val" =~ ^\"(.*)\"$ ]]; then
        val="${BASH_REMATCH[1]}"
      elif [[ "$val" =~ ^\'(.*)\'$ ]]; then
        val="${BASH_REMATCH[1]}"
      fi
      case "$key" in
        SUBSCRIPTION_ID)     SUBSCRIPTION_ID="$val" ;;
        SUBSCRIPTION_NAME)   SUBSCRIPTION_NAME="$val" ;;
        RESOURCE_GROUP)      RESOURCE_GROUP="$val" ;;
        AKS_CLUSTER_NAME)    AKS_CLUSTER_NAME="$val" ;;
        ADX_CLUSTER_NAME)    ADX_CLUSTER_NAME="$val" ;;
        KUBECONFIG_PATH)     KUBECONFIG_PATH="$val" ;;
        WEBHOOK_BACKUP_FILE) WEBHOOK_BACKUP_FILE="$val" ;;
      esac
    fi
  done < "$file"
}

save_config_file() {
  local file="$1"
  local tmp_file="${file}.tmp.$$"
  mkdir -p "$(dirname "$file")"
  umask 077
  cat > "$tmp_file" <<EOF
# CetiRun AKS & ADX 启停配置文件（由 setup/powerctl.sh 自动生成/更新）
# 仅包含非敏感资源定位信息；请勿将包含真实订阅/资源名称的文件提交到公开仓库。
# 生成时间: $(now_ts)
SUBSCRIPTION_ID="${SUBSCRIPTION_ID}"
SUBSCRIPTION_NAME="${SUBSCRIPTION_NAME}"
RESOURCE_GROUP="${RESOURCE_GROUP}"
AKS_CLUSTER_NAME="${AKS_CLUSTER_NAME}"
ADX_CLUSTER_NAME="${ADX_CLUSTER_NAME}"
KUBECONFIG_PATH="${KUBECONFIG_PATH}"
WEBHOOK_BACKUP_FILE="${WEBHOOK_BACKUP_FILE}"
EOF
  mv "$tmp_file" "$file"
  chmod 600 "$file"
  log "已保存资源配置到: ${file} (权限 600)"
}

# 从 ~/.cetirun-* 私有目录自动提取非敏感定位参数（不读取任何密钥/凭据文件）
discover_from_private_dirs() {
  local dir
  local -a candidates=()
  while IFS= read -r dir; do
    [[ -d "$dir" ]] && candidates+=("$dir")
  done < <(ls -1dt "${HOME}"/.cetirun-* 2>/dev/null || true)

  (( ${#candidates[@]} > 0 )) || return 0

  for dir in "${candidates[@]}"; do
    # 1. config.env
    if [[ -f "${dir}/config.env" ]]; then
      local line key val
      while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
        if [[ "$line" =~ ^[[:space:]]*([A-Z0-9_]+)=(.*)$ ]]; then
          key="${BASH_REMATCH[1]}"
          val="${BASH_REMATCH[2]}"
          if [[ "$val" =~ ^\"(.*)\"$ ]]; then val="${BASH_REMATCH[1]}"
          elif [[ "$val" =~ ^\'(.*)\'$ ]]; then val="${BASH_REMATCH[1]}"
          fi
          case "$key" in
            SUB_ID|SUBSCRIPTION_ID) [[ -z "$SUBSCRIPTION_ID" && -n "$val" ]] && SUBSCRIPTION_ID="$val" ;;
            SUB_NAME|SUBSCRIPTION_NAME) [[ -z "$SUBSCRIPTION_NAME" && -n "$val" ]] && SUBSCRIPTION_NAME="$val" ;;
            RESOURCE_GROUP) [[ -z "$RESOURCE_GROUP" && -n "$val" ]] && RESOURCE_GROUP="$val" ;;
            CLUSTER_NAME|AKS_CLUSTER_NAME) [[ -z "$AKS_CLUSTER_NAME" && -n "$val" ]] && AKS_CLUSTER_NAME="$val" ;;
          esac
        fi
      done < "${dir}/config.env"
    fi

    # 2. stage3-outputs.json
    if [[ -f "${dir}/stage3-outputs.json" ]] && command -v jq >/dev/null 2>&1; then
      if [[ -z "$SUBSCRIPTION_ID" ]]; then
        SUBSCRIPTION_ID="$(jq -r '.subscriptionId // empty' "${dir}/stage3-outputs.json" 2>/dev/null || true)"
      fi
    fi

    # 3. stage2-outputs.json
    if [[ -f "${dir}/stage2-outputs.json" ]] && command -v jq >/dev/null 2>&1; then
      if [[ -z "$ADX_CLUSTER_NAME" ]]; then
        local adx_uri
        adx_uri="$(jq -r '.adxClusterUri.value // empty' "${dir}/stage2-outputs.json" 2>/dev/null || true)"
        if [[ -n "$adx_uri" ]]; then
          adx_uri="${adx_uri#https://}"
          ADX_CLUSTER_NAME="${adx_uri%%.*}"
        fi
      fi
    fi

    # 4. environment.yaml（仅提取 target.cluster、target.kubeconfig 与 observability/adx endpoint）
    if [[ -f "${dir}/environment.yaml" ]] && command -v python3 >/dev/null 2>&1; then
      local parsed
      parsed="$(python3 -B - "${dir}/environment.yaml" 2>/dev/null <<'PY' || true
import sys
try:
    import yaml
except Exception:
    sys.exit(0)
with open(sys.argv[1], "r", encoding="utf-8") as f:
    doc = yaml.safe_load(f) or {}
target = doc.get("target") or {}
cluster = target.get("cluster") or ""
kubeconfig = target.get("kubeconfig") or ""
adx_ep = ((doc.get("observability") or {}).get("adx") or {}).get("endpoint") or ""
if not adx_ep:
    adx_ep = ((((doc.get("platform") or {}).get("values") or {}).get("cetirun-observability") or {}).get("adx") or {}).get("endpoint") or ""
adx_name = ""
if adx_ep:
    host = adx_ep.replace("https://", "").replace("http://", "")
    adx_name = host.split(".")[0]
print(f"{cluster}|{adx_name}|{kubeconfig}")
PY
)"
      if [[ -n "$parsed" ]]; then
        local y_aks y_rest y_adx y_kc
        y_aks="${parsed%%|*}"
        y_rest="${parsed#*|}"
        y_adx="${y_rest%%|*}"
        y_kc="${y_rest#*|}"
        [[ -z "$AKS_CLUSTER_NAME" && -n "$y_aks" ]] && AKS_CLUSTER_NAME="$y_aks"
        [[ -z "$ADX_CLUSTER_NAME" && -n "$y_adx" ]] && ADX_CLUSTER_NAME="$y_adx"
        [[ -z "$KUBECONFIG_PATH" && -n "$y_kc" && -f "$y_kc" ]] && KUBECONFIG_PATH="$y_kc"
      fi
    fi

    # 5. 私有 kubeconfig 兜底路径
    if [[ -z "$KUBECONFIG_PATH" && -f "${dir}/kubeconfig" ]]; then
      KUBECONFIG_PATH="${dir}/kubeconfig"
    fi

    # 如果这一目录已经凑齐主要字段，直接结束扫描
    if [[ -n "$SUBSCRIPTION_ID" && -n "$RESOURCE_GROUP" && -n "$AKS_CLUSTER_NAME" && -n "$ADX_CLUSTER_NAME" && -n "$KUBECONFIG_PATH" ]]; then
      log "已从 ${dir} 自动发现资源参数"
      return 0
    fi
  done
}

# 通过 Azure CLI 只读补全缺失参数（绝不修改默认订阅）
discover_from_azure() {
  # 解析订阅 ID / 名称
  if [[ -z "$SUBSCRIPTION_ID" && -n "$SUBSCRIPTION_NAME" ]]; then
    SUBSCRIPTION_ID="$(az account show --subscription "$SUBSCRIPTION_NAME" --query id -o tsv 2>/dev/null || true)"
  elif [[ -n "$SUBSCRIPTION_ID" && -z "$SUBSCRIPTION_NAME" ]]; then
    SUBSCRIPTION_NAME="$(az account show --subscription "$SUBSCRIPTION_ID" --query name -o tsv 2>/dev/null || true)"
  elif [[ -z "$SUBSCRIPTION_ID" && -z "$SUBSCRIPTION_NAME" ]]; then
    SUBSCRIPTION_ID="$(az account show --query id -o tsv 2>/dev/null || true)"
    SUBSCRIPTION_NAME="$(az account show --query name -o tsv 2>/dev/null || true)"
  fi

  [[ -n "$SUBSCRIPTION_ID" ]] || return 0

  # 若已知 AKS 名称但缺资源组，按名称在订阅内查唯一匹配
  if [[ -z "$RESOURCE_GROUP" && -n "$AKS_CLUSTER_NAME" ]]; then
    local rgs
    rgs="$(az aks list --subscription "$SUBSCRIPTION_ID" --query "[?name=='${AKS_CLUSTER_NAME}'].resourceGroup" -o tsv 2>/dev/null || true)"
    if [[ -n "$rgs" && "$(printf '%s\n' "$rgs" | wc -l)" -eq 1 ]]; then
      RESOURCE_GROUP="$rgs"
    fi
  fi

  # 若已知订阅与资源组，自动补全 AKS / ADX 名称（唯一匹配时自动填充）
  if [[ -n "$RESOURCE_GROUP" ]]; then
    if [[ -z "$AKS_CLUSTER_NAME" ]]; then
      local aks_list
      aks_list="$(az aks list --subscription "$SUBSCRIPTION_ID" --resource-group "$RESOURCE_GROUP" --query '[].name' -o tsv 2>/dev/null || true)"
      if [[ -n "$aks_list" && "$(printf '%s\n' "$aks_list" | wc -l)" -eq 1 ]]; then
        AKS_CLUSTER_NAME="$aks_list"
        log "从资源组 ${RESOURCE_GROUP} 自动发现 AKS 集群: ${AKS_CLUSTER_NAME}"
      fi
    fi

    if [[ -z "$ADX_CLUSTER_NAME" ]]; then
      local adx_list
      adx_list="$(az rest --method GET \
        --uri "https://management.azure.com/subscriptions/${SUBSCRIPTION_ID}/resourceGroups/${RESOURCE_GROUP}/providers/Microsoft.Kusto/clusters?api-version=${ADX_API_VERSION}" \
        --query 'value[].name' -o tsv 2>/dev/null || true)"
      if [[ -n "$adx_list" && "$(printf '%s\n' "$adx_list" | wc -l)" -eq 1 ]]; then
        ADX_CLUSTER_NAME="$adx_list"
        log "从资源组 ${RESOURCE_GROUP} 自动发现 ADX 集群: ${ADX_CLUSTER_NAME}"
      fi
    fi
  fi
}

prompt_if_empty() {
  local var_name="$1"
  local prompt_label="$2"
  local current_val="${!var_name}"
  if [[ -n "$current_val" ]]; then
    return 0
  fi

  if [[ ! -t 0 ]]; then
    die "无法自动获取 ${var_name}（${prompt_label}），且当前为非交互终端。请在 ${CONFIG_FILE} 中配置后重试。"
  fi

  local input=""
  while [[ -z "$input" ]]; do
    read -r -p "请输入 ${prompt_label} (${var_name}): " input
  done
  printf -v "$var_name" '%s' "$input"
}

resolve_parameters() {
  local config_existed="false"
  local need_save="false"

  if [[ "$FORCE_DISCOVER" != "true" && -f "$CONFIG_FILE" ]]; then
    config_existed="true"
    load_config_file "$CONFIG_FILE"
    log "已从配置文件加载参数: ${CONFIG_FILE}"
  fi

  local before_sig="${SUBSCRIPTION_ID}|${SUBSCRIPTION_NAME}|${RESOURCE_GROUP}|${AKS_CLUSTER_NAME}|${ADX_CLUSTER_NAME}|${KUBECONFIG_PATH}|${WEBHOOK_BACKUP_FILE}"

  # 检查是否还有缺失字段，有则自动发现
  local need_aks="false" need_adx="false" need_webhook="false"
  [[ "$TARGET" == "all" || "$TARGET" == "aks" ]] && need_aks="true"
  [[ "$TARGET" == "all" || "$TARGET" == "adx" ]] && need_adx="true"
  [[ "$need_aks" == "true" && "$SKIP_WEBHOOK" != "true" ]] && need_webhook="true"

  if [[ "$FORCE_DISCOVER" == "true" ]] \
    || [[ -z "$SUBSCRIPTION_ID" || -z "$RESOURCE_GROUP" ]] \
    || [[ "$need_aks" == "true" && -z "$AKS_CLUSTER_NAME" ]] \
    || [[ "$need_adx" == "true" && -z "$ADX_CLUSTER_NAME" ]] \
    || [[ "$need_webhook" == "true" && -z "$KUBECONFIG_PATH" ]]; then
    if [[ "$FORCE_DISCOVER" == "true" ]]; then
      SUBSCRIPTION_ID=""
      SUBSCRIPTION_NAME=""
      RESOURCE_GROUP=""
      AKS_CLUSTER_NAME=""
      ADX_CLUSTER_NAME=""
      KUBECONFIG_PATH=""
      WEBHOOK_BACKUP_FILE=""
    fi
    log "正在尝试自动获取缺失的资源参数..."
    discover_from_private_dirs
    discover_from_azure
  fi

  # 若仍缺失，提示用户输入
  if [[ -z "$SUBSCRIPTION_ID" ]]; then
    prompt_if_empty SUBSCRIPTION_ID "Azure 订阅 ID（或订阅名称）"
    # 如果用户输入的是订阅名称，解析为订阅 ID
    local resolved_id resolved_name
    resolved_id="$(az account show --subscription "$SUBSCRIPTION_ID" --query id -o tsv 2>/dev/null || true)"
    resolved_name="$(az account show --subscription "$SUBSCRIPTION_ID" --query name -o tsv 2>/dev/null || true)"
    [[ -n "$resolved_id" ]] || die "无法在当前 az 登录会话中找到订阅: ${SUBSCRIPTION_ID}"
    SUBSCRIPTION_ID="$resolved_id"
    SUBSCRIPTION_NAME="$resolved_name"
  elif [[ -z "$SUBSCRIPTION_NAME" ]]; then
    SUBSCRIPTION_NAME="$(az account show --subscription "$SUBSCRIPTION_ID" --query name -o tsv 2>/dev/null || true)"
  fi

  prompt_if_empty RESOURCE_GROUP "Azure 资源组名称"

  # 拿到订阅和资源组后，如 AKS/ADX 仍缺，再尝试从该资源组自动查一次
  if [[ ( "$need_aks" == "true" && -z "$AKS_CLUSTER_NAME" ) || ( "$need_adx" == "true" && -z "$ADX_CLUSTER_NAME" ) ]]; then
    discover_from_azure
  fi

  if [[ "$need_aks" == "true" ]]; then
    prompt_if_empty AKS_CLUSTER_NAME "AKS 集群名称"
  fi
  if [[ "$need_adx" == "true" ]]; then
    prompt_if_empty ADX_CLUSTER_NAME "ADX (Kusto) 集群名称"
  fi
  if [[ "$need_webhook" == "true" ]]; then
    if [[ -z "$KUBECONFIG_PATH" ]]; then
      prompt_if_empty KUBECONFIG_PATH "私有 kubeconfig 文件路径（用于管理 ${CETIADMIN_WEBHOOK_NAME}，如无需处理请加 --skip-webhook）"
    fi
    if [[ -z "$WEBHOOK_BACKUP_FILE" ]]; then
      if [[ -n "$KUBECONFIG_PATH" ]]; then
        WEBHOOK_BACKUP_FILE="$(dirname "$KUBECONFIG_PATH")/${CETIADMIN_WEBHOOK_NAME}.backup.json"
      else
        WEBHOOK_BACKUP_FILE="${HOME}/.${CETIADMIN_WEBHOOK_NAME}.backup.json"
      fi
    fi
  fi

  local after_sig="${SUBSCRIPTION_ID}|${SUBSCRIPTION_NAME}|${RESOURCE_GROUP}|${AKS_CLUSTER_NAME}|${ADX_CLUSTER_NAME}|${KUBECONFIG_PATH}|${WEBHOOK_BACKUP_FILE}"
  if [[ "$config_existed" != "true" || "$FORCE_DISCOVER" == "true" || "$before_sig" != "$after_sig" ]]; then
    need_save="true"
  fi
  if [[ "$need_save" == "true" ]]; then
    save_config_file "$CONFIG_FILE"
  fi
}

# ==============================================================================
# ADX (Microsoft.Kusto/clusters) 状态查询与启停
# ==============================================================================
adx_api_base() {
  printf 'https://management.azure.com/subscriptions/%s/resourceGroups/%s/providers/Microsoft.Kusto/clusters/%s' \
    "$SUBSCRIPTION_ID" "$RESOURCE_GROUP" "$ADX_CLUSTER_NAME"
}

get_adx_status() {
  local raw state prov
  raw="$(az rest --method GET --uri "$(adx_api_base)?api-version=${ADX_API_VERSION}" \
    --query '[properties.state, properties.provisioningState]' -o tsv 2>/dev/null)" || return 1
  state="$(printf '%s\n' "$raw" | sed -n '1p')"
  prov="$(printf '%s\n' "$raw" | sed -n '2p')"
  printf '%s|%s' "${state:-Unknown}" "${prov:-Unknown}"
}

operate_adx() {
  local svc_start_epoch svc_end_epoch
  svc_start_epoch="$(date +%s)"

  log "------------------------------------------------------------"
  log "[ADX] 目标集群: ${ADX_CLUSTER_NAME} (RG: ${RESOURCE_GROUP})"

  local status state prov
  if ! status="$(get_adx_status)"; then
    ADX_RESULT="FAILED"
    ADX_INIT_STATE="QueryError"
    ADX_FINAL_STATE="QueryError"
    ADX_ELAPSED=$(( $(date +%s) - svc_start_epoch ))
    err "[ADX] 无法查询 ADX 集群状态，请确认集群名称、资源组与权限是否正确。"
    return 1
  fi
  state="${status%%|*}"
  prov="${status#*|}"
  ADX_INIT_STATE="${state}/${prov}"
  ADX_FINAL_STATE="${ADX_INIT_STATE}"
  log "[ADX] 当前状态: state=${state}, provisioningState=${prov}"

  if [[ "$ACTION" == "status" ]]; then
    ADX_RESULT="OK"
    ADX_ELAPSED=$(( $(date +%s) - svc_start_epoch ))
    return 0
  fi

  local desired_state api_action transition_state
  if [[ "$ACTION" == "start" ]]; then
    desired_state="Running"
    api_action="start"
    transition_state="Starting"
  else
    desired_state="Stopped"
    api_action="stop"
    transition_state="Stopping"
  fi

  # 1. 已处于目标状态 -> 跳过
  if [[ "$state" == "$desired_state" && "$prov" == "Succeeded" ]]; then
    log "[ADX] 集群 ${ADX_CLUSTER_NAME} 已经处于 ${desired_state} 状态 (provisioningState=${prov})，跳过 ${ACTION} 操作。"
    ADX_RESULT="SKIPPED"
    ADX_FINAL_STATE="${state}/${prov}"
    ADX_ELAPSED=$(( $(date +%s) - svc_start_epoch ))
    return 0
  fi

  # 2. 触发启动/停止（若已在对应过渡态则不重复触发，直接进入轮询）
  if [[ "$state" == "$transition_state" ]]; then
    log "[ADX] 集群当前已处于 ${transition_state}，直接进入轮询等待..."
  else
    log "[ADX] 正在发送 ${api_action} 请求..."
    if ! az rest --method POST --uri "$(adx_api_base)/${api_action}?api-version=${ADX_API_VERSION}" --output none; then
      ADX_RESULT="FAILED"
      ADX_ELAPSED=$(( $(date +%s) - svc_start_epoch ))
      err "[ADX] 发送 ${api_action} 请求失败。"
      return 1
    fi
  fi

  # 3. 定时轮询直到完成或达到重试/超时上限
  local attempt=0 elapsed=0
  while (( attempt < MAX_RETRIES )); do
    attempt=$((attempt + 1))
    elapsed=$(( $(date +%s) - svc_start_epoch ))
    if (( elapsed >= TIMEOUT_SECONDS )); then
      ADX_RESULT="TIMEOUT"
      ADX_ELAPSED="$elapsed"
      err "[ADX] 等待 ${ACTION} 超时（已耗时 ${elapsed}s >= 上限 ${TIMEOUT_SECONDS}s），当前状态: ${ADX_FINAL_STATE}"
      return 1
    fi

    sleep "$POLL_INTERVAL"
    elapsed=$(( $(date +%s) - svc_start_epoch ))

    if status="$(get_adx_status)"; then
      state="${status%%|*}"
      prov="${status#*|}"
      ADX_FINAL_STATE="${state}/${prov}"
    else
      warn "[ADX] 轮询第 ${attempt}/${MAX_RETRIES} 次查询状态暂时失败，继续重试..."
      continue
    fi

    log "[ADX] 轮询第 ${attempt}/${MAX_RETRIES} 次 (已耗时 ${elapsed}s/${TIMEOUT_SECONDS}s): state=${state}, provisioningState=${prov}"

    if [[ "$state" == "$desired_state" && "$prov" == "Succeeded" ]]; then
      svc_end_epoch="$(date +%s)"
      ADX_ELAPSED=$((svc_end_epoch - svc_start_epoch))
      ADX_RESULT="SUCCESS"
      log "[ADX] ${ACTION} 完成！最终状态: ${ADX_FINAL_STATE}，耗时: $(format_duration "$ADX_ELAPSED")"
      return 0
    fi

    if [[ "$prov" == "Failed" ]]; then
      svc_end_epoch="$(date +%s)"
      ADX_ELAPSED=$((svc_end_epoch - svc_start_epoch))
      ADX_RESULT="FAILED"
      err "[ADX] ${ACTION} 失败！当前状态: ${ADX_FINAL_STATE}"
      return 1
    fi
  done

  ADX_ELAPSED=$(( $(date +%s) - svc_start_epoch ))
  ADX_RESULT="TIMEOUT"
  err "[ADX] 达到最大轮询次数 (${MAX_RETRIES})，未完成 ${ACTION}，当前状态: ${ADX_FINAL_STATE}"
  return 1
}

# ==============================================================================
# CetiAdmin ValidatingWebhookConfiguration 停机前备份移除 / 开机后自动恢复
# 仅处理 ValidatingWebhookConfiguration/cetirun-cetiadmin-admission（不触碰 MutatingWebhook）
# ==============================================================================
verify_kubeconfig_matches_cluster() {
  require_cmd kubectl
  [[ -n "$KUBECONFIG_PATH" && -f "$KUBECONFIG_PATH" ]] \
    || { err "[Webhook] 私有 kubeconfig 不存在: ${KUBECONFIG_PATH:-<空>}"; return 1; }

  local kc_cluster
  kc_cluster="$(KUBECONFIG="$KUBECONFIG_PATH" kubectl config view --minify -o jsonpath='{.contexts[0].context.cluster}' 2>/dev/null || true)"
  if [[ -z "$kc_cluster" ]]; then
    err "[Webhook] 无法从 ${KUBECONFIG_PATH} 读取当前 context 的 cluster 名称。"
    return 1
  fi
  if [[ "$kc_cluster" != "$AKS_CLUSTER_NAME" && "$kc_cluster" != *"${AKS_CLUSTER_NAME}"* ]]; then
    err "[Webhook] 私有 kubeconfig 指向的集群 (${kc_cluster}) 与目标 AKS (${AKS_CLUSTER_NAME}) 不一致，已中止 Webhook 操作以防误删。"
    return 1
  fi
  return 0
}

check_cetiadmin_webhook_status() {
  if ! verify_kubeconfig_matches_cluster; then
    WEBHOOK_STATUS="CHECK_ERROR"
    return 0
  fi
  local backup_note="无本地备份"
  [[ -n "$WEBHOOK_BACKUP_FILE" && -f "$WEBHOOK_BACKUP_FILE" ]] && backup_note="存在备份: ${WEBHOOK_BACKUP_FILE}"

  if KUBECONFIG="$KUBECONFIG_PATH" kubectl get validatingwebhookconfiguration "$CETIADMIN_WEBHOOK_NAME" >/dev/null 2>&1; then
    WEBHOOK_STATUS="PRESENT (${backup_note})"
    log "[Webhook] ${CETIADMIN_WEBHOOK_NAME} 状态: PRESENT (${backup_note})"
  else
    WEBHOOK_STATUS="MISSING (${backup_note})"
    warn "[Webhook] ${CETIADMIN_WEBHOOK_NAME} 状态: MISSING (${backup_note})"
  fi
}

backup_and_remove_cetiadmin_webhook() {
  require_cmd jq
  verify_kubeconfig_matches_cluster || return 1

  if ! KUBECONFIG="$KUBECONFIG_PATH" kubectl get validatingwebhookconfiguration "$CETIADMIN_WEBHOOK_NAME" >/dev/null 2>&1; then
    log "[Webhook] 集群中未找到 ${CETIADMIN_WEBHOOK_NAME}，无需移除（保留已有本地备份）。"
    WEBHOOK_STATUS="ALREADY_ABSENT"
    return 0
  fi

  local backup_dir tmp_backup
  backup_dir="$(dirname "$WEBHOOK_BACKUP_FILE")"
  mkdir -p -m 700 "$backup_dir"
  tmp_backup="${WEBHOOK_BACKUP_FILE}.tmp.$$"

  log "[Webhook] 正在备份 ${CETIADMIN_WEBHOOK_NAME} 到 ${WEBHOOK_BACKUP_FILE}..."
  if ! KUBECONFIG="$KUBECONFIG_PATH" kubectl get validatingwebhookconfiguration "$CETIADMIN_WEBHOOK_NAME" -o json \
    | jq 'del(.metadata.uid, .metadata.resourceVersion, .metadata.generation, .metadata.creationTimestamp, .metadata.managedFields)' \
    > "$tmp_backup"; then
    rm -f "$tmp_backup"
    err "[Webhook] 导出 ${CETIADMIN_WEBHOOK_NAME} 备份失败，已中止停机。"
    WEBHOOK_STATUS="BACKUP_FAILED"
    return 1
  fi

  local backed_name
  backed_name="$(jq -r '.metadata.name // empty' "$tmp_backup" 2>/dev/null || true)"
  if [[ "$backed_name" != "$CETIADMIN_WEBHOOK_NAME" ]]; then
    rm -f "$tmp_backup"
    err "[Webhook] 备份内容校验失败（name=${backed_name:-<empty>}），已中止删除与停机。"
    WEBHOOK_STATUS="BACKUP_INVALID"
    return 1
  fi

  mv "$tmp_backup" "$WEBHOOK_BACKUP_FILE"
  chmod 600 "$WEBHOOK_BACKUP_FILE"

  log "[Webhook] 备份校验通过，正在临时移除 ValidatingWebhookConfiguration/${CETIADMIN_WEBHOOK_NAME} 以允许 AKS 停机..."
  if ! KUBECONFIG="$KUBECONFIG_PATH" kubectl delete validatingwebhookconfiguration "$CETIADMIN_WEBHOOK_NAME" >/dev/null; then
    err "[Webhook] 删除 ${CETIADMIN_WEBHOOK_NAME} 失败。"
    WEBHOOK_STATUS="DELETE_FAILED"
    return 1
  fi

  WEBHOOK_STATUS="BACKED_UP_AND_REMOVED"
  log "[Webhook] 已完成备份并移除 ${CETIADMIN_WEBHOOK_NAME}。"
  return 0
}

wait_for_admission_ready() {
  local wait_limit=180
  (( TIMEOUT_SECONDS < wait_limit )) && wait_limit="$TIMEOUT_SECONDS"
  local start_ep elapsed ready_replicas
  start_ep="$(date +%s)"

  log "[Webhook] 等待 ${ADMISSION_NAMESPACE}/${ADMISSION_DEPLOY_NAME} 至少 1 个副本就绪（上限 ${wait_limit}s）..."
  while true; do
    ready_replicas="$(KUBECONFIG="$KUBECONFIG_PATH" kubectl -n "$ADMISSION_NAMESPACE" get deploy "$ADMISSION_DEPLOY_NAME" \
      -o jsonpath='{.status.readyReplicas}' 2>/dev/null || true)"
    if [[ "$ready_replicas" =~ ^[1-9][0-9]*$ ]]; then
      log "[Webhook] ${ADMISSION_DEPLOY_NAME} 已就绪 (readyReplicas=${ready_replicas})。"
      return 0
    fi
    elapsed=$(( $(date +%s) - start_ep ))
    if (( elapsed >= wait_limit )); then
      warn "[Webhook] 等待 ${ADMISSION_DEPLOY_NAME} 就绪超时 (${elapsed}s)，将继续尝试恢复 Webhook；在 admission Pod 完全就绪前受保护资源写入可能短暂被拒。"
      return 0
    fi
    log "[Webhook] ${ADMISSION_DEPLOY_NAME} 尚未就绪 (readyReplicas=${ready_replicas:-0}, 已等待 ${elapsed}s/${wait_limit}s)..."
    sleep "$POLL_INTERVAL"
  done
}

restore_cetiadmin_webhook() {
  verify_kubeconfig_matches_cluster || { WEBHOOK_STATUS="RESTORE_FAILED"; return 1; }

  # AKS 刚进入 Running 时 API Server 可能还需要几秒完成连接就绪，做短暂重试
  local api_ok="false" i
  for i in $(seq 1 12); do
    if KUBECONFIG="$KUBECONFIG_PATH" kubectl get --raw=/readyz >/dev/null 2>&1; then
      api_ok="true"
      break
    fi
    sleep 5
  done
  if [[ "$api_ok" != "true" ]]; then
    err "[Webhook] AKS 启动后 Kubernetes API Server 暂不可达，无法检查/恢复 ${CETIADMIN_WEBHOOK_NAME}。"
    WEBHOOK_STATUS="API_UNREACHABLE"
    return 1
  fi

  if KUBECONFIG="$KUBECONFIG_PATH" kubectl get validatingwebhookconfiguration "$CETIADMIN_WEBHOOK_NAME" >/dev/null 2>&1; then
    log "[Webhook] ${CETIADMIN_WEBHOOK_NAME} 已存在，无需恢复。"
    WEBHOOK_STATUS="PRESENT"
    return 0
  fi

  if [[ -z "$WEBHOOK_BACKUP_FILE" || ! -f "$WEBHOOK_BACKUP_FILE" ]]; then
    err "[Webhook] 集群中缺少 ${CETIADMIN_WEBHOOK_NAME}，且未找到本地备份文件 (${WEBHOOK_BACKUP_FILE:-<未配置>})！请运行 make deploy 恢复 CetiAdmin 准入保护。"
    WEBHOOK_STATUS="MISSING_NO_BACKUP"
    return 1
  fi

  wait_for_admission_ready

  log "[Webhook] 正在从 ${WEBHOOK_BACKUP_FILE} 恢复 ValidatingWebhookConfiguration/${CETIADMIN_WEBHOOK_NAME}（kubectl create -f）..."
  if ! KUBECONFIG="$KUBECONFIG_PATH" kubectl create -f "$WEBHOOK_BACKUP_FILE" >/dev/null; then
    err "[Webhook] 恢复 ${CETIADMIN_WEBHOOK_NAME} 失败！请手工执行: KUBECONFIG=${KUBECONFIG_PATH} kubectl create -f ${WEBHOOK_BACKUP_FILE}"
    WEBHOOK_STATUS="RESTORE_FAILED"
    return 1
  fi

  if KUBECONFIG="$KUBECONFIG_PATH" kubectl get validatingwebhookconfiguration "$CETIADMIN_WEBHOOK_NAME" >/dev/null 2>&1; then
    log "[Webhook] ${CETIADMIN_WEBHOOK_NAME} 已成功恢复并校验存在。"
    WEBHOOK_STATUS="RESTORED"
    return 0
  fi

  err "[Webhook] 恢复后校验 ${CETIADMIN_WEBHOOK_NAME} 失败。"
  WEBHOOK_STATUS="VERIFY_FAILED"
  return 1
}

# ==============================================================================
# AKS 状态查询与启停
# ==============================================================================
get_aks_status() {
  local raw power prov
  raw="$(az aks show --subscription "$SUBSCRIPTION_ID" --resource-group "$RESOURCE_GROUP" --name "$AKS_CLUSTER_NAME" \
    --query '[powerState.code, provisioningState]' -o tsv 2>/dev/null)" || return 1
  power="$(printf '%s\n' "$raw" | sed -n '1p')"
  prov="$(printf '%s\n' "$raw" | sed -n '2p')"
  printf '%s|%s' "${power:-Unknown}" "${prov:-Unknown}"
}

operate_aks() {
  local svc_start_epoch svc_end_epoch
  svc_start_epoch="$(date +%s)"

  log "------------------------------------------------------------"
  log "[AKS] 目标集群: ${AKS_CLUSTER_NAME} (RG: ${RESOURCE_GROUP})"

  local status power prov
  if ! status="$(get_aks_status)"; then
    AKS_RESULT="FAILED"
    AKS_INIT_STATE="QueryError"
    AKS_FINAL_STATE="QueryError"
    AKS_ELAPSED=$(( $(date +%s) - svc_start_epoch ))
    err "[AKS] 无法查询 AKS 集群状态，请确认集群名称、资源组与权限是否正确。"
    return 1
  fi
  power="${status%%|*}"
  prov="${status#*|}"
  AKS_INIT_STATE="${power}/${prov}"
  AKS_FINAL_STATE="${AKS_INIT_STATE}"
  log "[AKS] 当前状态: powerState=${power}, provisioningState=${prov}"

  if [[ "$ACTION" == "status" ]]; then
    if [[ "$power" == "Running" && "$SKIP_WEBHOOK" != "true" ]]; then
      check_cetiadmin_webhook_status
    elif [[ "$SKIP_WEBHOOK" == "true" ]]; then
      WEBHOOK_STATUS="SKIPPED"
    else
      WEBHOOK_STATUS="CLUSTER_NOT_RUNNING"
    fi
    AKS_RESULT="OK"
    AKS_ELAPSED=$(( $(date +%s) - svc_start_epoch ))
    return 0
  fi

  local desired_power transition_prov
  if [[ "$ACTION" == "start" ]]; then
    desired_power="Running"
    transition_prov="Starting"
  else
    desired_power="Stopped"
    transition_prov="Stopping"
  fi

  # 1. 已处于目标状态 -> 跳过（start 时若 webhook 缺失且有备份，仍尝试补恢复）
  if [[ "$power" == "$desired_power" && "$prov" == "Succeeded" ]]; then
    log "[AKS] 集群 ${AKS_CLUSTER_NAME} 已经处于 ${desired_power} 状态 (provisioningState=${prov})，跳过 ${ACTION} 操作。"
    AKS_RESULT="SKIPPED"
    AKS_FINAL_STATE="${power}/${prov}"
    if [[ "$ACTION" == "start" && "$SKIP_WEBHOOK" != "true" ]]; then
      if ! restore_cetiadmin_webhook; then
        AKS_RESULT="FAILED"
        AKS_ELAPSED=$(( $(date +%s) - svc_start_epoch ))
        return 1
      fi
    elif [[ "$SKIP_WEBHOOK" == "true" ]]; then
      WEBHOOK_STATUS="SKIPPED"
    fi
    AKS_ELAPSED=$(( $(date +%s) - svc_start_epoch ))
    return 0
  fi

  # 2. 触发启动/停止（使用 --no-wait，由本脚本统一轮询与超时控制）
  if [[ "$prov" == "$transition_prov" ]]; then
    log "[AKS] 集群当前已处于 ${transition_prov}，直接进入轮询等待..."
  else
    # 停机前先备份并移除会阻塞 az aks stop 的 cetirun-cetiadmin-admission ValidatingWebhookConfiguration
    if [[ "$ACTION" == "stop" ]]; then
      if [[ "$SKIP_WEBHOOK" == "true" ]]; then
        WEBHOOK_STATUS="SKIPPED"
      else
        if ! backup_and_remove_cetiadmin_webhook; then
          AKS_RESULT="FAILED"
          AKS_ELAPSED=$(( $(date +%s) - svc_start_epoch ))
          return 1
        fi
      fi
    fi

    log "[AKS] 正在发送 az aks ${ACTION} --no-wait 请求..."
    if ! az aks "$ACTION" --subscription "$SUBSCRIPTION_ID" --resource-group "$RESOURCE_GROUP" --name "$AKS_CLUSTER_NAME" --no-wait --output none; then
      AKS_RESULT="FAILED"
      AKS_ELAPSED=$(( $(date +%s) - svc_start_epoch ))
      err "[AKS] 发送 az aks ${ACTION} 请求失败。"
      if [[ "$ACTION" == "stop" && "$WEBHOOK_STATUS" == "BACKED_UP_AND_REMOVED" ]]; then
        warn "[AKS] 注意: ${CETIADMIN_WEBHOOK_NAME} 已备份到 ${WEBHOOK_BACKUP_FILE} 并已移除；如放弃停机，请执行: KUBECONFIG=${KUBECONFIG_PATH} kubectl create -f ${WEBHOOK_BACKUP_FILE}"
      fi
      return 1
    fi
  fi

  # 3. 定时轮询直到完成或达到重试/超时上限
  local attempt=0 elapsed=0
  while (( attempt < MAX_RETRIES )); do
    attempt=$((attempt + 1))
    elapsed=$(( $(date +%s) - svc_start_epoch ))
    if (( elapsed >= TIMEOUT_SECONDS )); then
      AKS_RESULT="TIMEOUT"
      AKS_ELAPSED="$elapsed"
      err "[AKS] 等待 ${ACTION} 超时（已耗时 ${elapsed}s >= 上限 ${TIMEOUT_SECONDS}s），当前状态: ${AKS_FINAL_STATE}"
      return 1
    fi

    sleep "$POLL_INTERVAL"
    elapsed=$(( $(date +%s) - svc_start_epoch ))

    if status="$(get_aks_status)"; then
      power="${status%%|*}"
      prov="${status#*|}"
      AKS_FINAL_STATE="${power}/${prov}"
    else
      warn "[AKS] 轮询第 ${attempt}/${MAX_RETRIES} 次查询状态暂时失败，继续重试..."
      continue
    fi

    log "[AKS] 轮询第 ${attempt}/${MAX_RETRIES} 次 (已耗时 ${elapsed}s/${TIMEOUT_SECONDS}s): powerState=${power}, provisioningState=${prov}"

    if [[ "$power" == "$desired_power" && "$prov" == "Succeeded" ]]; then
      if [[ "$ACTION" == "start" ]]; then
        if [[ "$SKIP_WEBHOOK" == "true" ]]; then
          WEBHOOK_STATUS="SKIPPED"
        else
          if ! restore_cetiadmin_webhook; then
            svc_end_epoch="$(date +%s)"
            AKS_ELAPSED=$((svc_end_epoch - svc_start_epoch))
            AKS_RESULT="FAILED"
            return 1
          fi
        fi
      fi
      svc_end_epoch="$(date +%s)"
      AKS_ELAPSED=$((svc_end_epoch - svc_start_epoch))
      AKS_RESULT="SUCCESS"
      log "[AKS] ${ACTION} 完成！最终状态: ${AKS_FINAL_STATE}，耗时: $(format_duration "$AKS_ELAPSED")"
      return 0
    fi

    if [[ "$prov" == "Failed" ]]; then
      svc_end_epoch="$(date +%s)"
      AKS_ELAPSED=$((svc_end_epoch - svc_start_epoch))
      AKS_RESULT="FAILED"
      err "[AKS] ${ACTION} 失败！当前状态: ${AKS_FINAL_STATE}"
      return 1
    fi
  done

  AKS_ELAPSED=$(( $(date +%s) - svc_start_epoch ))
  AKS_RESULT="TIMEOUT"
  err "[AKS] 达到最大轮询次数 (${MAX_RETRIES})，未完成 ${ACTION}，当前状态: ${AKS_FINAL_STATE}"
  return 1
}

main() {
  parse_args "$@"
  require_cmd az

  # 验证已登录 Azure CLI
  az account show --query id -o tsv >/dev/null 2>&1 || die "Azure CLI 未登录，请先运行 az login。"

  local total_start_ts total_start_epoch total_end_ts total_end_epoch total_elapsed
  total_start_ts="$(now_ts)"
  total_start_epoch="$(date +%s)"

  resolve_parameters

  echo "============================================================"
  echo "CetiRun AKS & ADX 启停控制"
  echo "============================================================"
  echo "开始时间:     ${total_start_ts}"
  echo "执行动作:     ${ACTION}"
  echo "目标范围:     ${TARGET}"
  echo "配置文件:     ${CONFIG_FILE}"
  echo "订阅:         ${SUBSCRIPTION_NAME:-<unknown>} (${SUBSCRIPTION_ID})"
  echo "资源组:       ${RESOURCE_GROUP}"
  echo "AKS 集群:     ${AKS_CLUSTER_NAME:-<未配置>}"
  echo "ADX 集群:     ${ADX_CLUSTER_NAME:-<未配置>}"
  if [[ "$TARGET" == "all" || "$TARGET" == "aks" ]]; then
    if [[ "$SKIP_WEBHOOK" == "true" ]]; then
      echo "Webhook 管理: 已跳过 (--skip-webhook)"
    else
      echo "Kubeconfig:   ${KUBECONFIG_PATH:-<未配置>}"
      echo "Webhook 备份: ${WEBHOOK_BACKUP_FILE:-<未配置>}"
    fi
  fi
  echo "轮询策略:     间隔 ${POLL_INTERVAL}s / 最大重试 ${MAX_RETRIES} 次 / 超时上限 ${TIMEOUT_SECONDS}s"
  echo "============================================================"

  local exit_code=0
  if [[ "$ACTION" == "stop" ]]; then
    # 停止顺序: 先 AKS，再 ADX
    if [[ "$TARGET" == "all" || "$TARGET" == "aks" ]]; then
      operate_aks || exit_code=1
    fi
    if [[ "$TARGET" == "all" || "$TARGET" == "adx" ]]; then
      operate_adx || exit_code=1
    fi
  else
    # 启动/查询顺序: 先 ADX，再 AKS（确保 ADX DNS 就绪供 AKS 内 ingestor 解析）
    if [[ "$TARGET" == "all" || "$TARGET" == "adx" ]]; then
      operate_adx || exit_code=1
    fi
    if [[ "$TARGET" == "all" || "$TARGET" == "aks" ]]; then
      operate_aks || exit_code=1
    fi
  fi

  total_end_ts="$(now_ts)"
  total_end_epoch="$(date +%s)"
  total_elapsed=$((total_end_epoch - total_start_epoch))

  echo "============================================================"
  echo "执行汇总 (${ACTION})"
  echo "------------------------------------------------------------"
  echo "开始时间:     ${total_start_ts}"
  echo "结束时间:     ${total_end_ts}"
  echo "总计耗时:     $(format_duration "$total_elapsed")"
  if [[ "$TARGET" == "all" || "$TARGET" == "adx" ]]; then
    printf 'ADX (%s): 结果=%s | 状态: %s -> %s | 耗时: %s\n' \
      "$ADX_CLUSTER_NAME" "$ADX_RESULT" "$ADX_INIT_STATE" "$ADX_FINAL_STATE" "$(format_duration "$ADX_ELAPSED")"
  fi
  if [[ "$TARGET" == "all" || "$TARGET" == "aks" ]]; then
    printf 'AKS (%s): 结果=%s | 状态: %s -> %s | 耗时: %s\n' \
      "$AKS_CLUSTER_NAME" "$AKS_RESULT" "$AKS_INIT_STATE" "$AKS_FINAL_STATE" "$(format_duration "$AKS_ELAPSED")"
    printf 'Webhook (%s): %s\n' "$CETIADMIN_WEBHOOK_NAME" "$WEBHOOK_STATUS"
  fi
  echo "============================================================"

  exit "$exit_code"
}

main "$@"
