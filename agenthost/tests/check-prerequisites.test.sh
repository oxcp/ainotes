#!/usr/bin/env bash
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
cleanup() {
  rm -f -- "$tmp/bin/az" "$tmp/bin/aca" "$tmp/bin/azd" "$tmp/bin/kubectl" "$tmp/bin/openssl" "$tmp/bin/timeout" \
    "$tmp/bin/jq" "$tmp/bin/curl" "$tmp/bin/realpath" "$tmp/bin/find" "$tmp/bin/sort" \
    "$tmp/bin/sha256sum" "$tmp/bin/sed" "$tmp/output" "$tmp/calls"
  rmdir -- "$tmp/bin" "$tmp"
}
trap cleanup EXIT
trap 'printf "FAIL line %s scenario %s\n" "$LINENO" "${CASE:-none}" >&2; tail -n 15 "$tmp/output" >&2' ERR
mkdir "$tmp/bin"
export CALLS="$tmp/calls" CASE=ready
export REAL_SED
REAL_SED="$(command -v sed)"
unset SUBSCRIPTION_ID RESOURCE_GROUP LOCATION DEPLOYMENT_SN SANDBOX_GROUP_NAME ACR_NAME
cat > "$tmp/bin/az" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
printf 'az %s\n' "$*" >> "$CALLS"
arg() { local name="$1"; shift; while (($#)); do if [[ "$1" == "$name" ]]; then printf '%s' "$2"; return; fi; shift; done; return 1; }
sub="${SUBSCRIPTION_ID:-fixture-sub}"
rg="${RESOURCE_GROUP:-rg-agenthost-workshop}"
registry=acragenthostabc123
case "$1 ${2:-}" in
  'version --query') if [[ "$CASE" == old-azure ]]; then echo '2.79.0'; else echo '2.85.0'; fi ;;
  'account show')
    [[ "$CASE" != login-failure ]] || exit 1
    if requested="$(arg --subscription "$@")"; then sub="$requested"; fi
    printf '%s\tFixture subscription\tuser\tfixture-user\n' "$sub" ;;
  'ad signed-in-user') echo fixture-principal ;;
  'rest --method')
    url="$(arg --url "$@")"
    [[ "$url" != *resourceGroups* || "$url" == *'/registries/'* ]] || exit 90
    if [[ "$CASE" == acr-denied && "$url" == *'/registries/'* ]]; then
      printf '*\tMicrosoft.ContainerRegistry/registries/scheduleRun/action\n'
    else printf '*\t\n'; fi ;;
  'role assignment')
    scope="$(arg --scope "$@")"
    [[ "$scope" == "/subscriptions/$sub" ]] || exit 90
    [[ "$CASE" == foundry-role-missing ]] || echo 'Foundry User'
    if [[ "$CASE" != sandbox-role-missing ]]; then
      echo 'Container Apps SandboxGroup Data Owner'
    fi ;;
  'acr list')
    [[ "$(arg --subscription "$@")" == "$sub" && "$(arg --resource-group "$@")" == "$rg" ]]
    [[ "$(arg --query "$@")" == '[0].id' ]] || exit 90
    [[ "$CASE" == absent ]] || printf '/subscriptions/%s/resourceGroups/%s/providers/Microsoft.ContainerRegistry/registries/%s\n' "$sub" "$rg" "$registry" ;;
  'extension show') [[ "$CASE" != containerapp-missing ]] || exit 1; printf '1.3.0b4\ttrue\n' ;;
  'bicep version')
    if [[ "$CASE" == old-bicep ]]; then echo 'Bicep CLI version 0.44.1'
    elif [[ "$CASE" == malformed-bicep ]]; then echo 'Bicep CLI version unknown'
    else echo 'Bicep CLI version 0.48.1'; fi ;;
  *) echo "Unexpected Azure command: $*" >&2; exit 90 ;;
esac
STUB
cat > "$tmp/bin/aca" <<'STUB'
#!/usr/bin/env bash
printf 'aca %s\n' "$*" >> "$CALLS"
case "$*" in
  --version) [[ "$CASE" != broken-aca ]] || exit 1; echo 'aca 1.0.0-preview.5' ;;
  'sandbox validate --help'|'sandboxgroup disk create --help') exit 0 ;;
  'auth status') [[ "$CASE" != aca-logged-out ]] ;;
  *) echo "Unexpected ACA command: $*" >&2; exit 90 ;;
esac
STUB
cat > "$tmp/bin/azd" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  version) echo 'azd version 1.27.0' ;;
  'auth login --check-status --no-prompt') [[ "$CASE" != azd-logged-out ]] ;;
  'ext list --installed --output json')
    if [[ "$CASE" == foundry-extension-missing ]]; then echo '[]'; else echo '[{"id":"microsoft.foundry"}]'; fi ;;
  *) exit 90 ;;
esac
STUB
cat > "$tmp/bin/kubectl" <<'STUB'
#!/usr/bin/env bash
echo 'gitVersion: v1.35.0'
STUB
cat > "$tmp/bin/openssl" <<'STUB'
#!/usr/bin/env bash
[[ "$CASE" != broken-openssl ]] || exit 1
echo 'OpenSSL 3.0.0'
STUB
cat > "$tmp/bin/timeout" <<'STUB'
#!/usr/bin/env bash
if [[ "$CASE" == non-gnu-timeout ]]; then echo 'BSD timeout'; else echo 'timeout (GNU coreutils) 9.4'; fi
STUB
cat > "$tmp/bin/jq" <<'STUB'
#!/usr/bin/env bash
[[ "$*" == --version ]] || exit 90
echo 'jq-1.8.1'
STUB
cat > "$tmp/bin/curl" <<'STUB'
#!/usr/bin/env bash
[[ "$*" == --version ]] || exit 90
echo 'curl 8.15.0'
STUB
cat > "$tmp/bin/realpath" <<'STUB'
#!/usr/bin/env bash
printf 'realpath %s\n' "$*" >> "$CALLS"
case "$*" in
  --version)
    if [[ "$CASE" == non-gnu-realpath ]]; then
      echo 'BSD realpath'
    else
      echo 'realpath (GNU coreutils) 9.4'
    fi
    ;;
  '-m -- .')
    [[ "$CASE" != incompatible-realpath ]] || exit 1
    pwd -P
    ;;
  *) exit 90 ;;
esac
STUB
for tool in find sort sha256sum; do
  cat > "$tmp/bin/$tool" <<'STUB'
#!/usr/bin/env bash
tool="${0##*/}"
[[ "$*" == --version ]] || exit 90
[[ "$CASE" != "broken-$tool" ]] || exit 1
printf '%s (GNU utilities) 9.4\n' "$tool"
STUB
done
cat > "$tmp/bin/sed" <<'STUB'
#!/usr/bin/env bash
if [[ "$CASE" == broken-sed && "$*" == '-n ' ]]; then
  exit 1
fi
exec "$REAL_SED" "$@"
STUB
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH"
script="$root/check-prerequisites.sh"
run() {
  local expected="$1"; shift
  local rc=0
  bash "$script" "$@" > "$tmp/output" 2>&1 || rc=$?
  [[ "$rc" == "$expected" ]] || { cat "$tmp/output"; echo "Expected $expected, got $rc" >&2; exit 1; }
}
bash -n "$script"
: > "$CALLS"
run 0 --help
[[ ! -s "$CALLS" ]]
run 2 --invalid
[[ ! -s "$CALLS" ]]
run 0 --strict
grep -q '22 passed.*0 skipped.*0 failed' "$tmp/output"
[[ "$(grep -c 'Checking ' "$tmp/output")" == 22 ]]
grep -q '\[22/22\]' "$tmp/output"
grep -q '^realpath -m -- \.$' "$CALLS"
[[ "$(grep -c '^az acr list ' "$CALLS")" == 1 ]]
! grep -Eq '^az (group |resource |provider )|sandboxGroups|Microsoft.HorizonDb' "$CALLS"
sed $'s/\033\\[[0-9;]*m//g' "$tmp/output" |
  awk '/^Module 01/ { group=1 } /^Module 02/ { group=0 } group && /Bicep .*Pass/ { found=1 } END { exit !found }'
if [[ "${1:-}" == --sample ]]; then
  sed $'s/\033\\[[0-9;]*m//g' "$tmp/output"
  exit 0
fi
for guide in "$root/readme.md" "$root/README_CN.md"; do
  diff -u <(sed $'s/\033\\[[0-9;]*m//g; s/Fixture subscription (fixture-sub)/<subscription-name> (<subscription-id>)/' "$tmp/output") \
    <(tr -d '\r' < "$guide" | awk '/^Agent Hosting on Azure Workshop - Prerequisite Check$/ { sample=1 } sample && /^```/ { exit } sample { print }')
done
echo 'PASS 22 checks, Bicep in Module 01, no repeated Module 06 resource/permission queries'
echo 'PASS bilingual documented sample matches actual fixture output'

export CASE=old-azure
run 1
grep -q 'Azure CLI 2.80.0+.*Failed' "$tmp/output"
for scenario in azd-logged-out foundry-role-missing foundry-extension-missing containerapp-missing; do
  export CASE="$scenario"
  run 0
  grep -q 'Module notice: Resolve the failed Module 0[24]' "$tmp/output"
  run 1 --strict
done
export CASE=ready
echo 'PASS original Common and Modules 02/04 failure checks remain active'

export SUBSCRIPTION_ID=other-sub RESOURCE_GROUP=other-rg
export LOCATION=unused DEPLOYMENT_SN=unused SANDBOX_GROUP_NAME=unused ACR_NAME=unused
: > "$CALLS"
run 0 --strict
grep -q '^az acr list --subscription other-sub --resource-group other-rg ' "$CALLS"
! grep -q unused "$CALLS"
unset SUBSCRIPTION_ID RESOURCE_GROUP LOCATION DEPLOYMENT_SN SANDBOX_GROUP_NAME ACR_NAME
echo 'PASS subscription/RG selection for existing checks; Module 06 resource variables are unused'

export CASE=absent
run 0
grep -q 'ACR remote build permissions.*Skipped' "$tmp/output"
grep -q '21 passed.*1 skipped.*0 failed' "$tmp/output"
run 1 --strict
export CASE=sandbox-role-missing
run 0
grep -q 'SandboxGroup Data Owner role.*Failed' "$tmp/output"
export CASE=login-failure
run 1
echo 'PASS original Module 03 skipped-resource and Module 04 role-check behavior'

for scenario in old-bicep malformed-bicep; do
  export CASE="$scenario"
  run 1
  grep -q 'Bicep .*Failed' "$tmp/output"
  grep -q 'Workshop readiness: Not ready to start' "$tmp/output"
done
echo 'PASS Bicep failure blocks starting Module 01 even without --strict'

for scenario in broken-aca aca-logged-out broken-openssl non-gnu-timeout acr-denied; do
  export CASE="$scenario"
  run 0
  run 1 --strict
  grep -q 'Module 06' "$tmp/output"
done
echo 'PASS Module 06 tools/authentication and retained Module 03 ACR permissions'

for scenario in non-gnu-realpath incompatible-realpath broken-find broken-sort broken-sha256sum broken-sed; do
  export CASE="$scenario"
  run 0
  grep -q 'Workshop readiness: Ready to start' "$tmp/output"
  grep -q 'Module notice: Resolve the failed Module 06' "$tmp/output"
  run 1 --strict
  case "$scenario" in
    *realpath) grep -q 'GNU realpath installed.*Failed' "$tmp/output" ;;
    broken-sed) grep -q 'sed for preparation helper.*Failed' "$tmp/output" ;;
    *) grep -q "Cleanup filesystem utilities.*Failed.*${scenario#broken-}" "$tmp/output" ;;
  esac
done
echo 'PASS incompatible realpath -m, cleanup utilities and optional helper sed checks'
! grep -Eq '^az (login|account set|deployment|provider register)|^aca (auth login|sandbox apply)' "$CALLS"
echo 'PASS no login, provisioning or resource mutation'
