# Sizing PMM HA

The chart's resource defaults target **~100 monitored nodes**. The tables below
are quoted at the default 30-day retention; read
[Retention is the biggest lever](#retention-is-the-biggest-lever) before raising
`dataRetentionDays`, because the vmstorage volume has to grow with it. This
document explains where the numbers come from, how to scale them, and which
knobs move the footprint most.

Ready-made overrides for larger fleets live in
[`examples/values-500-nodes.yaml`](../examples/values-500-nodes.yaml) and
[`examples/values-1000-nodes.yaml`](../examples/values-1000-nodes.yaml).

## The planning unit

One **monitored node** means one host running `node_exporter` plus one database
service with Query Analytics enabled. Cardinality varies enormously by database
and by which collectors are enabled, so pick your row rather than the average:

| What is monitored | Active series per node |
| --- | --- |
| Host only (`node_exporter`) | ~1,400 |
| Host + PostgreSQL | ~5,400 |
| Host + MySQL, default collectors | ~4,000 |
| Host + MySQL with per-table statistics | 8,000 - 15,000 |
| Host + MongoDB with many collections | 8,000 - 15,000 |
| **Planning default used below** | **5,000** |

At PMM's mixed collection resolutions the effective scrape interval works out to
roughly 14 seconds, so 5,000 series is about **360 samples/second per node**.

If your fleet is MySQL with per-table statistics, or MongoDB with a large
collection count, size one tier up. [Disabling table
statistics](https://docs.percona.com/percona-monitoring-and-management/3/install-pmm/install-pmm-client/connect-database/mysql/improve_perf.html)
is the single most effective way to pull that number back down.

## Formulas

```
samples_per_second = nodes × series_per_node / 14

# 0.9 bytes/sample already accounts for replicationFactor 2 and the index.
vm_bytes_per_day   = samples_per_second × 86400 × 0.9

vmstorage_pvc_per_pod = vm_bytes_per_day × metrics_retention_days
                        / victoriaMetrics.vmstorage.replicaCount
                        × 1.3          # merge headroom

# Query Analytics. Every ClickHouse replica holds a FULL copy - QAN is not sharded.
qan_bytes_per_day     = services × 200 rows/min × 1440 × 20 bytes
clickhouse_pvc_per_pod = qan_bytes_per_day × qan_retention_days × 1.7

# PostgreSQL. Per PMM replica: pmm-managed's pool of 50, which fills under load, and about
# 15 for Grafana (observed peak 13). The 100 absorbs Grafana bursts and PostgreSQL's own use.
pg-db max_connections ≥ replicas × 65 + 100
```

The `0.9 bytes/sample` and `20 bytes/row` constants are conservative planning
figures. Measured values on a running cluster were 0.363 and 19.8 respectively;
the metrics constant carries a 2.5x safety factor because gauge-heavy database
metrics compress less well than the counter-heavy corpus it was measured on.

Percona's [hardware
requirements](https://docs.percona.com/percona-monitoring-and-management/3/install-pmm/plan-pmm-installation/hardware_and_system.html)
page gives a much larger `nodes × retention_weeks × 1 GB` estimate. That figure
predates the move to VictoriaMetrics and is roughly an order of magnitude above
what this chart actually writes. Use it if you want a procurement number with no
risk attached; use the formula above for capacity planning.

## Profiles

Values are `request → limit` for CPU and memory, and PVC size per pod.

| Component | 100 nodes (default) | 500 nodes | 1000 nodes |
| --- | --- | --- | --- |
| **PMM server** ×3 | 2→4 · 4Gi→8Gi · 40Gi | 4→8 · 8Gi→16Gi · 40Gi | 6→12 · 12Gi→24Gi · 40Gi |
| **HAProxy** ×3 | 250m→1 · 128Mi→512Mi | 500m→2 · 256Mi→1Gi | 1→4 · 512Mi→2Gi |
| **vminsert** | ×2 · 200m→1 · 512Mi→2Gi | ×3 · 500m→2 · 1Gi→2Gi | ×3 · 1→4 · 1Gi→4Gi |
| **vmstorage** ×3 | 500m→2 · 2Gi→4Gi · 50Gi | 1→4 · 6Gi→12Gi · 200Gi | 2→8 · 12Gi→24Gi · 400Gi |
| **vmselect** | ×2 · 500m→2 · 1Gi→4Gi | ×2 · 1→4 · 2Gi→8Gi | ×3 · 2→8 · 4Gi→16Gi |
| **vmauth** | ×2 · 100m→500m · 128Mi→512Mi | ×2 · 300m→1 · 256Mi→1Gi | ×3 · 500m→4 · 512Mi→2Gi |
| **vmagent** ×2 | 250m→1 · 512Mi→1Gi | unchanged | unchanged |
| **ClickHouse** ×3 | 1→4 · 4Gi→8Gi · 50Gi | 2→6 · 8Gi→16Gi · 200Gi | 4→8 · 16Gi→32Gi · 400Gi |
| **CH Keeper** ×3 | 250m→1 · 512Mi→1Gi · 5Gi | unchanged · 5Gi | unchanged · 10Gi |
| **PostgreSQL** ×3 | 500m→2 · 1Gi→4Gi · 10Gi | 1→4 · 2Gi→8Gi · 30Gi | 2→4 · 4Gi→16Gi · 50Gi |
| **pgBouncer** ×3 | 100m→500m · 128Mi→512Mi | 250m→1 · 256Mi→1Gi | 500m→2 · 512Mi→1Gi |

PVC sizes above assume the default **30 days** of retention. Raising
`dataRetentionDays` to 90 needs roughly three times the vmstorage PVC, see the
next section.

| | 100 nodes | 500 nodes | 1000 nodes |
| --- | --- | --- | --- |
| Active series | 500k | 2.5M | 5M |
| Ingest rate | 36k samples/s | 180k samples/s | 360k samples/s |
| Metrics growth (replicationFactor 2) | 2.8 GB/day | 14 GB/day | 28 GB/day |
| QAN growth (per ClickHouse replica) | 0.6 GB/day | 2.9 GB/day | 5.7 GB/day |
| **CPU requests** | ~17 | ~32 | ~58 |
| **Memory requests** | ~40Gi | ~84Gi | ~154Gi |
| **Storage total** | ~465Gi | ~1.6Ti | ~3.2Ti |
| **Minimum workers (3 AZ)** | 3 × 8 vCPU / 32Gi | 3 × 16 vCPU / 64Gi | 3 × 24 vCPU / 96Gi |

## Retention is the biggest lever

Metrics and Query Analytics are stored by two independent systems, and in an HA
deployment neither knows about the other. The chart therefore drives both from the
single `dataRetentionDays` value (30 days by default) and rejects the per-store
settings, so the two cannot drift apart:

| Data | Rendered into | Enforced by |
| --- | --- | --- |
| Metrics | `retentionPeriod` on the `VMCluster` | VictoriaMetrics operator |
| Query Analytics | `PMM_DATA_RETENTION` on every PMM replica | `qan-api2` against ClickHouse |

The two have very different storage economics. A metric sample costs well under a
byte in VictoriaMetrics at `replicationFactor: 2`, while a QAN row costs ~20 bytes
in ClickHouse and every one of the three ClickHouse replicas holds a full copy.

Retention cannot be changed from the PMM UI or API in HA, so `dataRetentionDays`
is the only way to set it. See [Data retention](../README.md#data-retention) in
the chart README.

Storage scales close to linearly with retention:

| Retention | vmstorage PVC per pod, 100 / 500 / 1000 nodes |
| --- | --- |
| 30 days (chart default) | 50Gi / 200Gi / 400Gi |
| 90 days | 150Gi / 600Gi / 1.2Ti |

### Grow the PVC together with retention

`vmstorage.storageSize` defaults to `50Gi`, which holds roughly **30 days** at
100 monitored nodes, matching the default `dataRetentionDays`. Raise the two
together: when the volume fills, vmstorage stops accepting writes rather than
dropping old data. 90 days at 100 nodes needs 150Gi per the table above, and a
larger `storageSize` on an existing install means a PVC expansion, see
[Expanding a volume](#expanding-a-volume).

**Lowering retention on a running install deletes data older than the new window
on the next reconcile.** There is no confirmation step.

## Why limits sit so far above requests

Two facts shape the request/limit ratios in the write path:

1. **Only the leader works.** HAProxy health-checks
   `/v1/server/leaderHealthCheck`, so a single PMM pod serves every UI request,
   every client `remote_write` and all Query Analytics traffic. The other two are
   warm standbys. The limit therefore has to cover the whole fleet while the
   request is paid three times over.
2. **Clients replay after an outage.** Each PMM client buffers up to 1 GB on disk
   when it cannot reach the server and pushes it as fast as it can on reconnect.
   A failover or a rolling upgrade of a 1000-node fleet releases hundreds of
   millions of buffered samples at once, so HAProxy, vminsert, vmauth and
   vmstorage all need burst headroom of three to five times steady state.

vmstorage is the exception: VictoriaMetrics sizes its internal caches from the
cgroup memory limit, so a very wide gap there causes node overcommit and an OOM
kill under load. Keep its request within roughly 2x of its limit.

### vmauth holds request bodies in memory

vmauth holds request bodies of up to 2 MB whole in memory, metric writes
included, until each request is answered (`maxRequestBodySizeToRetry` in
`victoriaMetrics.vmauth.extraArgs`). Its memory use therefore follows the number
and size of the requests in flight. Measured peaks of one vmauth pod, each load
on its own:

| Requests at the same time | Peak memory |
| --- | --- |
| 250 dashboard queries of 790 KB, the largest at 1,000 nodes | 426 MiB |
| 1,000 metric writes of 200 KB | 491 MiB |

Each load alone fits the default limit of 512Mi, the second one only just. Writes
and queries in flight at the same time need about the memory of both: in a
separate test outside Kubernetes, 750 of these writes with 250 of these queries
reached about 850 MiB. Larger writes need more as well. For such loads, set
`victoriaMetrics.vmauth.resources.limits.memory` to 1Gi or more; the 500 and 1000
node profiles set 1Gi and 2Gi.

Do not lower `maxRequestBodySizeToRetry` to save memory. A query that vmauth does
not hold whole causes two problems:

- vmauth cannot send it again, so it fails when a connection to vmselect breaks.
- Part of it can stay on the connection from PMM. The next query on that
  connection, even a small one, then gets `400 Bad Request`.

### Query length above about 1,300 nodes

With "All" selected, a dashboard query names every node, so it grows with the
number of nodes and the length of their names. The limit reached first is
`search.maxQueryLen` in `victoriaMetrics.vmselect.extraArgs`, 1 MB by default. By
estimate, the largest *Home* query reaches it at about 1,300 nodes with names of
about 40 characters. Longer queries fail with `too long query`.

If you raise `search.maxQueryLen`, vmauth receives larger bodies. Keep
`maxRequestBodySizeToRetry` well above it, because form encoding makes a query
longer, and raise the vmauth memory limit too.

Exemplar requests carry the same query text, but `search.maxQueryLen` does not
apply to them. By estimate, the largest one on *Home* passes 2 MB at about 3,200
nodes. Above that, raise `maxRequestBodySizeToRetry` in any case.

## Reducing the baseline

The chart's own vmagent scrapes `kubelet`, `cAdvisor`, `kube-apiserver` and
`kube-state-metrics` in addition to the PMM components. On a mid-sized cluster
that is around 165,000 active series before a single database is monitored -
comparable to 30 monitored nodes. If you already collect Kubernetes metrics
elsewhere, disabling those jobs is the cheapest saving available. Keep the
`kubelet` job: the disk checks in [When a volume fills up](#when-a-volume-fills-up)
read it.

ClickHouse's own `system.*` log tables are also worth attention: on a lightly
loaded install they were measured at 17x the size of the actual Query Analytics
data. Setting a TTL on them, or disabling `trace_log` and
`asynchronous_metric_log`, reclaims most of the ClickHouse PVC.

## When a volume fills up

Every store keeps its data on its own PersistentVolumeClaims, and none of them
frees space when it runs out. Watch the **Storage Usage** gauges on the *HA Health
Overview* dashboard. From PMM 3.10.0, the built-in alert *PMM HA disk space usage
is high* fires when any PVC in the release's namespace stays above 80% for 10
minutes.

| Volume | Size, values key (default) | When it is full |
| --- | --- | --- |
| vmstorage ×3 | `victoriaMetrics.vmstorage.storageSize` (50Gi) | The pod goes read-only and vminsert sends its share to the other pods, so they fill faster. Once all three are read-only, metric ingest stops: clients buffer up to 1 GB each, then drop samples, leaving gaps in dashboards and metric alerts. |
| ClickHouse ×3 | `clickhouse.storage.size` (50Gi) | Inserts and merges fail with "not enough space" and new Query Analytics data is lost. Every replica holds a full copy, so all three fill at about the same time. |
| ClickHouse Keeper ×3 | `clickhouse.keeper.storage.size` (5Gi) | Keeper stops accepting writes, and the replicated Query Analytics tables become read-only. |
| PostgreSQL ×3 | `pg-db.instances[].dataVolumeClaimSpec.resources.requests.storage` (10Gi) | PostgreSQL shuts down when it cannot write WAL, and failover does not help because the replicas are the same size. pmm-managed and Grafana keep their state here, so the PMM UI, API and alerting all go down. |
| pgBackRest repository | `pg-db.backups.pgbackrest.repos[].volume.volumeClaimSpec.resources.requests.storage` (1Gi) | Backups and WAL archiving fail, but the operator's `archive_command` still reports success, so PostgreSQL keeps running and recycles the WAL, and `pg_stat_archiver` shows no failures. A replica rebuilt from the repository can no longer catch up, and point-in-time recovery stops at the first missing segment. The chart sets no backup retention, so this volume fills even at a steady load. |
| PMM Server ×3 | `storage.size` (40Gi) | Writes to `/srv` on that replica fail. |
| PMM Client ×3 | `pmmClient.storage.size` (2Gi) | The Agent can no longer buffer metrics while PMM Server is unreachable. |

To see which volume is filling, run this against vmselect, for example from
*Explore* in PMM:

```promql
max by (persistentvolumeclaim) (100 * (1 -
  kubelet_volume_stats_available_bytes{job="kubelet", namespace="<namespace>"}
  / kubelet_volume_stats_capacity_bytes{job="kubelet", namespace="<namespace>"}))
```

The query and the built-in alert read the chart's vmagent `kubelet` job. With
`victoriaMetrics.vmagent.enabled` or `victoriaMetrics.vmagent.rbac.create` set to
`false` they return nothing, which does not mean the volumes have room. They also
depend on the storage class: on k3s's `local-path` class kubelet reports the
node's filesystem instead of the volume, so the query shows node disk usage, and
for `hostPath` volumes (the default of the upstream local-path provisioner, used
by kind) kubelet reports nothing.

### Expanding a volume

Volumes can only grow, and only on a storage class with `allowVolumeExpansion:
true`, see [Prerequisites](#prerequisites). Check it before you need it:

```sh
kubectl get storageclass -o custom-columns=NAME:.metadata.name,EXPANSION:.allowVolumeExpansion
```

The commands below pass `--reuse-values` and pin `--version` to the running
chart, as in [Scaling PMM HA](../README.md#scaling-pmm-ha). If you install with a
values file, change the size there and pass `-f values.yaml` instead: the next
`helm upgrade -f values.yaml` would otherwise ask for the old size, which
Kubernetes rejects, and every later upgrade fails until the file is fixed.

**vmstorage, ClickHouse, Keeper, PostgreSQL and the pgBackRest repository** are
managed by their operators. Raise the size and run `helm upgrade`; the operator
resizes the existing PVCs in place. `pg-db.instances` and
`pg-db.backups.pgbackrest.repos` are lists, and Helm replaces lists instead of
merging them, so copy the whole `instance1` or `repo1` entry and change only the
size. `helm get values <release> -n <namespace> --all` prints both; `repo1` comes
from the pg-db subchart, not from pmm-ha's `values.yaml`. A partial entry loses
every field it leaves out, such as the name, replicas, resources and
anti-affinity of `instance1`, or the backup schedule of `repo1`.

Confirm with `kubectl get pvc -n <namespace>`: CAPACITY shows the new size once
the volume has grown. The ClickHouse operator restarts the ClickHouse and Keeper
pods one at a time to apply the change, and the VictoriaMetrics operator grows
one vmstorage PVC at a time, waiting for each to finish. A PVC with the condition
`FileSystemResizePending` is on a CSI driver that grows the filesystem only when
the volume is next mounted: delete that store's pods one at a time, waiting for
each to be Ready.

**PMM Server and PMM Client** are StatefulSets owned by the chart. Kubernetes does
not allow changing a StatefulSet's volume claim template, so `helm upgrade` with a
larger `storage.size` or `pmmClient.storage.size` fails. Grow the PVCs directly,
then let the upgrade recreate the StatefulSet around them. The StatefulSet is
named `<release>-pmm-ha`, or `<release>` when the release name already contains
`pmm-ha`. For PMM Server:

```sh
NS=pmm RELEASE=pmm-ha STS=pmm-ha NEW=80Gi
VERSION=$(helm get metadata $RELEASE -n $NS -o json | jq -r .version)
SEL=app.kubernetes.io/instance=$RELEASE,app.kubernetes.io/component=pmm-server
for pvc in $(kubectl get pvc -n $NS -l $SEL -o name); do
  kubectl patch -n $NS "$pvc" -p "{\"spec\":{\"resources\":{\"requests\":{\"storage\":\"$NEW\"}}}}"
done
echo "chart $VERSION"
kubectl get pvc -n $NS -l $SEL -o custom-columns=NAME:.metadata.name,REQUEST:.spec.resources.requests.storage
```

Continue only when the chart version is printed and every REQUEST shows the new
size. Then delete the StatefulSet, leaving its pods and PVCs running, and let
`helm upgrade` recreate it with the new size:

```sh
kubectl delete statefulset $STS -n $NS --cascade=orphan
helm upgrade $RELEASE percona/pmm-ha -n $NS --version $VERSION --reuse-values \
  --set storage.size=$NEW
```

If `helm upgrade` fails, fix the cause and run it again: until it succeeds, the
pods have no controller, and an evicted pod is not recreated. The new StatefulSet
adopts the running pods without restarting them, so on a driver that leaves the
PVCs in `FileSystemResizePending`, delete the pods one at a time (`$STS-0`, then
`-1`, `-2`), waiting for each to be Ready.

For PMM Client, use `component=pmm-client`, `STS=<the PMM Server name>-client` and
`--set pmmClient.storage.size=$NEW`.

Lowering `dataRetentionDays` deletes everything older than the new window, see
[Grow the PVC together with retention](#grow-the-pvc-together-with-retention).
Query Analytics then drops whole daily partitions as the PMM pods restart, which
rewrites no data and frees ClickHouse space at once. VictoriaMetrics deletes old
data only as background merges reach it, so lowering retention slows vmstorage
growth but does not rescue a full volume. Retention does not touch PostgreSQL,
Keeper, the backup repository or ClickHouse's `system.*` log tables.

pgBackRest keeps every full backup and its WAL until you set
`pg-db.backups.pgbackrest.global.repo1-retention-full`, for example to `"2"`. The
value must be a string: pass it with `--set-string`, or quote it in your values
file. pgBackRest removes old backups only after the next backup succeeds, which a
full repository cannot take, so grow the repository first.

## Prerequisites

- **`allowVolumeExpansion: true`** on the storage class. Every sizing correction
  at this scale is a PVC expansion; without it the only fix is a reinstall.
- **`kubernetes.io/arch: amd64`** for the PMM and ClickHouse pods. Query
  Analytics requires SSE4.2 and PMM Server has no native ARM64 build, so on
  clusters with mixed or auto-provisioned nodes (Karpenter, EKS Auto Mode,
  Graviton pools) these pods must be pinned.

## Measuring your own install

Rather than trusting the constants above, read them off your own cluster once it
has a day of data. Against vmselect:

```promql
# Unique active series (divide by replicationFactor)
sum(vm_cache_entries{type="storage/hour_metric_ids"})

# Ingest rate, samples/second
sum(rate(vm_rows_inserted_total[10m]))

# Actual disk growth per day, replication and index included
sum(vm_data_size_bytes) - sum(vm_data_size_bytes offset 1d)

# Series contributed by a single node
count({node_name="<your-node>"})
```

Dividing the third query by the second gives your real bytes-per-sample. Feed
that back into the formula in place of `0.9` for a number specific to your
workload.

For Query Analytics, against ClickHouse:

```sql
SELECT formatReadableSize(sum(bytes_on_disk)) AS disk,
       sum(rows) AS nrows,
       round(sum(bytes_on_disk) / nullIf(sum(rows), 0), 1) AS bytes_per_row
FROM system.parts
WHERE active AND database = 'pmm' AND table = 'metrics';
```
