#!/usr/bin/env bash
# Offline tests of tools/e2e.sh against a stub `az`: no Azure CLI, credential or network is used.
set -u
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

cat >"$tmp/az" <<'STUB'
#!/usr/bin/env bash
call="$*"
echo "$call" >>"$STATE/log"
[ -n "${FAIL_ON:-}" ] && [[ $call == *"$FAIL_ON"* ]] && exit 1
case "$call" in
  "group exists"*) if [ -e "$STATE/rg" ]; then echo true; else echo false; fi ;;
  "group create"*) touch "$STATE/rg" ;;
  "group delete"*) [ -n "${STUCK:-}" ] || rm "$STATE/rg" ;;
  "group show"*"query location"*) echo "${REGION-northeurope}" ;;
  "group show"*) echo "${OWNER-t1}" ;;
  "resource list -g"*) echo e2e-t1-avnm ;;
  "resource list --tag"*) [ -z "${LEFT:-}" ] || echo "$LEFT" ;;
  "stack group show"*outputs.hubPrivateIp*) echo 10.200.0.4 ;;
  "stack group show"*outputs.probePort*) echo 8080 ;;
  "stack group show"*) echo "${OUTPUT-value}" ;;
  "network manager list-deploy-status"*) echo "${STATUS:-Deployed}" ;;
  "vm run-command"*) echo "${PROBE:-E2E_CONNECTED}" ;;
esac
STUB
chmod +x "$tmp/az"

failed=0
# t NAME WANTED_EXIT [VAR=value ...]: one `run` with a fresh stub state
t() {
  local name=$1 want=$2
  shift 2
  export STATE="$tmp/$name"
  mkdir -p "$STATE"
  env -u E2E_LOCATION PATH="$tmp:$PATH" E2E_PAUSE=0 E2E_POLLS=2 "$@" bash tools/e2e.sh "${MODE:-run}" t1 >"$STATE/out" 2>&1
  local got=$?
  if [ "$got" -ne "$want" ]; then
    echo "FAIL $name: exit $got, wanted $want"
    cat "$STATE/out"
    failed=1
  else
    echo "ok   $name"
  fi
}
called() { grep -q -- "$2" "$tmp/$1/log" || { echo "FAIL $1: no call '$2'"; failed=1; }; }
not_called() { ! grep -q -- "$2" "$tmp/$1/log" || { echo "FAIL $1: unexpected call '$2'"; failed=1; }; }
said() { grep -q -- "$2" "$tmp/$1/out" || { echo "FAIL $1: output lacks '$2'"; failed=1; }; }

t success 0
order=$(grep -oE "stack group create|commit-type Connectivity --configuration-ids /?[^ ]*cc-hub|vm run-command|stack group delete|group delete" "$tmp/success/log" | cut -c1-12 | tr '\n' ',')
[ "$order" = "stack group ,commit-type ,vm run-comma,stack group ,group delete," ] || { echo "FAIL success: order $order"; failed=1; }
called success "commit-type SecurityAdmin"
called success "--action-on-unmanage deleteAll"

mkdir -p "$tmp/existing" && touch "$tmp/existing/rg"
t existing 1
not_called existing "group create"
not_called existing "delete"

t deploy-fails 1 FAIL_ON="stack group create"
called deploy-fails "group delete"
t empty-output 1 OUTPUT=
not_called empty-output "vm run-command"
t commit-rejected 1 FAIL_ON="commit-type Connectivity"
t commit-failed 1 STATUS=Failed
not_called commit-failed "vm run-command"
called commit-failed "group delete"
t commit-timeout 1 STATUS=Deploying
t no-connection 1 PROBE=E2E_NO_CONNECTION
called no-connection "group delete"
t delete-fails 1 FAIL_ON="group delete -n" STUCK=1
said delete-fails "resources left"
t residue 1 LEFT="Microsoft.Compute/disks orphan"
said residue "orphan"
t residue-query-fails 1 FAIL_ON="resource list --tag"
said residue-query-fails "residue query failed"

mkdir -p "$tmp/foreign" && touch "$tmp/foreign/rg"
MODE=teardown t foreign 1 OWNER=someone-else
not_called foreign "delete"
mkdir -p "$tmp/recover" && touch "$tmp/recover/rg"
MODE=teardown t recover 0 REGION=westeurope
called recover "group delete"
called recover "target-locations westeurope"
called recover "regions westeurope"

exit "$failed"
