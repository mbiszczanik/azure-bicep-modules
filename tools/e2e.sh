#!/usr/bin/env bash
# End-to-end acceptance of ptn/secure-hub-spoke-avnm. Creates and deletes real, billable Azure resources
# in the current subscription: read docs/e2e.md before running it.
# Usage: tools/e2e.sh run|teardown RUN_ID
set -uo pipefail
cd "$(dirname "$0")/.."

mode=${1:-}
run_id=${2:-}
if [[ ! $mode =~ ^(run|teardown)$ || ! $run_id =~ ^[a-z0-9-]{1,18}$ ]]; then
  echo "usage: tools/e2e.sh run|teardown RUN_ID (RUN_ID: up to 18 characters a-z, 0-9, -)" >&2
  exit 2
fi

location=${E2E_LOCATION:-northeurope}
rg="rg-e2e-avnm-$run_id"
stack="e2e-avnm-$run_id"
tag="e2eRunId=$run_id"
polls=${E2E_POLLS:-60}
pause=${E2E_PAUSE:-15}

die() { echo "FAIL $*" >&2; exit 1; }

output() { az stack group show -g "$rg" -n "$stack" --query "outputs.$1.value" -o tsv | tr -d '\r'; }

# commit TYPE CONFIGURATION_IDS NETWORK_MANAGER: deploy (or with "[]" remove) a configuration and wait for it
commit() {
  az network manager post-commit -g "$rg" --network-manager-name "$3" --commit-type "$1" \
    --configuration-ids "$2" --target-locations "$location" -o none || return 1
  local status i
  for ((i = 0; i < polls; i++)); do
    status=$(az network manager list-deploy-status -g "$rg" --network-manager-name "$3" \
      --deployment-types "$1" --regions "$location" --query "value[0].deploymentStatus" -o tsv | tr -d '\r') || return 1
    case "$status" in
      Deployed) echo "ok   $1 commit deployed"; return 0 ;;
      Failed) echo "FAIL $1 commit failed" >&2; return 1 ;;
    esac
    sleep "$pause"
  done
  echo "FAIL $1 commit not deployed after $polls polls (last status '${status:-none}')" >&2
  return 1
}

# Every step runs even after an earlier one failed; the residue check at the end decides.
teardown() {
  local exists owner nm type left i failed=0
  exists=$(az group exists -n "$rg" | tr -d '\r') || { echo "FAIL cannot tell whether $rg exists" >&2; return 1; }
  if [ "$exists" = true ]; then
    owner=$(az group show -n "$rg" --query "tags.e2eRunId" -o tsv | tr -d '\r') || { echo "FAIL cannot read $rg" >&2; return 1; }
    [ "$owner" = "$run_id" ] || { echo "FAIL $rg does not carry $tag: not deleting it" >&2; return 1; }
    # a recovery run does not know the region of the original run; the resource group does
    location=$(az group show -n "$rg" --query location -o tsv | tr -d '\r') || { echo "FAIL cannot read $rg" >&2; return 1; }
    nm=$(az resource list -g "$rg" --resource-type Microsoft.Network/networkManagers --query "[0].name" -o tsv | tr -d '\r') || failed=1
    if [ -n "${nm:-}" ]; then
      # a deployed configuration blocks the deletion of its network manager
      for type in Connectivity SecurityAdmin; do commit "$type" "[]" "$nm" || failed=1; done
    fi
    az stack group delete -g "$rg" -n "$stack" --action-on-unmanage deleteAll --yes -o none || failed=1
    az group delete -n "$rg" --yes -o none || failed=1
  fi
  for ((i = 0; i < 6; i++)); do
    left=$(az resource list --tag "$tag" --query "[].[type, name]" -o tsv) &&
      left+=$(az group list --tag "$tag" --query "[].name" -o tsv) &&
      exists=$(az group exists -n "$rg" | tr -d '\r') || { echo "FAIL residue query failed: check $tag by hand" >&2; return 1; }
    [ "$exists" = false ] || left+=" resource group $rg"
    [ -n "$left" ] || break
    sleep "$pause"
  done
  if [ -n "$left" ]; then
    echo "FAIL resources left after teardown:" >&2
    echo "$left" >&2
    return 1
  fi
  # a failed step that left nothing behind is reported, the residue check is the verdict
  [ "$failed" -eq 0 ] || echo "note: a teardown step failed, but nothing tagged $tag remains"
  echo "ok   teardown: nothing left of $tag"
}

if [ "$mode" = teardown ]; then
  teardown
  exit
fi

exists=$(az group exists -n "$rg" | tr -d '\r') || die "cannot query resource groups (signed in?)"
[ "$exists" = false ] || die "$rg already exists: refusing to reuse it"

keys=$(mktemp -d) || die "mktemp"
finish() {
  local rc=$?
  trap - EXIT
  rm -rf "$keys"
  teardown || { [ "$rc" -ne 0 ] || rc=1; }
  exit "$rc"
}
ssh-keygen -q -t ed25519 -N "" -C e2e -f "$keys/id" || die "ssh-keygen"
trap finish EXIT
trap 'exit 130' INT TERM

az group create -n "$rg" -l "$location" --tags "$tag" -o none || die "resource group"
az stack group create -g "$rg" -n "$stack" \
  --template-file modules/ptn/secure-hub-spoke-avnm/tests/e2e/main.bicep \
  --parameters runId="$run_id" sshPublicKey="$(cat "$keys/id.pub")" \
  --action-on-unmanage deleteAll --deny-settings-mode none --yes -o none || die "stack deployment"
echo "ok   deployed stack $stack"

nm=$(output networkManagerName) && nm_id=$(output networkManagerResourceId) &&
  ip=$(output hubPrivateIp) && vm=$(output spokeVmName) && port=$(output probePort) || die "stack outputs"
[[ -n $nm && -n $nm_id && -n $vm && $port =~ ^[0-9]+$ && $ip =~ ^[0-9.]+$ ]] || die "stack outputs are incomplete"

commit Connectivity "$nm_id/connectivityConfigurations/cc-hub-and-spoke" "$nm" || die "connectivity activation"
commit SecurityAdmin "$nm_id/securityAdminConfigurations/sac-baseline" "$nm" || die "security admin activation"

# runs on the spoke VM: TCP to the hub VM, retried while routes and the listener come up
probe="i=0; while [ \$i -lt 30 ]; do timeout 5 bash -c '</dev/tcp/$ip/$port' && { echo E2E_CONNECTED; exit 0; }; i=\$((i+1)); sleep 10; done; echo E2E_NO_CONNECTION"
out=$(az vm run-command invoke -g "$rg" -n "$vm" --command-id RunShellScript --scripts "$probe" \
  --query "value[0].message" -o tsv) || die "run command"
grep -q E2E_CONNECTED <<<"$out" || die "spoke cannot reach the hub on $port/tcp"
echo "ok   spoke reaches the hub on $port/tcp"
