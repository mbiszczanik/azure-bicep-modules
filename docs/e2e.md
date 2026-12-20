# End-to-end acceptance

`.github/workflows/e2e.yml` (manual) runs `tools/e2e.sh` for `ptn/secure-hub-spoke-avnm`:

1. Creates an isolated resource group and a deployment stack in it, both named by run id and tagged `e2eRunId`.
2. Deploys `modules/ptn/secure-hub-spoke-avnm/tests/e2e/main.bicep`: one hub, one spoke, a probe VM in each.
3. Commits the connectivity and security admin configurations and waits for `Deployed`.
4. Probes TCP 8080 from the spoke VM to the hub VM with Run Command.
5. Removes the commits, deletes the stack and the resource group, and fails if anything tagged with the run id remains.

**Status: not run against Azure.** Only the script's control flow is tested, offline, against a stub `az`
(`tools/test_e2e.sh`, part of `mise run check`). The Azure CLI calls, the Run Command path and the connectivity
result are unverified until the first dispatch.

## Before the first dispatch

- Use a dedicated test subscription. The network manager's scope is the subscription, and Azure refuses a second
  network manager with the same scope and feature.
- Create a GitHub environment `e2e` holding `AZURE_CLIENT_ID`, `AZURE_TENANT_ID` and `AZURE_SUBSCRIPTION_ID`,
  with a required reviewer and deployment branches limited to `main`. These two rules are what stops a changed
  workflow on another branch from signing in to Azure: a condition inside the workflow file could be edited away.
- Give that workload identity a federated credential for the `e2e` environment of this repository, and
  `Contributor` on the test subscription. A narrower role has not been worked out.
- Accept the estimate below.

## Cost estimate

Azure retail prices (Retail Prices API), North Europe, USD, as of December 2026, without tax or discounts.

| Item | Quantity | Per hour |
| --- | --- | --- |
| `Standard_B2ats_v2` Linux VM, 0.0102 per hour | 2 | 0.0204 |
| Standard static public IPv4, 0.005 per hour | 2 | 0.0100 |
| Virtual Network Manager, 0.02 per managed virtual network per hour | 2 | 0.0400 |
| Standard HDD OS disk S4, 1.536 per month | 2 | 0.0042 |
| **Total** | | **about 0.08** |

A subscription still billed on the older per-subscription meter pays 0.10 per hour for the network manager
instead of 0.04 (total about 0.14). The job stops after 60 minutes, so one run stays under 0.20 USD when teardown
succeeds. Data transfer is negligible. **Resources left by a failed teardown keep billing until deleted.**

## Recovery

A failed teardown lists what is left. A cancelled or lost runner may leave everything. Sign in to the test
subscription and run:

```bash
bash tools/e2e.sh teardown <run-id>   # <run-id> is <GitHub run id>-<attempt>
```

It deletes only a resource group that carries the matching `e2eRunId` tag.
