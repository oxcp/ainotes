#!/usr/bin/env bash
# Offline tests: every Azure call uses a strict local stub.
set -Eeuo pipefail

source_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
tmp="$(mktemp -d)"
trap 'find "$tmp" -type f -delete; find "$tmp" -depth -type d -empty -delete' EXIT
trap 'printf "FAIL: %s (line %s)\n" "${scenario:-setup}" "$LINENO" >&2; cat "$tmp/output" >&2' ERR
mkdir "$tmp/bin"
export TEST_DIR="$tmp"
export PATH="$tmp/bin:$PATH"
unset RESOURCE_GROUP SUBSCRIPTION_ID DEPLOYMENT_SN AKS_NAME DEPLOYMENT_NAME PURGE_FOUNDRY

# ── Strict Azure stub and isolated inventory ────────────────────────────────
cat >"$tmp/bin/az" <<'STUB'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\n' "$*" >>"$TEST_DIR/calls"

value() {
  local flag="$1"
  shift
  while (($#)); do
    if [[ "$1" == "$flag" ]]; then
      printf '%s' "$2"
      return
    fi
    shift
  done
  return 1
}

mutate() {
  jq "$@" "$TEST_DIR/state" >"$TEST_DIR/next"
  mv "$TEST_DIR/next" "$TEST_DIR/state"
}

if [[ "$1 $2" == 'account show' ]]; then
  echo '{"id":"11111111-1111-1111-1111-111111111111"}'
  exit
fi
[[ "$(value --subscription "$@")" == 11111111-1111-1111-1111-111111111111 ]]
case "$1 $2 ${3:-}" in
  'group list '*)
    jq '.groups | map({name:., tags:{deploymentSN:"fixture"}})' "$TEST_DIR/state"
    ;;
  'aks list '*)
    [[ "$(value --resource-group "$@")" == rg-agenthost-workshop ]]
    jq '.clusters' "$TEST_DIR/state"
    ;;
  'deployment sub list')
    jq '.deployments | map({name:.})' "$TEST_DIR/state"
    ;;
  'group exists '*)
    [[ "$MODE" != exists-error ]] || exit 42
    jq -r --arg name "$(value --name "$@")" '.groups | index($name)!=null' "$TEST_DIR/state"
    ;;
  'aks delete '*)
    [[ "$(value --name "$@")" == aks-agenthost-fixture ]]
    [[ "$(value --resource-group "$@")" == rg-agenthost-workshop ]]
    [[ "$*" == *--yes* && "$*" != *--no-wait* ]]
    [[ "$MODE" != aks-error ]] || exit 43
    mutate '.clusters=[]'
    if [[ "$MODE" == auto-node ]]; then
      mutate '.groups-= ["custom-node-rg"]'
    fi
    ;;
  'group delete '*)
    name="$(value --name "$@")"
    [[ "$name" == custom-node-rg ||
       "$name" == rg-agenthost-workshop-aks-node-fixture ||
       "$name" == rg-agenthost-workshop ]]
    [[ "$*" == *--yes* && "$*" != *--no-wait* ]]
    jq -e '.clusters==[]' "$TEST_DIR/state" >/dev/null
    if [[ "$name" == rg-agenthost-workshop ]]; then
      jq -e 'all(.groups[]; .!="custom-node-rg" and .!="rg-agenthost-workshop-aks-node-fixture")' \
        "$TEST_DIR/state" >/dev/null
    fi
    if [[ "$MODE" == main-pending && "$name" == rg-agenthost-workshop ]]; then
      exit 0
    fi
    if [[ "$MODE" != node-pending || "$name" == rg-agenthost-workshop ]]; then
      mutate --arg name "$name" '.groups-=[$name]'
    fi
    ;;
  'cognitiveservices account list-deleted')
    jq '.deleted_accounts' "$TEST_DIR/state"
    ;;
  'cognitiveservices account purge')
    acct_name="$(value --name "$@")"
    [[ "$(value --resource-group "$@")" == rg-agenthost-workshop ]]
    [[ "$(value --location "$@")" == westus3 ]]
    [[ "$acct_name" == foundry-agenthost-fixture || "$acct_name" == foundry-aks-fixture ]]
    jq -e '.groups==["unrelated-group"]' "$TEST_DIR/state" >/dev/null
    mutate --arg name "$acct_name" '.deleted_accounts |= map(select(.name != $name))'
    ;;
  'deployment sub delete')
    [[ "$(value --name "$@")" == main-fixture ]]
    jq -e '.groups==["unrelated-group"]' "$TEST_DIR/state" >/dev/null
    [[ "$MODE" != deployment-error ]] || exit 44
    if [[ "$MODE" != deployment-pending ]]; then
      mutate '.deployments-= ["main-fixture"]'
    fi
    ;;
  *)
    echo "Unexpected Azure call: $*" >&2
    exit 99
    ;;
esac
STUB
chmod +x "$tmp/bin/az"

setup() {
  export MODE=""
  unset DEPLOYMENT_SN
  : >"$tmp/calls"
  cat >"$tmp/state" <<'JSON'
{
  "groups": ["rg-agenthost-workshop", "custom-node-rg", "unrelated-group"],
  "clusters": [{"name":"aks-agenthost-fixture", "nodeResourceGroup":"custom-node-rg"}],
  "deployments": ["main-fixture", "unrelated-deployment"],
  "deleted_accounts": [
    {"name":"foundry-agenthost-fixture", "location":"westus3"},
    {"name":"foundry-aks-fixture", "location":"westus3"},
    {"name":"foundry-agenthost-other", "location":"westus3"}
  ]
}
JSON
}

change_state() {
  jq "$@" "$tmp/state" >"$tmp/next"
  mv "$tmp/next" "$tmp/state"
}

run() {
  bash "$source_root/cleanup.sh" "$@" >"$tmp/output" 2>&1 <<<"${CONFIRM:-}"
}

no_delete() {
  ! grep -Eq '^aks delete |^group delete |^deployment sub delete ' "$tmp/calls"
}

# ── Preview and confirmation never mutate resources ────────────────────────
scenario=preview
setup
run
no_delete
grep -q 'custom-node-rg' "$tmp/output"

scenario=confirmation
setup
if run --execute; then
  exit 1
fi
no_delete

# ── Ignore only outer whitespace; keep the confirmation phrase exact ────────
for confirmation in \
  ' delete rg-agenthost-workshop ' \
  $'\tdelete rg-agenthost-workshop\t' \
  $'delete rg-agenthost-workshop\r'; do
  scenario=confirmation-outer-whitespace
  setup
  CONFIRM="$confirmation" run --execute
  jq -e '.groups==["unrelated-group"] and .deployments==["unrelated-deployment"]' "$tmp/state" >/dev/null
done

for confirmation in \
  'delete other-group' \
  'delete rg-agenthost-workshop extra' \
  'delete  rg-agenthost-workshop' \
  $' \t\r '; do
  scenario=confirmation-invalid
  setup
  if CONFIRM="$confirmation" run --execute; then
    exit 1
  fi
  no_delete
done

# ── Ordered cleanup preserves unrelated subscription deployments ────────────
scenario=ordered-cleanup
setup
CONFIRM='delete rg-agenthost-workshop' run --execute
jq -e '.groups==["unrelated-group"] and .deployments==["unrelated-deployment"]' "$tmp/state" >/dev/null

scenario=aks-removes-node-group
setup
MODE=auto-node CONFIRM='delete rg-agenthost-workshop' run --execute
! grep -q '^group delete --name custom-node-rg ' "$tmp/calls"

scenario=orphan-node-group
setup
change_state '.clusters=[] | .groups[1]="rg-agenthost-workshop-aks-node-fixture"'
CONFIRM='delete rg-agenthost-workshop' run --execute
! grep -q '^aks delete ' "$tmp/calls"

scenario=no-aks-or-node-group
setup
change_state '.clusters=[] | .groups-= ["custom-node-rg"]'
CONFIRM='delete rg-agenthost-workshop' run --execute

scenario=subscription-deployment-already-absent
setup
change_state '.deployments=["unrelated-deployment"]'
CONFIRM='delete rg-agenthost-workshop' run --execute
! grep -q '^deployment sub delete ' "$tmp/calls"

# ── Failed deletion or verification must stop later steps ───────────────────
for mode in aks-error exists-error node-pending; do
  scenario="$mode"
  setup
  if MODE="$mode" CONFIRM='delete rg-agenthost-workshop' run --execute; then
    exit 1
  fi
  ! grep -q '^group delete --name rg-agenthost-workshop ' "$tmp/calls"
  ! grep -q '^deployment sub delete ' "$tmp/calls"
done

scenario=main-group-deletion-verification
setup
if MODE=main-pending CONFIRM='delete rg-agenthost-workshop' run --execute; then
  exit 1
fi
! grep -q '^deployment sub delete ' "$tmp/calls"

scenario=node-group-cannot-be-main-group
setup
change_state '.clusters[0].nodeResourceGroup="RG-AGENTHOST-WORKSHOP"'
if CONFIRM='delete rg-agenthost-workshop' run --execute; then
  exit 1
fi
no_delete

scenario=tag-mismatch
setup
if DEPLOYMENT_SN=wrong CONFIRM='delete rg-agenthost-workshop' run --execute; then
  exit 1
fi
no_delete

scenario=subscription-deletion-verification
setup
if MODE=deployment-pending CONFIRM='delete rg-agenthost-workshop' run --execute; then
  exit 1
fi
grep -q 'Subscription deployment record still exists' "$tmp/output"

scenario=retry-after-main-group-deletion
setup
if MODE=deployment-error CONFIRM='delete rg-agenthost-workshop' run --execute; then
  exit 1
fi
DEPLOYMENT_SN=fixture CONFIRM='delete rg-agenthost-workshop' run --execute
jq -e '.groups==["unrelated-group"] and .deployments==["unrelated-deployment"]' "$tmp/state" >/dev/null

scenario=absent-group-requires-explicit-suffix
setup
change_state '.groups=["unrelated-group"] | .clusters=[]'
if CONFIRM='delete rg-agenthost-workshop' run --execute; then
  exit 1
fi
no_delete

# ── Foundry account purge flag and interactive confirmation ─────────────────
scenario=purge-flag-yes-purges-only-workshop-accounts
setup
CONFIRM='delete rg-agenthost-workshop' run --execute --purge-foundry yes
jq -e '[.deleted_accounts[].name] == ["foundry-agenthost-other"]' "$tmp/state" >/dev/null
grep -q '^cognitiveservices account purge ' "$tmp/calls"

scenario=purge-flag-no-preserves-soft-deleted-accounts
setup
CONFIRM='delete rg-agenthost-workshop' run --execute --purge-foundry no
jq -e '(.deleted_accounts | length) == 3' "$tmp/state" >/dev/null
! grep -q '^cognitiveservices account purge ' "$tmp/calls"

scenario=purge-interactive-yes
setup
CONFIRM=$'delete rg-agenthost-workshop\ny' run --execute
jq -e '[.deleted_accounts[].name] == ["foundry-agenthost-other"]' "$tmp/state" >/dev/null
grep -q '48 hours' "$tmp/output"

scenario=purge-interactive-no
setup
CONFIRM=$'delete rg-agenthost-workshop\nn' run --execute
jq -e '(.deleted_accounts | length) == 3' "$tmp/state" >/dev/null
! grep -q '^cognitiveservices account purge ' "$tmp/calls"

scenario=purge-invalid-option-fails-before-deletion
setup
if CONFIRM='delete rg-agenthost-workshop' run --execute --purge-foundry maybe; then
  exit 1
fi
no_delete

scenario=foundry-on-aks-cluster-blocks-cleanup
setup
change_state '.clusters += [{"name":"aks-foundry-aks-fixture", "nodeResourceGroup":"MC_rg_aks-foundry-aks-fixture_eastus2"}]'
if run; then
  exit 1
fi
grep -q 'module-02/foundry-on-aks/cleanup.sh --execute' "$tmp/output"
no_delete
if CONFIRM='delete rg-agenthost-workshop' run --execute --purge-foundry no; then
  exit 1
fi
grep -q 'aks-foundry-aks-fixture' "$tmp/output"
no_delete

printf 'PASS: Module-05 cleanup offline tests\n'
