# Percona Monitoring and Management (PMM) High Availability

## Introduction

PMM HA is a high availability deployment of Percona Monitoring and Management (PMM), an open source database monitoring, observability and management tool. This chart provides a production-ready, scalable, and fault-tolerant PMM deployment with multiple replicas, load balancing, and operator-managed database backends.

**Important**: This chart works together with the `pmm-ha-dependencies` chart, which must be installed first to deploy the required Kubernetes operators.

Check more info here: https://docs.percona.com/percona-monitoring-and-management/index.html

## Architecture

PMM HA uses a **two-chart architecture**:

1. **pmm-ha-dependencies**: Installs Kubernetes operators (VictoriaMetrics, ClickHouse, PostgreSQL)
2. **pmm-ha** (this chart): Deploys PMM servers and creates operator-managed database resources

## High Availability Features

This PMM HA deployment provides the following high availability features:

- **Multiple PMM Server Replicas**: Deploy 3 PMM server instances for redundancy
- **HAProxy Load Balancing**: 3 HAProxy replicas spread one per node for traffic distribution
- **Operator-Managed ClickHouse Cluster**: Dedicated ClickHouse cluster with 3 replicas and ClickHouse Keeper (managed by Altinity ClickHouse Operator)
- **Operator-Managed VictoriaMetrics Cluster**: Distributed metrics storage with multiple replicas (managed by VictoriaMetrics Operator)
- **Operator-Managed PostgreSQL Cluster**: HA PostgreSQL cluster for Grafana metadata (managed by Percona PostgreSQL Operator)
- **Pod Anti-Affinity**: Ensures components are distributed across different nodes
- **Health Checks**: Comprehensive readiness and liveness probes
- **TLS/SSL Support**: Secure communication with configurable certificates

## Prerequisites

- Kubernetes 1.32+
- Helm 3.17.0+ — older versions assume a Kubernetes version below 1.32 when rendering without a
  cluster (`helm template`), so they reject the chart, and versions before 3.13.0 also ignore the
  `null` entries in `values.yaml` that keep the HAProxy stats port off the `pmm-ha-haproxy` Service
- PV provisioner support in the underlying infrastructure
- A StorageClass with `allowVolumeExpansion: true` — every capacity correction on
  a running install is a PVC expansion, which is impossible without it
- A StorageClass that applies the pod's `fsGroup` to new volumes, or creates them
  world-writable (as kind's and k3s's `local-path` does) - every PMM HA pod runs as a non-root
  user and writes its data through that group, see [Storage](#pod-security) under Pod security
- `amd64` nodes available for the PMM and ClickHouse pods — Query Analytics
  requires SSE4.2 and PMM Server has no native ARM64 build, so on clusters with
  mixed or auto-provisioned nodes (Karpenter, EKS Auto Mode, Graviton pools)
  those pods need `kubernetes.io/arch: amd64`
- **Required Kubernetes Operators** (must be installed BEFORE this chart):
  - Install via `pmm-ha-dependencies` chart (recommended), OR
  - Install manually (advanced):
    - VictoriaMetrics Operator (v0.67.3+)
    - Altinity ClickHouse Operator (v0.27.3+)
    - Percona PostgreSQL Operator (v3.1.0+)

## Sizing

The chart's resource defaults target roughly **100 monitored nodes** and need
about 17 CPU, 40Gi of memory and 465Gi of storage in requests — three workers of
8 vCPU / 32Gi.

Retention is the single largest lever on the footprint. `dataRetentionDays`
(30 days by default) sets it for metrics and Query Analytics alike, see
[Data retention](#data-retention). The default 50Gi vmstorage volume holds
roughly those 30 days at 100 nodes, so longer retention needs a larger volume.

For larger fleets:

```bash
helm install pmm-ha percona/pmm-ha -f examples/values-500-nodes.yaml
helm install pmm-ha percona/pmm-ha -f examples/values-1000-nodes.yaml
# OpenShift (restricted-v2 SCC), see "Installing on OpenShift"
helm install pmm-ha percona/pmm-ha -f examples/values-openshift.yaml
```

See [docs/SIZING.md](docs/SIZING.md) for the model behind these numbers, the
per-component tables, and how to measure the constants on your own install.

## Installing the Chart

PMM HA requires three Kubernetes operators to be installed before deployment. You can install them either:
- **Option A**: Using the `pmm-ha-dependencies` chart (recommended, simpler)
- **Option B**: Installing operators manually (advanced, more control)

### Option A: Install Using pmm-ha-dependencies Chart (Recommended)

#### Step 1: Install Operators

```sh
helm repo add percona https://percona.github.io/percona-helm-charts/
helm repo update

# Install the operators
helm install pmm-ha-operators percona/pmm-ha-dependencies --namespace pmm --create-namespace

# Wait for operators to be ready
kubectl wait --for=condition=ready pod -l app.kubernetes.io/name=victoria-metrics-operator -n pmm --timeout=300s
kubectl wait --for=condition=ready pod -l app.kubernetes.io/name=altinity-clickhouse-operator -n pmm --timeout=300s
kubectl wait --for=condition=ready pod -l app.kubernetes.io/name=pg-operator -n pmm --timeout=300s
```

#### Step 2: Install PMM HA

Once all operators are ready, install the chart:

```sh
# Install PMM HA
helm install pmm-ha percona/pmm-ha --namespace pmm
```

### Option B: Install Operators Manually (Advanced)

If you prefer to manage operators independently or need custom configurations:

#### Step 1: Install VictoriaMetrics Operator

```sh
helm repo add vm https://victoriametrics.github.io/helm-charts/
helm repo update

helm install victoria-metrics-operator vm/victoria-metrics-operator \
  --namespace pmm \
  --create-namespace \
  --set admissionWebhooks.enabled=true
```

#### Step 2: Install Altinity ClickHouse Operator

```sh
helm repo add altinity https://helm.altinity.com
helm repo update

helm install clickhouse-operator altinity/altinity-clickhouse-operator \
  --namespace pmm
```

#### Step 3: Install Percona PostgreSQL Operator

```sh
helm install postgres-operator percona/pg-operator \
  --namespace pmm
```

#### Step 4: Verify All Operators Are Ready

```sh
kubectl wait --for=condition=ready pod -l app.kubernetes.io/name=victoria-metrics-operator -n pmm --timeout=300s
kubectl wait --for=condition=ready pod -l app.kubernetes.io/name=altinity-clickhouse-operator -n pmm --timeout=300s
kubectl wait --for=condition=ready pod -l app.kubernetes.io/name=pg-operator -n pmm --timeout=300s
```

#### Step 5: Install PMM HA

```sh
helm install pmm-ha percona/pmm-ha --namespace pmm
```

The command deploys PMM HA on the Kubernetes cluster with the default high availability configuration. The [Parameters](#parameters) section lists the parameters that can be configured during installation.

> **Tip**: List all releases using `helm list`

> **Important**: For production deployments, you must create the `pmm-secret` manually before installation since `secret.create` is set to `false` by default. See the [Creating PMM Secret Manually](#creating-pmm-secret-manually) section for detailed examples.

### Installing into multiple namespaces

You can run more than one PMM-HA instance on the same cluster (e.g. a disaster-recovery /
restore target, or an isolated test instance). Install the operators **once** and give each
instance a distinct Helm release name — see
[Multi-namespace support](../pmm-ha-dependencies/README.md#multi-namespace-support) in the
`pmm-ha-dependencies` chart for the operator side and the release-name requirement.

This section covers the per-instance settings that are specific to the `pmm-ha` chart.

**Monitoring sub-charts.** `kube-state-metrics` and `prometheus-node-exporter` behave
differently here, so they need separate decisions:

1. **`prometheus-node-exporter` — disable on additional instances.** It uses host networking
   on port 9100, so only one set can run per node; a second DaemonSet's pods fail to start.
   Install it with the *first* instance only.
2. **`kube-state-metrics` — optional.** Its resources are named after the release, so a second
   instance can run its own copy without colliding. Keep it if you want object-state metrics in
   the secondary instance, or disable it to save a small Deployment.

Whatever you disable is simply not collected by that instance: each instance's vmagent scrapes
only its own namespace, so a secondary instance does **not** reuse the first's agents — those
metrics live only in the first instance's VictoriaMetrics. (Basic node/container metrics from
the `kubelet` and `cadvisor` scrape jobs are still collected either way, since those discover
nodes cluster-wide.) For a DR / restore target this is usually fine, since cluster-level metrics
aren't part of the restored data.

> **OpenShift**: with `nodeExporter.mode: openshift` (see [Using OpenShift's node exporter](#using-openshifts-node-exporter))
> the node-exporter scrape job targets the platform exporter in the `openshift-monitoring`
> namespace rather than the release namespace, so **every** instance still collects node metrics.
> Set that mode on each instance. In this mode `prometheus-node-exporter.enabled: false` is
> required on **every** instance — including the first — since the bundled DaemonSet would collide
> with OpenShift's platform node-exporter on host port 9100; the chart fails fast otherwise. The
> kube-state-metrics choice above is then the only one left.

```bash
# First instance (full stack, in namespace "pmm"):
kubectl create namespace pmm
# create the pmm-secret in this namespace first — see "Creating PMM Secret Manually"
helm install pmm-ha percona/pmm-ha -n pmm

# Additional instance (e.g. a restore/DR target in namespace "pmm-dr"):
#   - distinct release name (pmm-dr)
#   - node-exporter off (required: only one set can run per node)
#   - kube-state-metrics off (optional: drop this flag to keep object-state
#     metrics in this instance)
kubectl create namespace pmm-dr
# create the pmm-secret in pmm-dr too — see "Creating PMM Secret Manually"
helm install pmm-dr percona/pmm-ha -n pmm-dr \
  --set prometheus-node-exporter.enabled=false \
  --set kube-state-metrics.enabled=false
```

> **Note**: `helm install -n <namespace>` does not create the namespace. Create it first
> (as shown) so the `pmm-secret` can be created there before installing.

Per-namespace resources (PMM server, PostgreSQL, ClickHouse, VictoriaMetrics, HAProxy) are
namespaced and do not collide across namespaces. Remember the usual prerequisites in **each**
namespace: create the `pmm-secret` (see [Creating PMM Secret Manually](#creating-pmm-secret-manually))
before installing, and ensure the namespace has access to whatever backup storage you use.

## Backup and Restore

The chart ships a complete backup/restore solution for the whole PMM-HA installation
(PostgreSQL, ClickHouse, VictoriaMetrics, PMM `/srv`, and the PMM encryption key). The
orchestrator scripts are installed with the chart (mounted into the `backup-tools`
Deployment — no manual copying) and support two targets, selected via
`centralBackupStorage.mode`:

- **`s3`** (default): every component uploads directly to any S3-compatible object storage
  (AWS S3, MinIO, Ceph RGW, ...), authenticated with either static access keys (a
  Kubernetes Secret — works everywhere) or IRSA (AWS EKS only, keyless).
- **`shared`**: every component writes to a user-provided volume — any PVC, NFS export,
  or pre-created PV the cluster can mount (must be RWX on multi-node clusters). The chart
  never provisions cloud storage itself; AWS/EFS prerequisites are documented as manual
  steps.

Quick start (after configuring `centralBackupStorage` in values). Inside the backup-tools
pod the chart already exports the target and all S3 settings from your values, so no
`--target`/`--s3-*` flags are needed — pass them only to override for an ad-hoc run.
For the fuller copy-paste set — scheduling, running a backup or restore as a Job, a
cross-namespace DR restore, and what to check when something is wrong — see
[docs/pmm-backup.md §0 Quick Start](docs/pmm-backup.md#0-quick-start):

```bash
# Full backup
kubectl exec -n <namespace> deploy/<release>-backup-tools -- pmm-backup.sh backup

# List backups
kubectl exec -n <namespace> deploy/<release>-backup-tools -- pmm-backup.sh list

# Restore the latest backup (DESTRUCTIVE — scales PMM/VM down; see docs/pmm-backup.md §8)
kubectl exec -n <namespace> deploy/<release>-backup-tools -- pmm-backup.sh restore --backup-id latest --yes
```

> **Use a hostname, not an IP, as the PMM Public Address.** A restore into another install (DR)
> brings the source's Public Address with it. With a hostname you repoint DNS at the target;
> with an IP you have to update it after the restore in
> **Configuration > Settings > Advanced settings > Public address**.

Scheduled backups (Kubernetes CronJob, disabled by default — enable once the target is
configured; restore stays manual):

```yaml
centralBackupStorage:
  schedule:
    enabled: true
    cron: "0 2 * * *"     # daily at 02:00
    retentionDays: 7      # also applies to manual `pmm-backup.sh backup` runs
    # components: ["--skip-victoriametrics"]   # empty = all four
```

Each scheduled run is a Kubernetes **Job** that executes `pmm-backup.sh` directly — its
exit code is the Job status, `kubectl logs job/...` is the run log, and the pod carries
`karpenter.sh/do-not-disrupt` for exactly the run's lifetime (nothing pins a node once the
run ends). `concurrencyPolicy: Forbid` plus the orchestrator's per-component locks prevent
overlapping runs. The CronJob is rendered on every install with backups enabled (suspended when no schedule is
configured), so its jobTemplate is always available to clone: trigger the same run manually with
`kubectl create job --from=cronjob/<release>-backup manual-$(date +%s) -n <namespace>`;
for long restores use a Job too (see `examples/restore-job.yaml`) — see the *Scheduled
Backups* section of [docs/pmm-backup.md](docs/pmm-backup.md).

Full documentation:

- [docs/pmm-backup.md](docs/pmm-backup.md) — architecture, per-component backup
  methods, chart integration, IRSA setup, scheduling, metrics, CLI reference,
  operations guide, the restore flow (incl. cross-namespace / disaster-recovery
  restore and post-restore steps), and known limitations.

## Uninstalling the Chart

**IMPORTANT**: You must uninstall PMM HA first, then the operators. Uninstalling in the wrong order may leave orphaned resources.

### Step 1: Uninstall PMM HA

```sh
helm uninstall pmm-ha --namespace pmm
```

### Step 2: Wait for Resources to be Cleaned Up (Optional but Recommended)

Wait for operator-managed resources to be fully removed:

```sh
# Wait for VictoriaMetrics resources to be removed
kubectl wait --for=delete vmcluster -l app.kubernetes.io/instance=pmm-ha -n pmm --timeout=300s

# Wait for PostgreSQL resources to be removed
kubectl wait --for=delete postgrescluster -l app.kubernetes.io/instance=pmm-ha -n pmm --timeout=300s

# Wait for ClickHouse resources to be removed
kubectl wait --for=delete clickhouseinstallation -l app.kubernetes.io/instance=pmm-ha -n pmm --timeout=300s
```

### Step 3: Uninstall Operators

Choose the appropriate method based on how you installed the operators:

#### If Using pmm-ha-dependencies Chart:

```sh
helm uninstall pmm-ha-operators --namespace pmm
```

#### If Installed Operators Manually:

```sh
helm uninstall victoria-metrics-operator --namespace pmm
helm uninstall clickhouse-operator --namespace pmm
helm uninstall postgres-operator --namespace pmm
```

### Step 4: Clean Up CRDs (Optional)

**WARNING**: This will remove CRDs cluster-wide and delete ALL custom resources of these types in ALL namespaces! This action will cause permanent data loss.

Only do this if you're completely removing the operators and have no other deployments using them:

```sh
# Remove VictoriaMetrics CRDs
kubectl delete crds $(kubectl get crds -o name | grep victoriametrics)

# Remove ClickHouse CRDs
kubectl delete crds $(kubectl get crds -o name | grep clickhouse)

# Remove PostgreSQL Operator CRDs.
# Covers BOTH API groups: Operator 3.0.0 moved every Crunchy CRD from
# `postgres-operator.crunchydata.com` to `upstream.pgv2.percona.com`, so a cluster that ever
# ran 2.x carries both sets. Matching only "postgres-operator" or "perconapg" leaves the
# renamed CRDs (postgresclusters/pgupgrades/pgadmins/crunchybridgeclusters under
# upstream.pgv2.percona.com) behind, and a later "fresh" install then inherits them.
kubectl delete crds $(kubectl get crds -o name | grep -E "(postgres-operator\.crunchydata\.com|pgv2\.percona\.com)")
```

Verify nothing is left before reinstalling:

```sh
kubectl get crds | grep -E "victoriametrics|clickhouse|pgv2|crunchydata"   # expect no output
```

> **Warning**: This will remove all PMM data, including metrics, dashboards, and configuration. Make sure to backup any important data before uninstalling.

## Connecting Clients to PMM

### Service Endpoints

PMM HA provides the following service endpoints for clients to connect:

| Service | Description | Port |
|---------|-------------|------|
| `pmm-ha-haproxy` | **Recommended** - HAProxy load balancer that routes to the active PMM leader | `haproxy.containerPorts.https`, 443 by default (HTTPS) |
| `monitoring-service` | Headless service for direct PMM pod access (used internally) | 8443 (HTTPS) |
| `pmm-ha-haproxy-stats` | Headless service for the HAProxy stats page (`haproxy.monitoring.stats.uri`) and Prometheus exporter (`haproxy.monitoring.prometheus.path`), scraped by vmagent | `haproxy.monitoring.stats.port`, 1024 by default (HTTP) |

**For all external clients and Percona Operators, use `pmm-ha-haproxy` as the PMM server endpoint.**

The HAProxy port is not fixed: the Service publishes whatever `haproxy.containerPorts.https` is
set to, and the OpenShift overlay moves it to 8443 because `restricted-v2` cannot bind below 1024.
Substitute that port for 443 everywhere below if you changed it.

`pmm-ha-haproxy` publishes only that HTTPS port, so a `LoadBalancer` or `NodePort` service type
does not expose the HAProxy stats page, which has no authentication. (Helm 4 keeps the
subchart's ports 80 and 1024 on the Service when you pass no `haproxy` value at all, which means
the default `ClusterIP` type.) The page is read-only, and
like any metrics endpoint it remains readable by anything that can reach the HAProxy pod IPs. To
open it for debugging, port-forward to the stats Service and browse
`http://localhost:1024/stats`. The command and URL use the defaults; substitute your
`haproxy.monitoring.stats.port` and `haproxy.monitoring.stats.uri` if you changed them:

```sh
kubectl port-forward -n <namespace> svc/pmm-ha-haproxy-stats 1024
```

### Connecting PMM Clients

To connect a PMM client to the HA cluster:

```sh
# From within the Kubernetes cluster (use 8443 instead of 443 on OpenShift)
pmm-admin config --server-url=https://admin:<password>@pmm-ha-haproxy:443 --server-insecure-tls

# Or using the service token (recommended for automation)
pmm-admin config --server-url=https://service_token:<token>@pmm-ha-haproxy:443 --server-insecure-tls
```

### PostgreSQL Monitoring (Automatic)

When `pg-db.pmm.enabled: true` (default), PostgreSQL metrics are automatically pushed to PMM:

1. A **service account token** is automatically created in PMM by the `<release>-pmm-token-init-<hash>` Job
2. The token is stored in the `<release>-pg-db-pmm-secret` Kubernetes secret
3. PostgreSQL pods use this token to authenticate and push metrics to PMM via the `pmm-ha-haproxy` endpoint

No manual configuration is required - the Percona PostgreSQL Operator handles the integration automatically.

The Job creates that secret with `kubectl`, so Helm does not own it and `helm uninstall`
leaves it behind. On every run the Job checks whether the stored token still authenticates
and re-mints it if not, so a reinstall into a namespace that still holds the old secret
recovers on its own. If PostgreSQL monitoring is missing, check the `pmm-client` container
in a PostgreSQL pod: `Auth method is not service account token` means the token was rejected,
and the Job's log will say whether it re-minted. A probe that is inconclusive rather than
rejected - PMM unreachable, a 5xx, or a leader change mid-check - is not treated as a dead
token: the Job fails and retries instead of minting a second token behind the running pods.

The Job's name ends in a hash of its own pod template, so find it by label rather than by a
fixed name. The Job and its pods carry `app.kubernetes.io/component: pmm-token-init`:

```bash
kubectl get job -n <namespace> \
  -l app.kubernetes.io/instance=<release>,app.kubernetes.io/component=pmm-token-init
kubectl logs -n <namespace> \
  -l app.kubernetes.io/instance=<release>,app.kubernetes.io/component=pmm-token-init
```

Name the release as well as the component: a namespace can hold more than one release, and more
than one token-init pod can be running at once - Helm schedules the new Job before pruning the
old one, and a Job created by a revision that then failed is never pruned at all. That is
expected and safe. The secret, not the Job, decides which token is live, and the write to it is
what settles the race rather than a read taken beforehand: a pod creates the secret if it is
absent, and otherwise patches it under a `test` on the resourceVersion it read the token at, so
exactly one of two pods holding the same version lands its write. The pod whose write is
rejected re-reads, finds a token other than the one it meant to replace, revokes the token it
had minted and defers. A `withdrawing this one` line in a Job log is that happening, not an
error.

A Job's `spec.template` is immutable, so any chart change that touches the script or its
environment would otherwise fail `helm upgrade` with `spec.template: field is immutable` while
the previous Job still exists. With the hash in the name, Helm creates the new Job and prunes
the old one instead.

Upgrading from a chart version that used the old fixed `pg-pmm-secret` name: after the upgrade
the Job creates `<release>-pg-db-pmm-secret`, and the PostgreSQL operator needs a few minutes
to reconcile the new name into the instance StatefulSets. Leave `pg-pmm-secret` in place until
the PostgreSQL pods have restarted against the new secret, then delete it.

### Using Service Tokens for Automation

Service tokens are recommended for automated deployments and CI/CD pipelines. To retrieve the auto-generated PostgreSQL monitoring token:

```sh
kubectl get secret <release>-pg-db-pmm-secret -n <namespace> \
  -o jsonpath='{.data.PMM_SERVER_TOKEN}' | base64 -d
```

To create additional service tokens manually, see the [PMM documentation on service accounts](https://docs.percona.com/percona-monitoring-and-management/api/authentication.html).

### How client metrics reach VictoriaMetrics

PMM Clients push metrics with a `vmagent` that PMM Server configures for them. Starting with the PMM
Server release that pairs with this chart, PMM Server tells every client to write to the address the
client already uses, `https://<pmm-ha-haproxy>/victoriametrics/api/v1/write`, authenticated with the
VictoriaMetrics credentials from `pmm-secret`. HAProxy routes exactly that path to the in-cluster
`vmauth` service (`templates/haproxy-configmap.yaml`), so metric writes never pass through the PMM
Server pods, and clients outside the cluster can write although `vmauth` itself is not exposed.
Every other path, including VictoriaMetrics queries, keeps going to the PMM Server pods behind PMM's
own authentication. PMM Server's own agents, which run inside the pods, write to `vmauth` directly.

Consequences:

- The route lives in HAProxy, which is how PMM HA is exposed. The chart's `ingress.*` values are not a supported alternative for this deployment: they do not render against its single-port `service`, and an Ingress would send the write path to the PMM Server pods, which reject the VictoriaMetrics credential.
- The write endpoint is reachable wherever HAProxy is reachable (see [External access to PMM HA](#external-access-to-pmm-ha)) and is protected by HTTP basic auth with the shared VictoriaMetrics credentials. Revoking one client's write access means rotating that credential.
- Upgrading from a Technical Preview installation renames the VictoriaMetrics credential keys in `pmm-secret`. With `secret.create: false` (the default) the chart refuses to render until you rename them yourself, see [Creating PMM Secret Manually](#creating-pmm-secret-manually). With `secret.create: true` the chart writes a **new, randomly generated** credential under the new names: the Technical Preview value is not carried over. Anything outside the chart that authenticated to `vmauth` with the old credential (your own `vmagent`, a Grafana or Prometheus data source, a script) has to be pointed at the new one, which `kubectl get secret pmm-secret -n <namespace> -o jsonpath='{.data.PMM_HA_VM_PASSWORD}' | base64 --decode` prints. PMM HA is Technical Preview until the release that carries this change, so the credential is renamed and regenerated once here rather than carried forward.
- Upgrade this chart before upgrading PMM Server to a release that expects the route. A PMM Server that expects it, behind a chart without it, cannot deliver client metrics: the PMM Server pods reject every write with `401 Unauthorized`, because the VictoriaMetrics credential the clients present is not a PMM credential. A chart with the route, running an older PMM Server, is harmless: the older server still tells clients to write to `vmauth` directly, so clients outside the cluster cannot deliver metrics, which is the limitation this route removes.

## Parameters

### Percona Monitoring and Management (PMM) parameters

| Name                                 | Description                                                                                                                                                                                                                                   | Value                |
| ------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |----------------------|
| `image.repository`                   | PMM image repository                                                                                                                                                                                                                          | `percona/pmm-server` |
| `image.pullPolicy`                   | PMM image pull policy                                                                                                                                                                                                                         | `IfNotPresent`       |
| `image.tag`                          | PMM image tag (immutable tags are recommended)                                                                                                                                                                                                | `3.12.0`             |
| `image.imagePullSecrets`             | Global Docker registry secret names as an array                                                                                                                                                                                               | `[]`                 |
| `pmmEnv.PMM_ENABLE_UPDATES`             | Enable a periodic check for new PMM versions as well as ability to apply upgrades using the UI (need to be disabled in k8s environment as updates rolled with helm/container update)                                                        | `0`                  |
| `dataRetentionDays`                  | Data retention in whole days, applied to metrics and Query Analytics alike. The only way to set retention in HA. See [Data retention](#data-retention)                                                                                         | `30`                 |
| `pmmResources`                       | optional [Resources](https://kubernetes.io/docs/concepts/configuration/manage-resources-containers/) requested for [PMM container](https://docs.percona.com/percona-monitoring-and-management/setting-up/server/index.html#set-up-pmm-server) | `{requests: {memory: 4Gi, cpu: 2}, limits: {memory: 8Gi, cpu: 4}}` |
| `readyProbeConf.initialDelaySeconds` | Number of seconds after the container has started before readiness probes is initiated                                                                                                                                                        | `10`                 |
| `readyProbeConf.periodSeconds`       | How often (in seconds) to perform the probe                                                                                                                                                                                                   | `5`                  |
| `readyProbeConf.failureThreshold`    | When a probe fails, Kubernetes will try failureThreshold times before giving up                                                                                                                                                               | `6`                  |
| `startupProbeConf.initialDelaySeconds` | Number of seconds after the container has started before startup probes is initiated                                                                                                                                                          | `10`                 |
| `startupProbeConf.periodSeconds`     | How often (in seconds) to perform the probe                                                                                                                                                                                                   | `10`                 |
| `startupProbeConf.failureThreshold`  | When a probe fails, Kubernetes will try failureThreshold times before giving up                                                                                                                                                               | `90`                 |
| `startupProbeConf.timeoutSeconds`    | Number of seconds after which the probe times out                                                                                                                                                                                             | `10`                 |
| `livenessProbeConf.initialDelaySeconds` | Number of seconds after the container has started before liveness probes is initiated                                                                                                                                                         | `0`                  |
| `livenessProbeConf.periodSeconds`    | How often (in seconds) to perform the probe                                                                                                                                                                                                   | `10`                 |
| `livenessProbeConf.failureThreshold` | When a probe fails, Kubernetes will try failureThreshold times before giving up                                                                                                                                                               | `6`                  |
| `livenessProbeConf.timeoutSeconds`   | Number of seconds after which the probe times out                                                                                                                                                                                             | `10`                 |
| `logStreamer.enabled`                | Run a sidecar per entry in `logStreamer.logFiles` that tails the file to stdout, so `kubectl logs` can reach logs PMM writes to disk                                                                                                           | `false`              |
| `logStreamer.logFiles`               | Log file paths to stream. Each gets its own `log-streamer-<index>` container                                                                                                                                                                  | `[/srv/logs/pmm-managed.log, /srv/logs/qan-api2.log]` |


### PMM Client

| Name                                 | Description                                                      | Value                                                                                          |
| ------------------------------------ | ---------------------------------------------------------------- | ---------------------------------------------------------------------------------------------- |
| `pmmClient.replicas`                 | Number of PMM Client pods carrying the delegated monitoring      | `3`                                                                                            |
| `pmmClient.fsGroup`                  | Group that owns the PMM Client data volume. Ignored when `openshift` is `true` | `1002`                                                                                         |
| `pmmClient.image.repository`         | PMM Client image repository                                      | `percona/pmm-client`                                                                           |
| `pmmClient.image.pullPolicy`         | PMM Client image pull policy                                     | `IfNotPresent`                                                                                 |
| `pmmClient.image.tag`                | PMM Client image tag                                             | `3.12.0`                                                                                        |
| `pmmClient.forceRegistration`        | Register the Node even when one with the same name exists (WARNING: PMM Server may remove the existing Node and its configured Services) | `false`                                                                                        |
| `pmmClient.storage.size`             | Size of the volume holding the Agent identity and metrics buffer | `2Gi`                                                                                          |
| `pmmClient.storage.storageClassName` | Storage class of that volume, cluster default if empty           | `""`                                                                                           |
| `pmmClient.resources`                | Resources requested for the PMM Client container                 | `{"requests": {"memory": "200Mi", "cpu": "100m"}, "limits": {"memory": "1Gi", "cpu": "500m"}}` |
| `pmmClient.nodeSelector`             | Node labels for the PMM Client pods                              | `{}`                                                                                           |
| `pmmClient.tolerations`              | Tolerations for the PMM Client pods                              | `[]`                                                                                           |
| `pmmClient.affinity`                 | Affinity rules for the PMM Client pods                           | `{}`                                                                                           |


### Credentials as files

With `secret.usePasswordFiles: true`, the PMM Server container gets its credentials as files instead of environment variables:

- The chart mounts each credential from the Secret that holds it, read-only and in memory, at `/etc/pmm/secrets`, and points PMM Server at each file with its file variable, such as `PMM_ADMIN_PASSWORD_FILE`. `secret.secretKeys` names the keys of the `secret.name` Secret that PMM Server reads. Change them only for a Secret you created: the Secret that the chart creates always uses the defaults. The chart's other components read the default key names: VictoriaMetrics, PostgreSQL, ClickHouse and, with `pg-db.pmm.enabled`, the Job that creates the PMM token for PostgreSQL monitoring, which signs in with `PMM_ADMIN_PASSWORD`, and the PMM Client, which registers with `PMM_ADMIN_PASSWORD`. Keep those keys in the Secret, and give a key you rename the same value as its default key: otherwise PMM Server and the other component use different passwords.
- The files have mode 0440, so only root and the pod's group can read them. PMM Server runs with group 0 unless you set `podSecurityContext.runAsGroup`. If you set another group there, keep `podSecurityContext.fsGroup` set, as it is by default: without it, PMM Server can't read the files and the pod doesn't start. On OpenShift the cluster sets the group.
- The Secret's keys no longer reach the PMM Server container as environment variables. Map each Grafana setting that holds a secret, such as the OAuth client secret or the SMTP password, to the key that holds it in `secret.secretKeys.grafanaSettings`. The chart mounts each key at `/etc/pmm/grafana-secrets/<setting>` and sets the setting to a `$__file{}` reference to that file:

  ```yaml
  secret:
    usePasswordFiles: true
    secretKeys:
      grafanaSettings:
        GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET: oauth-client-secret
        GF_SMTP_PASSWORD: smtp-password
  pmmEnv:
    GF_AUTH_GENERIC_OAUTH_CLIENT_ID: pmm
    GF_SMTP_USER: pmm@example.com
  ```

  Settings that aren't secrets, such as the OAuth client ID, stay in `pmmEnv`. `grafanaSettings` takes only Grafana settings (`GF_*`), and not the admin password, Grafana's secret key or its database password, which PMM Server passes to Grafana itself. With the Secret that the chart creates, map only `GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET: GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET`, from `secret.GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET`.

  When the file reaches the pod another way, set the setting in `pmmEnv` as a `$__file{}` reference to it, for example `GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET: $__file{/etc/pmm/oauth/client-secret}` with a Secret mounted through `extraVolumes` and `extraVolumeMounts`.
- If your Secret holds Grafana's secret key, for example under `GF_SECURITY_SECRET_KEY`, name that key in `secret.secretKeys.grafanaSecretKeyKey`. Otherwise the key no longer reaches Grafana, which then can't read the data source and contact point secrets it has stored.
- The chart stops the install or upgrade in these cases:
    - `pmmEnv` sets a credential as an environment variable.
    - `pmmEnv.GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET` holds the client secret itself rather than a `$__file{}` reference.
    - `secret.secretKeys.grafanaSettings` names a setting that Grafana doesn't read (upper-case `GF_<SECTION>_<KEY>`), that PMM Server passes to Grafana itself, or that the chart sets itself (the OAuth client ID, `GF_DATABASE_TYPE`, `_HOST`, `_NAME`, `_USER`), has an empty key, names a setting that `pmmEnv` also sets, is set without `secret.usePasswordFiles`, or, with `secret.create: true`, maps anything but the OAuth client secret, or maps it while the chart's Secret doesn't hold it.
    - `pmmEnv` sets the file variable of a credential that the chart mounts, such as `PMM_ADMIN_PASSWORD_FILE`. The chart sets that variable itself and its value wins, so the file you name would never be read. Only `PMM_GRAFANA_SECRET_KEY_FILE` is yours to set, while `secret.secretKeys.grafanaSecretKeyKey` is empty.
    - The Secret lacks a key that `secret.secretKeys` or `secret.secretKeys.grafanaSettings` names.
    - `secret.secretKeys` names another key than the Secret that the chart creates (`secret.create: true`) uses, or names a key for Grafana's secret key, which that Secret doesn't hold.
    - The Secret has a `GF_SECURITY_SECRET_KEY` key and `secret.secretKeys.grafanaSecretKeyKey` is empty.
    - A Secret you created holds other keys that reached PMM Server as environment variables, such as `GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET`. The message lists them. Map each Grafana secret in `secret.secretKeys.grafanaSettings`, set each plain setting in `pmmEnv`, or remove the key from the Secret if PMM Server doesn't need it. The chart's own Secret can hold the OAuth client secret (`secret.GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET`): the chart refuses it the same way until `secret.secretKeys.grafanaSettings` maps it or `pmmEnv` passes it as a file reference. If Grafana doesn't use OAuth, the message gives the `kubectl patch` command that removes the key the chart keeps in its Secret.
    - `image.tag` is a PMM Server version before 3.12.0.

  The checks of a Secret you created need access to the cluster, so `helm template` and `offlineRender.enabled` skip them.

  The chart compares `image.tag` only when it starts with a version number, such as `3.12.0` or `3.12`. It can't check any other tag, such as `3`, `latest` or one of your own: make sure that image is PMM Server 3.12.0 or later. An earlier version starts and reports ready, but its requests to VictoriaMetrics fail with 401.

PMM Server reads the files when it starts. Restart it after you change a credential: `kubectl rollout restart statefulset <name>`.

Switching to files doesn't change the credentials or remove the copies made while they were environment variables. To retire those, change the credentials after you switch.

### PMM secrets

| Name                  | Description                                                                                                                                                                        | Value        |
| --------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------ |
| `secret.name`         | Defines the name of the k8s secret that holds passwords and other secrets                                                                                                          | `pmm-secret` |
| `secret.annotations`  | Defines the annotations of the k8s secret that holds passwords and other secrets                                                                                                   | `{}`         |
| `secret.create`       | If true then secret will be generated by Helm chart. Otherwise it is expected to be created by user and all of its keys will be mounted as env vars.                                                                               | `false`       |
| `secret.requireExisting` | Fail the render when `secret.create` is false and the Secret is not in the cluster. Set to `false` for offline renders (`helm template`, `helm lint`, policy scans in CI), where `lookup` cannot reach a cluster; the two PostgreSQL credential Secrets derived from it are then left out of the render. | `true`       |
| `offlineRender.enabled` | Render without reading the cluster, so the output of `helm template` is complete, identical on every render and safe to apply: for Argo CD and other `helm template` consumers. Unlike `secret.requireExisting=false`, which only lets lint and scans through, this renders something you can apply. See "Deploying with Argo CD". | `false` |
| `secret.pmm_password` | Initial PMM password - it changes only on the first deployment, ignored if PMM was already provisioned. Only used when secret.create is true; with a manually created secret the PMM_ADMIN_PASSWORD key is required instead. | `""`         |
| `secret.usePasswordFiles` | Give PMM Server its credentials as files mounted from the Secrets that hold them instead of environment variables. Needs PMM Server 3.12.0 or later. See "Credentials as files". | `false` |
| `secret.secretKeys.adminPasswordKey` | Key that holds the PMM admin password. Read only with `secret.usePasswordFiles`. | `PMM_ADMIN_PASSWORD` |
| `secret.secretKeys.grafanaSecretKeyKey` | Key that holds Grafana's secret key. Set it only with `secret.usePasswordFiles`. When empty, the chart mounts no file for Grafana's secret key. | `""` |
| `secret.secretKeys.postgresPasswordKey` | Key that holds the password of PMM Server's PostgreSQL user. Read only with `secret.usePasswordFiles`, and not with `offlineRender.enabled`. | `PG_PASSWORD` |
| `secret.secretKeys.grafanaDbPasswordKey` | Key that holds the password of Grafana's PostgreSQL user. Read only with `secret.usePasswordFiles`, and not with `offlineRender.enabled`. | `GF_PASSWORD` |
| `secret.secretKeys.clickhousePasswordKey` | Key that holds the ClickHouse password. Read only with `secret.usePasswordFiles`. | `PMM_CLICKHOUSE_PASSWORD` |
| `secret.secretKeys.clickhouseDatasourcePasswordKey` | Key that holds the password of the read-only ClickHouse user of the Grafana data source. Read only with `secret.usePasswordFiles` and `offlineRender.enabled`. | `PMM_CLICKHOUSE_DATASOURCE_PASSWORD` |
| `secret.secretKeys.grafanaSettings` | Grafana settings that hold a secret, such as `GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET`, each mapped to the key in the Secret that holds it. Set it only with `secret.usePasswordFiles`. See "Credentials as files". | `{}` |
| `secret.secretKeys.vmPasswordKey` | Key that holds the VictoriaMetrics password. Read only with `secret.usePasswordFiles`. | `PMM_HA_VM_PASSWORD` |
| `certs`               | Optional certificates, if not provided PMM would use generated self-signed certificates,                                                                                           | `{}`         |


### PMM network configuration

| Name                              | Description                                                                                                                                    | Value                 |
| --------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------- | --------------------- |
| `replicas`                        | Number of PMM server replicas. Must be an odd number and no greater than `maxReplicas`; the chart fails the render otherwise                    | `3`                   |
| `maxReplicas`                     | HAProxy `server-template` slots, and therefore the ceiling on `replicas`. Raising it also needs an HAProxy restart                              | `10`                  |
| `service.name`                    | Service name that is dns name monitoring services would send data to. `monitoring-service` used by default by pmm-client in Percona operators. | `monitoring-service`  |
| `service.type`                    | Kubernetes Service type                                                                                                                        | `ClusterIP`            |
| `service.ports[0].port`           | https port number                                                                                                                              | `8443`                 |
| `service.ports[0].targetPort`     | target port to map for statefulset and ingress                                                                                                 | `https`               |
| `service.ports[0].protocol`       | protocol for https                                                                                                                             | `TCP`                 |
| `service.ports[0].name`           | port name                                                                                                                                      | `https`               |
| `ingress.enabled`                 | -- Enable ingress controller resource                                                                                                          | `false`               |
| `ingress.nginxInc`                | -- Using ingress controller from NGINX Inc                                                                                                     | `false`               |
| `ingress.annotations`             | -- Ingress annotations configuration                                                                                                           | `{}`                  |
| `ingress.community.annotations`   | -- Ingress annotations configuration for community managed ingress (nginxInc = false)                                                          | `{}`                  |
| `ingress.ingressClassName`        | -- Sets the ingress controller class name to use.                                                                                              | `""`                  |
| `ingress.hosts[0].host`           | hostname                                                                                                                                       | `chart-example.local` |
| `ingress.hosts[0].paths`          | path mapping                                                                                                                                   | `[]`                  |
| `ingress.pathType`                | -- How ingress paths should be treated.                                                                                                        | `Prefix`              |
| `ingress.tls`                     | -- Ingress TLS configuration                                                                                                                   | `[]`                  |


### HAProxy external access configuration

| Name                          | Description                                                                                                     | Value       |
| ----------------------------- | --------------------------------------------------------------------------------------------------------------- | ----------- |
| `haproxy.service.type`        | Service type for HAProxy: ClusterIP (internal), LoadBalancer (external via LB), or NodePort (external via node) | `ClusterIP` |
| `haproxy.service.annotations` | Service annotations (add cloud-specific annotations as needed)                                                   | `{}`        |
| `haproxy.containerPorts.https` | Port HAProxy binds for PMM traffic; the Service publishes the same port. Must be above 1024 on OpenShift        | `443`       |
| `haproxy.containerPorts.http` | Unset: nothing listens on it                                                                                     | `nil`       |
| `haproxy.containerPorts.stat` | Unset so a LoadBalancer or NodePort Service does not publish the stats page; vmagent reaches it through `pmm-ha-haproxy-stats` | `nil`       |
| `haproxy.bufsize`             | HAProxy `tune.bufsize` in bytes: the largest request header block accepted. Keep it above the pmm-server nginx 64 KiB header limit | `131072`    |


### HAProxy TLS certificate

HAProxy always terminates TLS. By default the chart generates a self-signed certificate, stores it in the Secret `haproxy-tls-secret`, and HAProxy mounts that Secret.

| Name                    | Description                                                                                                     | Value       |
| ----------------------- | --------------------------------------------------------------------------------------------------------------- | ----------- |
| `tls.existingTLSSecret` | Name of a `kubernetes.io/tls` Secret with your certificate, in the release namespace. The chart copies it into `tls.pemSecretName` in the format HAProxy reads. Not used with `tls.manualSecret`. Without it, `offlineRender.enabled` refuses this value | `""` |
| `tls.manualSecret`      | Set to `true` to create the Secret `tls.pemSecretName` yourself. The chart then creates no certificate Secret   | `false`     |
| `tls.pemSecretName`     | Name of the certificate Secret. For a custom name, set `haproxy.mountedSecrets` too, as shown below             | `haproxy-tls-secret` |
| `tls.secretFormat`      | Format of a Secret that you create: `pem` (one key, `pmm.pem`, with the certificate followed by the key) or `kubernetes.io/tls` (`tls.crt` and `tls.key`). `kubernetes.io/tls` needs `tls.manualSecret` or `offlineRender.enabled` | `pem` |
| `tls.cn`                | Common name of the generated certificate                                                                        | `pmm.local` |
| `tls.dnsNames`          | DNS names of the generated certificate                                                                          | `["pmm.local", "*.pmm.local", "localhost"]` |
| `tls.validityDays`      | Days the generated certificate is valid                                                                         | `1825`      |
| `tls.forceRegenerate`   | Change this number to generate the certificate again, or to copy `tls.existingTLSSecret` again                  | `0`         |

To use your own certificate, set `tls.existingTLSSecret` and keep the other values at their defaults.

To give the certificate Secret another name, set the name in `tls.pemSecretName` and in `haproxy.mountedSecrets`. The chart fails the render when HAProxy doesn't mount the Secret that a custom `tls.pemSecretName` names. Set the whole entry, because Helm replaces lists:

```yaml
tls:
  pemSecretName: pmm-ha-pem
haproxy:
  mountedSecrets:
    - volumeName: ssl-certificate
      secretName: pmm-ha-pem
      mountPath: /etc/haproxy/certs
```

To have HAProxy mount a `kubernetes.io/tls` Secret that you create, for example with cert-manager, also set `tls.manualSecret` and `tls.secretFormat`:

```yaml
tls:
  manualSecret: true
  secretFormat: kubernetes.io/tls
  pemSecretName: my-cert
haproxy:
  mountedSecrets:
    - volumeName: ssl-certificate
      secretName: my-cert
      mountPath: /etc/haproxy/certs
```

**Before you upgrade to chart 1.10.1 or later:** `haproxy.enabled` and `tls.enabled` are removed, because PMM HA can't run without HAProxy and its certificate. The chart fails the render if either is `false`. If you set one of them to `false` and created `haproxy-tls-secret` yourself, also set `tls.manualSecret: true`.

Deleting the setting from your values file isn't enough when you upgrade with `--reuse-values` or `--reset-then-reuse-values`, because Helm keeps the old value in the release. Set it to `true` instead, which the chart accepts. Replace `<chart-version>` with the version you upgrade to, because Helm otherwise picks the newest chart in the repository:

```sh
helm upgrade pmm-ha percona/pmm-ha --namespace pmm --version <chart-version> --reset-then-reuse-values --set haproxy.enabled=true --set tls.enabled=true
```


### Data-plane version pins

The chart pins the version of every bundled data store explicitly. Left unpinned, these are
inherited from the operator or the `pg-db` subchart, so bumping an operator dependency would
also move the database or the metrics engine with no visible diff in this chart.

| Name                        | Description                                                                                                   | Value                                                          |
| --------------------------- | ------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------- |
| `victoriaMetrics.version`   | VictoriaMetrics version for VMCluster, VMAgent and VMAuth. Empty string inherits the operator's built-in default | `v1.151.0`                                                     |
| `clickhouse.image.tag`      | ClickHouse server image tag. Stay on the `altinitystable` line, not `altinityantalya`. **Before upgrading from 25.x, take a backup: 25.x cannot read parts written by 26.3, so downgrading requires restoring a pre-upgrade backup; `helm rollback` alone is not sufficient.** | `26.3.60.10002.altinitystable-alpine` |
| `clickhouse.keeper.image.tag` | ClickHouse Keeper image tag. Must track the ClickHouse server release above                                  | `26.3.62.3`                                                    |
| `pg-db.postgresVersion`     | PostgreSQL major version                                                                                      | `18`                                                           |
| `pg-db.image`               | PostgreSQL server image                                                                                       | `docker.io/percona/percona-distribution-postgresql:18.6.1-1`   |
| `pg-db.crVersion`           | PerconaPGCluster CR version. Must track the installed `pg-operator` version                                   | `3.1.0`                                                        |

Two things to know before changing these:

- **ClickHouse server and Keeper come from different repositories** (`altinity/clickhouse-server`
  rebuilds vs upstream `clickhouse/clickhouse-keeper`), so "latest" resolves differently for
  each. Move them together, onto the same upstream ClickHouse release.
- **VictoriaMetrics storage upgrades are one-way**, and changing `pg-db.postgresVersion` on an
  existing cluster is a major upgrade needing the operator's `PerconaPGUpgrade` flow - not an
  in-place edit.

### PMM storage configuration

| Name                       | Description                                                                                                                                                                             | Value         |
| -------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------- |
| `storage.name`             | name of PVC                                                                                                                                                                             | `pmm-storage` |
| `storage.storageClassName` | optional PMM data Persistent Volume Storage Class                                                                                                                                       | `""`          |
| `storage.size`             | size of storage [depends](https://docs.percona.com/percona-monitoring-and-management/setting-up/server/index.html#set-up-pmm-server) on number of monitored services and data retention. See [docs/SIZING.md](docs/SIZING.md) | `40Gi`        |
| `storage.dataSource`       | VolumeSnapshot to start from                                                                                                                                                            | `{}`          |
| `storage.selector`         | select existing PersistentVolume                                                                                                                                                        | `{}`          |


### PMM kubernetes configurations

| Name                         | Description                                                                                                         | Value                 |
| ---------------------------- | ------------------------------------------------------------------------------------------------------------------- | --------------------- |
| `clickhouse.keeper.replicasCount` | Number of ClickHouse Keeper nodes. Must be an odd value from 1 to 9; the chart fails the render otherwise | `3` |
| `nameOverride`               | String to partially override common.names.fullname template with a string (will prepend the release name)           | `""`                  |
| `extraLabels`                | Labels to add to all deployed objects                                                                               | `{}`                  |
| `serviceAccount.create`      | Specifies whether a ServiceAccount should be created                                                                | `true`                |
| `serviceAccount.annotations` | Annotations for service account. Evaluated as a template. Only used if `create` is `true`.                          | `{}`                  |
| `serviceAccount.name`        | Name of the service account to use. If not set and create is true, a name is generated using the fullname template. | `pmm-service-account` |
| `serviceAccount.automountServiceAccountToken` | Mount the ServiceAccount token into the PMM Server pods. PMM Server never calls the Kubernetes API. | `false`               |
| `podAnnotations`             | Pod annotations                                                                                                     | `{}`                  |
| `podSecurityContext`         | Pod Security Context of the PMM Server pods, see [Pod security parameters](#pod-security-parameters). `runAsUser`/`runAsGroup`/`fsGroup` are dropped when `openshift` is `true` | see below             |
| `openshift`                  | Set to `true` on OpenShift so the cluster assigns the uid/fsGroup. Requires the rest of `examples/values-openshift.yaml` | `false`               |
| `securityContext`            | Container Security Context of the PMM Server container, its init containers and the log-streamer sidecars, see below | see below             |
| `logStreamer.image.repository` | Image for the optional log-streaming sidecars (needs `/bin/sh` and `tail`)                                        | `busybox`             |
| `logStreamer.image.tag`      | Pinned tag of that image                                                                                            | `1.37.0`              |
| `nodeSelector`               | Node labels for pod assignment                                                                                      | `{}`                  |
| `tolerations`                | Tolerations for pod assignment                                                                                      | `[]`                  |
| `extraVolumes`               | Additional volumes to add to the PMM Server pods                                                                    | `[]`                  |
| `extraVolumeMounts`          | Additional volumeMounts for the PMM Server container                                                                | `[]`                  |
| `affinity`                   | Affinity for the PMM Server pods. The default spreads the replicas across nodes; setting this **replaces** that rule, so re-state the anti-affinity if you override it | `{podAntiAffinity: preferred, one PMM pod per node}` |


### Pod security parameters

The defaults below satisfy the `restricted` [Pod Security Standard](https://kubernetes.io/docs/concepts/security/pod-security-standards/)
for everything the chart deploys. [Pod security](#pod-security) explains what they do and what
to change on OpenShift.

| Name                                    | Description                                                                                                         | Value                                                                                   |
| --------------------------------------- | ------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------- |
| `podSecurityContext`                    | PMM Server pods                                                                                                     | `runAsUser: 1000`, `runAsNonRoot: true`, `fsGroup: 1000`, RuntimeDefault seccomp        |
| `securityContext`                       | PMM Server container, its init containers and the log-streamer sidecars. `readOnlyRootFilesystem` must stay `false`, see [Pod security](#pod-security) | `allowPrivilegeEscalation: false`, drop `ALL`, `readOnlyRootFilesystem: false`          |
| `pmmClient.podSecurityContext`          | PMM Client pods; the group comes from `pmmClient.fsGroup` (`1002`)                                                  | `runAsUser: 1002`, `runAsNonRoot: true`, RuntimeDefault seccomp                         |
| `pmmClient.securityContext`             | PMM Client containers                                                                                               | `allowPrivilegeEscalation: false`, drop `ALL`                                           |
| `haproxy.podSecurityContext`            | HAProxy pods. The sysctl lets uid 1000 bind port 443                                                                | `runAsUser: 1000`, `runAsNonRoot: true`, RuntimeDefault seccomp, `net.ipv4.ip_unprivileged_port_start=0` |
| `haproxy.securityContext`               | HAProxy container (`enabled: true` is how the subchart switches it on)                                              | `allowPrivilegeEscalation: false`, drop `ALL`, `readOnlyRootFilesystem: true`           |
| `haproxy.serviceAccount.automountServiceAccountToken` | HAProxy never calls the Kubernetes API                                                                 | `false`                                                                                 |
| `clickhouse.podSecurityContext`         | ClickHouse server pods                                                                                              | `runAsUser`/`runAsGroup`/`fsGroup: 101`, `fsGroupChangePolicy: OnRootMismatch`, `runAsNonRoot: true`, RuntimeDefault seccomp |
| `clickhouse.securityContext`            | ClickHouse server container. Logs and `/tmp` live on emptyDirs                                                      | `allowPrivilegeEscalation: false`, drop `ALL`, `readOnlyRootFilesystem: true`           |
| `clickhouse.keeper.podSecurityContext`  | ClickHouse Keeper pods                                                                                              | as `clickhouse.podSecurityContext`                                                      |
| `clickhouse.keeper.securityContext`     | Keeper container. Keeper rewrites its preprocessed config under `/etc`, so its root filesystem stays writable       | `allowPrivilegeEscalation: false`, drop `ALL`, `readOnlyRootFilesystem: false`          |
| `victoriaMetrics.useStrictSecurity`     | Have the operator run vmagent, vmauth and the VMCluster pods as 65534 with dropped capabilities, seccomp and a read-only root filesystem | `true`                                                             |
| `jobs.podSecurityContext`               | Helper Jobs (`pmm-secret-init-job`, `pmm-token-init`)                                                               | `runAsUser: 65534`, `runAsNonRoot: true`, RuntimeDefault seccomp                        |
| `jobs.securityContext`                  | Helper Job containers                                                                                               | `allowPrivilegeEscalation: false`, drop `ALL`, `readOnlyRootFilesystem: true`           |
| `kubectl.image.repository`              | kubectl image used by the helper Jobs                                                                               | `alpine/kubectl`                                                                        |
| `kubectl.image.tag`                     | Pinned tag of that image                                                                                            | `1.35.0`                                                                                |
| `victoriaMetrics.vmagent.scrapeApiserver` | Scrape the Kubernetes apiserver; also creates a Role and RoleBinding in `default`, where its endpoints live. `false` where the release may not touch `default` (e.g. an Argo CD project) | `true` |
| `victoriaMetrics.vmagent.rbac.create`  | Give vmagent its own ServiceAccount and the RBAC its scrape jobs need; with `false` the operator creates them and kubelet/cAdvisor scraping gets 403 | `true` |
| `victoriaMetrics.vmagent.rbac.extraClusterRules` | Rules appended to vmagent's ClusterRole, for `scrapeConfigs` that discover outside the release namespace | `[]` |
| `victoriaMetrics.vmagent.rbac.extraRules` | Rules appended to vmagent's Role in the release namespace | `[]` |
| `pgDbPmmSidecarPatched`                 | Acknowledge the manual security-context patch for the PostgreSQL PMM sidecar, which lets the chart install into a `restricted` namespace (see [Pod security](#pod-security)) | `false` |

### Node exporter source parameters

| Name                | Description                                                                               | Value      |
| ------------------- | ----------------------------------------------------------------------------------------- | ---------- |
| `nodeExporter.mode` | Node metrics source: `internal` (deploy + scrape prometheus-node-exporter) or `openshift` | `internal` |

### Backup and restore parameters

See [Backup and Restore](#backup-and-restore) and [docs/pmm-backup.md](docs/pmm-backup.md). Comments in [values.yaml](values.yaml) carry the details.

| Name | Description | Value |
| ---- | ----------- | ----- |
| `centralBackupStorage.enabled` | Enable the backup infrastructure (backup-tools Deployment, sidecars, CronJob) | `false` |
| `centralBackupStorage.mode` | Backup target: `s3` (any S3-compatible store) or `shared` (RWX/NFS volume) | `s3` |
| `centralBackupStorage.sharedMountPath` | Mount path of the shared volume inside the component pods (`shared` mode) | `/central` |
| `centralBackupStorage.s3.bucket` | Bucket name, required in `s3` mode | `""` |
| `centralBackupStorage.s3.region` | Bucket region | `us-east-1` |
| `centralBackupStorage.s3.endpoint` | Endpoint URL for S3-compatible stores; empty for AWS | `""` |
| `centralBackupStorage.s3.provider` | rclone S3 provider (`AWS`, `Minio`, `Ceph`, `Other`, ...) | `AWS` |
| `centralBackupStorage.s3.prefix` | Key prefix under `<namespace>/`; empty means the release name | `""` |
| `centralBackupStorage.s3.existingSecret` | Secret with static S3 keys (inherited by the ClickHouse and VictoriaMetrics sidecars) | `""` |
| `centralBackupStorage.s3.existingSecretKeys.accessKey` | Key of the access key inside `existingSecret` | `access-key` |
| `centralBackupStorage.s3.existingSecretKeys.secretKey` | Key of the secret key inside `existingSecret` | `secret-key` |
| `centralBackupStorage.s3.irsaRoleArn` | IAM role for IRSA (AWS EKS, keyless) | `""` |
| `centralBackupStorage.s3.serviceAccountName` | Name of the S3 ServiceAccount; empty means `<release>-backup-s3` | `""` |
| `centralBackupStorage.s3.serviceAccountAnnotations` | Extra annotations for the IRSA ServiceAccounts | `{}` |
| `centralBackupStorage.client.image` | rclone image for the PMM backup sidecar and restore pods | `docker.io/rclone/rclone:1.74.3` |
| `centralBackupStorage.tools.image` | backup-tools image (kubectl, jq, rclone) | `docker.io/tigercomputing/cloud-tools:20260831175138` |
| `centralBackupStorage.tools.imagePullSecrets` | Pull secrets for the backup pods only | `[]` |
| `centralBackupStorage.tools.resources` | Resources for backup-tools and the backup/restore Jobs | `{requests: {cpu: 100m, memory: 128Mi}, limits: {cpu: 500m, memory: 512Mi}}` |
| `centralBackupStorage.tools.restorePodResources` | Resources for the temporary restore pods (vmrestore, /srv extract); empty = `tools.resources` | `{requests: {cpu: 100m, memory: 256Mi}, limits: {cpu: "2", memory: 2Gi}}` |
| `centralBackupStorage.tools.podSecurityContext` | Pod securityContext of backup-tools and the backup/restore Jobs | `{runAsNonRoot: true, runAsUser: 65534, fsGroup: 65534, fsGroupChangePolicy: OnRootMismatch, seccompProfile: {type: RuntimeDefault}}` |
| `centralBackupStorage.tools.securityContext` | Container securityContext of the same pods | `{allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}` |
| `centralBackupStorage.storageSize` | Size of the chart-created central PVC | `100Gi` |
| `centralBackupStorage.storageClassName` | Storage class of the central PVC | `""` |
| `centralBackupStorage.accessMode` | Access mode of the central volume (declare `ReadWriteMany` for an RWX `existingClaim`) | `""` |
| `centralBackupStorage.existingClaim` | Use a pre-created PVC instead of a chart-created one | `""` |
| `centralBackupStorage.volumeName` | Bind the chart-created PVC to a pre-created PV | `""` |
| `centralBackupStorage.mountPath` | Mount path of the central volume in backup-tools and the Jobs | `/backups` |
| `centralBackupStorage.schedule.enabled` | Run scheduled backups (the CronJob always exists, suspended when false) | `false` |
| `centralBackupStorage.schedule.cron` | Cron expression (cluster timezone) | `0 2 * * *` |
| `centralBackupStorage.schedule.retentionDays` | Prune backups older than N days (manual runs too) | `7` |
| `centralBackupStorage.schedule.components` | Components to back up; empty means all | `[]` |
| `centralBackupStorage.schedule.extraArgs` | Extra arguments for `pmm-backup.sh backup` | `[]` |
| `centralBackupStorage.schedule.startingDeadlineSeconds` | Skip a run that cannot start within N seconds | `600` |
| `centralBackupStorage.schedule.terminationGracePeriodSeconds` | Time a run gets to release its locks on TERM | `300` |
| `centralBackupStorage.schedule.backoffLimit` | Retries for a failed run | `1` |
| `centralBackupStorage.schedule.ttlSecondsAfterFinished` | Delete finished Jobs after N seconds | `604800` |
| `centralBackupStorage.schedule.activeDeadlineSeconds` | Hard cap on one run; must exceed the real backup duration | `21600` |
| `centralBackupStorage.schedule.successfulJobsHistoryLimit` | Succeeded Jobs kept | `3` |
| `centralBackupStorage.schedule.failedJobsHistoryLimit` | Failed Jobs kept | `3` |
| `clickhouse.backup.enabled` | Run the clickhouse-backup sidecar (needs `centralBackupStorage.enabled`, which requires it to stay `true`) | `true` |
| `clickhouse.backup.image` | clickhouse-backup image | `altinity/clickhouse-backup:2.8.0` |
| `clickhouse.backup.resources` | Resources for the clickhouse-backup sidecar | `{requests: {cpu: 100m, memory: 128Mi}, limits: {cpu: 500m, memory: 512Mi}}` |
| `clickhouse.backup.securityContext` | Container securityContext of the clickhouse-backup sidecar | `{allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}` |
| `clickhouse.backup.keepLocal` | Local (hardlink) backups kept per replica | `1` |
| `clickhouse.backup.keepRemote` | Remote backups clickhouse-backup keeps itself; keep `0` so the orchestrator owns retention | `0` |
| `clickhouse.backup.s3` | ClickHouse-only S3 overrides; empty fields inherit `centralBackupStorage.s3` | see values.yaml |
| `victoriaMetrics.vmstorage.backup.enabled` | Run the vmbackup sidecar (needs `centralBackupStorage.enabled`, which requires it to stay `true`) | `true` |
| `victoriaMetrics.vmstorage.backup.image` | vmbackup image | `victoriametrics/vmbackup:v1.151.0` |
| `victoriaMetrics.vmstorage.backup.restoreImage` | vmrestore image for the restore temp pods (`VMRESTORE_IMAGE`) | `victoriametrics/vmrestore:v1.151.0` |
| `victoriaMetrics.vmstorage.backup.resources` | Resources for the vmbackup sidecar | `{requests: {cpu: 100m, memory: 128Mi}, limits: {cpu: 500m, memory: 512Mi}}` |
| `victoriaMetrics.vmstorage.backup.securityContext` | Container securityContext of the vmbackup sidecar | `{allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}` |
| `victoriaMetrics.vmstorage.backup.s3` | VictoriaMetrics-only S3 overrides; empty fields inherit `centralBackupStorage.s3` | see values.yaml |


Specify each parameter using the `--set key=value[,key=value]` or `--set-string key=value[,key=value]` arguments to `helm install`. For example,

```sh
helm install pmm-ha --namespace pmm percona/pmm-ha
```

The above command installs PMM HA with 3 replicas for PMM Servers (default configuration).

> NOTE: Once this chart is deployed, it is impossible to change the application's access credentials, such as password, using Helm. To change these application credentials after deployment, delete any persistent volumes (PVs) used by the chart and re-deploy it, or use the application's built-in administrative tools if available.
>
> If `GF_PASSWORD` or `PG_PASSWORD` in the PMM secret is changed by hand, the next `helm upgrade` stops and prints the `kubectl patch` that copies it into `<user>-credentials` (the PostgreSQL operator then applies it to the role); restart the PMM pods afterwards.

Alternatively, a YAML file that specifies the values for the above parameters can be provided while installing the chart. For example:

```sh
helm install pmm-ha -f values.yaml --namespace pmm percona/pmm-ha
```

> **Tip**: You can use the default [values.yaml](values.yaml) or get them from chart definition: `helm show values percona/pmm-ha > values.yaml`

## Configuration and installation details

### High Availability Architecture

The PMM HA chart deploys the following components:

1. **PMM Server Cluster**: 3 PMM server replicas with built-in HA clustering
2. **HAProxy Load Balancer**: 3 HAProxy replicas for traffic distribution and failover
3. **ClickHouse Cluster**: 3 ClickHouse replicas with ClickHouse Keeper for coordination (managed by Altinity ClickHouse Operator)
4. **VictoriaMetrics Cluster**: Distributed metrics storage with multiple replicas (managed by VictoriaMetrics Operator)
5. **PostgreSQL Cluster**: HA PostgreSQL cluster for Grafana metadata storage (managed by Percona PostgreSQL Operator)

All components are scheduled to spread across different nodes for maximum resilience. The stateful
components (PMM, ClickHouse, VictoriaMetrics, PostgreSQL) use pod anti-affinity; HAProxy uses a soft
topology spread constraint, so it can be scaled beyond the number of worker nodes at the cost of
co-locating replicas.

Patroni's [DCS failsafe mode](https://patroni.readthedocs.io/en/latest/dcs_failsafe_mode.html) is
enabled, so a Kubernetes API outage does not demote a PostgreSQL primary that can still reach every
other member.

> **Important**: The three Kubernetes operators (VictoriaMetrics, ClickHouse, PostgreSQL) must be installed before deploying PMM HA. They manage the lifecycle of their respective resources through Custom Resource Definitions (CRDs).

### [Image tags](https://kubernetes.io/docs/concepts/containers/images/#updating-images)

It is strongly recommended to use immutable tags in a production environment. This ensures your deployment does not change automatically if the same tag is updated with a different image.

Percona will release a new chart updating its containers if a new version of the main container is available, there are any significant changes, or critical vulnerabilities exist.

### PMM admin password

PMM admin password would be set only on the first deployment. That setting is ignored if PMM was already provisioned and just restarted and/or updated. In real-life situations it is recommended to create the `pmm-secret` secret manually before the release and set `secret.create` to false. The chart then won't overwrite secret during install or upgrade and values.yaml won't contain any secret.

If PMM admin password is not set explicitly, it will be generated - but only when
`secret.create: true`. With a manually created `pmm-secret` (the default), `secret.pmm_password`
is ignored and the secret's `PMM_ADMIN_PASSWORD` key is required: the chart fails the install or
upgrade if it is missing, because without it PMM would silently keep its built-in admin password.

For a release that was already installed without the key, adding it and upgrading is not enough:
Grafana applies `GF_SECURITY_ADMIN_PASSWORD` only when it first creates the `admin` user, so the
password has to be reset out of band (`change-admin-password` in the PMM container, or the Grafana
API) before `<release>-pmm-token-init` stops getting 401. PMM 3.11 and later reject a password that
doesn't meet their password policy; to reset to one anyway, run
`env GF_AUTH_BASIC_PASSWORD_POLICY=false change-admin-password <password>`.

To get admin password execute:

```sh
kubectl get secret pmm-secret -n pmm -o jsonpath='{.data.PMM_ADMIN_PASSWORD}' | base64 --decode && echo
```

### Creating PMM Secret Manually

Since `secret.create` is set to `false` by default, you need to create the `pmm-secret` manually before installing the chart. Here are examples of how to create it:

> **Note**: The VictoriaMetrics credential keys are `PMM_HA_VM_USERNAME` and `PMM_HA_VM_PASSWORD`.
> Do not store this credential under `VMAGENT_`-prefixed names: PMM Server forwards every `VMAGENT_*`
> variable it finds to all PMM Clients, including to any endpoint an operator redirects their writes
> to. Technical Preview installations that used
> `VMAGENT_remoteWrite_basicAuth_username` and `VMAGENT_remoteWrite_basicAuth_password` must rename
> those two keys in `pmm-secret` before upgrading:
>
> ```sh
> kubectl get secret pmm-secret -n pmm -o json | jq '
>   .data.PMM_HA_VM_USERNAME = .data.VMAGENT_remoteWrite_basicAuth_username
>   | .data.PMM_HA_VM_PASSWORD = .data.VMAGENT_remoteWrite_basicAuth_password
>   | del(.data.VMAGENT_remoteWrite_basicAuth_username, .data.VMAGENT_remoteWrite_basicAuth_password)
> ' | kubectl replace -f -
> ```
>
> Then confirm the old keys are gone, because `helm upgrade` refuses to render while either is
> still present:
>
> ```sh
> kubectl get secret pmm-secret -n pmm -o json | jq -r '.data | keys[]'
> ```
>
> Use `kubectl replace`, not `kubectl apply`. A three-way merge computes deletions by diffing the
> `kubectl.kubernetes.io/last-applied-configuration` annotation, which a secret created with
> `kubectl create secret generic`, created by Helm, or created from a `stringData` manifest does
> not carry in a form that covers `data`. `apply` therefore adds the two new keys and silently
> keeps the two old ones. `kubectl apply --server-side` does not delete them either.
>
> Deleting the old keys is part of the rename, not tidying up: with `secret.create: false` the whole
> secret is mounted into PMM Server with `envFrom`, so a leftover `VMAGENT_`-prefixed key becomes an
> environment variable that PMM Server forwards to every PMM Client.

#### ClickHouse data source credentials

The Grafana ClickHouse data source connects as a **read-only** ClickHouse account, separate from
`PMM_CLICKHOUSE_USER`. Grafana runs data source queries on behalf of every signed-in user,
including Viewers, so that account must not be the one PMM writes Query Analytics data with.

Nothing needs to be added to `pmm-secret` for this. The chart creates the ClickHouse user itself,
through a `users.d` drop-in that grants it `SELECT` on the Query Analytics database and nothing
else, and stores its credentials in its own secret, named after the chart fullname and suffixed
`-clickhouse-datasource` — `pmm-ha-clickhouse-datasource` for the documented release name. The
password is generated on first install and preserved across upgrades. Withholding the `SOURCES`
privileges is what keeps table functions such as `url()` and `file()` out of reach.

To read the credentials, or to pin them with `clickhouse.datasource.user` and
`clickhouse.datasource.password`:

```sh
kubectl get secret pmm-ha-clickhouse-datasource -n pmm -o jsonpath='{.data.PMM_CLICKHOUSE_DATASOURCE_PASSWORD}' | base64 --decode && echo
```

#### Option 1: Create Secret with kubectl

```sh
# Create the pmm-secret with all required credentials
kubectl create secret generic pmm-secret \
  --from-literal=PMM_ADMIN_PASSWORD="your-secure-password" \
  --from-literal=PMM_CLICKHOUSE_USER="clickhouse_pmm" \
  --from-literal=PMM_CLICKHOUSE_PASSWORD="your-clickhouse-password" \
  --from-literal=PMM_HA_VM_USERNAME="victoriametrics_pmm" \
  --from-literal=PMM_HA_VM_PASSWORD="your-victoriametrics-password" \
  --from-literal=PG_PASSWORD="your-pmm-postgres-password" \
  --from-literal=GF_PASSWORD="your-grafana-postgres-password" \
  --namespace pmm
```

> **Note**: `PMM_ADMIN_PASSWORD` is the password for the PMM web UI / API `admin` user - the
> chart maps it to Grafana's `GF_SECURITY_ADMIN_PASSWORD`. It is required: the chart refuses to
> install or upgrade if a pre-created secret does not contain it. `GF_PASSWORD` is unrelated to
> the UI login - it is the password of the Grafana **PostgreSQL** database user.

#### Option 2: Create Secret from YAML

Create a file named `pmm-secret.yaml`:

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: pmm-secret
  namespace: pmm
type: Opaque
stringData:
  PMM_ADMIN_PASSWORD: "your-secure-password"
  PMM_CLICKHOUSE_USER: "clickhouse_pmm"
  PMM_CLICKHOUSE_PASSWORD: "your-clickhouse-password"
  PMM_HA_VM_USERNAME: "victoriametrics_pmm"
  PMM_HA_VM_PASSWORD: "your-victoriametrics-password"
  PG_PASSWORD: "your-pmm-postgres-password"
  GF_PASSWORD: "your-grafana-postgres-password"
```

Then apply it:

```sh
kubectl apply -f pmm-secret.yaml
```

> **Note**: Using `stringData` instead of `data` allows you to provide plain text values, which Kubernetes will automatically base64-encode.

#### Retrieving Credentials After Deployment

After the PMM HA deployment is complete, you can retrieve the credentials using these commands:

```sh
# Get PMM admin password
kubectl get secret pmm-secret -n pmm -o jsonpath='{.data.PMM_ADMIN_PASSWORD}' | base64 --decode && echo

# Get ClickHouse credentials
kubectl get secret pmm-secret -n pmm -o jsonpath='{.data.PMM_CLICKHOUSE_USER}' | base64 --decode && echo
kubectl get secret pmm-secret -n pmm -o jsonpath='{.data.PMM_CLICKHOUSE_PASSWORD}' | base64 --decode && echo

# Get VictoriaMetrics credentials
kubectl get secret pmm-secret -n pmm -o jsonpath='{.data.PMM_HA_VM_USERNAME}' | base64 --decode && echo
kubectl get secret pmm-secret -n pmm -o jsonpath='{.data.PMM_HA_VM_PASSWORD}' | base64 --decode && echo

# Get PostgreSQL passwords
kubectl get secret pmm-secret -n pmm -o jsonpath='{.data.PG_PASSWORD}' | base64 --decode && echo
kubectl get secret pmm-secret -n pmm -o jsonpath='{.data.GF_PASSWORD}' | base64 --decode && echo
```

### Secret lifecycle

What the chart creates, who reads it, and what happens to it on `helm upgrade` and
`helm uninstall`:

| Secret | Created by | Holds | Read by | Upgrade | Uninstall |
| --- | --- | --- | --- | --- | --- |
| `pmm-secret` (`secret.name`) | you (default) or the chart when `secret.create=true` (pre-install/upgrade hook) | admin, PostgreSQL, Grafana DB, ClickHouse and VictoriaMetrics credentials | PMM Server env (`secretKeyRef` per key, plus `envFrom` when you created it), ClickHouse users, VMAgent remote write | values are kept: the chart looks the Secret up and never regenerates an existing key | kept - hook resources are not release resources |
| `gfuser-credentials`, `pmmuser-credentials` | chart (pre-install/upgrade hook) | the PostgreSQL passwords copied from `pmm-secret` | Percona PostgreSQL Operator, which sets the role passwords | re-copied from `pmm-secret` | kept |
| `pg-encryption-key` | `pmm-secret-init-job` (pre-install hook) with kubectl | PMM's encryption key (a Tink keyset, which Helm cannot generate) | PMM Server, mounted read-only at `/etc/secrets/key` | untouched | kept on purpose, labelled `pmm.percona.com/lifecycle=kept-on-uninstall` when created by this chart version or later: what PMM encrypted in the database stays readable after a reinstall |
| `<release>-pg-db-pmm-secret` | `pmm-token-init` Job with kubectl | PMM service-account token for the PostgreSQL pmm-client sidecar | Percona PostgreSQL Operator | validated, re-minted when it no longer authenticates | kept |
| `<fullname>-clickhouse-datasource` | chart | read-only ClickHouse user for the Grafana data source | PMM Server env, ClickHouse `users.d` drop-in (SHA-256) | kept (looked up) | deleted, regenerated on reinstall |
| `<release>-vmauth-config` | chart | vmauth users file, copied from `pmm-secret` | vmauth | re-copied | deleted |
| `haproxy-tls-secret` (`tls.pemSecretName`) | chart | HAProxy certificate and key | HAProxy | kept unless `tls.*` changed | deleted, regenerated on reinstall |
| PostgreSQL, ClickHouse and VictoriaMetrics operator secrets | the operators | TLS material, internal users | the data stores | operator-managed | follow their CRs |

Things to know:

- Every key of a `pmm-secret` you created yourself is exposed to the PMM Server container as an
  environment variable (`envFrom`), on top of the keys the chart maps explicitly. That is how
  Grafana settings such as `GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET` reach Grafana - and also why the
  Secret should hold nothing PMM does not need. With `secret.usePasswordFiles` the keys are not
  exposed this way: see "Credentials as files".
- Helm stores every rendered manifest in its release Secrets, so `helm get manifest` and read
  access to `sh.helm.release.v1.*` Secrets reveal the chart-created Secrets above, including the
  vmauth users file. Treat access to the release namespace's Secrets as access to PMM.
- PMM reaches VictoriaMetrics through `PMM_VM_URL`, a URL that carries the vmauth username and
  password. PMM Server passes that URL on the command line of its `vmalert` and `vmproxy`
  processes, both of which log it at start-up, and the PMM diagnostics bundle (`logs.zip`)
  includes those logs and configuration files verbatim. Rotate the VictoriaMetrics credentials
  after sharing a diagnostics bundle (PMM-14746 tracks redaction on the PMM side).
- Rolling back a release (`helm rollback`) re-applies the manifests Helm stored for that revision;
  the hook-created Secrets are not touched, so the credentials stay consistent with the data
  stores.

### PMM SSL certificates

PMM ships with self signed SSL certificates to provide secure connection between client and server ([check here](https://docs.percona.com/percona-monitoring-and-management/how-to/secure.html#ssl-encryption)).
You could see the warning when connecting to PMM. To further increase security, you could provide your certificates and add values of credentials to the fields of the `cert` section:

```yaml
certs:
  name: pmm-certs
  files:
    certificate.crt: <content>
    certificate.key: <content>
    ca-certs.pem: <content>
    dhparam.pem: <content>
```

### Deploying with Argo CD

Argo CD renders the chart with `helm template`, as do kustomize `helmCharts` and
`helm template | kubectl apply`. There `lookup` returns nothing, so by default the chart cannot
copy the PostgreSQL passwords out of `pmm-secret` (the render fails), and the passwords and
HAProxy certificate it would otherwise generate come out different on every render, which Argo CD
reports as drift and re-applies. Argo CD also maps Helm `pre-install` hooks to PreSync and runs
them on every sync. Argo CD is the tested consumer; the same render works for the others.

Set `offlineRender.enabled: true` to render without the cluster. Nothing is generated at render
time, and no Secret and no Helm hook is rendered; every credential is referenced at runtime instead:

| Credential | Default path | `offlineRender.enabled` |
| ---------- | ------------ | ----------------------- |
| PostgreSQL `pmmuser` / `gfuser` passwords | `PG_PASSWORD` / `GF_PASSWORD` copied into `<user>-credentials` | generated by the PostgreSQL operator into `<user>-credentials`; PMM and Grafana read them from there |
| vmauth credential | config secret written at render time | `VMUser` with `passwordRef` to `PMM_HA_VM_PASSWORD` |
| Grafana ClickHouse data source password | generated into `<release>-clickhouse-datasource` | `PMM_CLICKHOUSE_DATASOURCE_PASSWORD` key of `pmm-secret`, read by ClickHouse through `from_env` |
| HAProxy certificate | self-signed, generated into `tls.pemSecretName` | created by you or cert-manager |
| `pg-encryption-key` | `pre-install` hook Job | ordinary Job with a hashed name; PMM pods wait for the key |

Before the first sync, in the release namespace:

1. Create `pmm-secret` with `secret.create: false` (the default): the keys under "Creating PMM
   Secret Manually" plus `PMM_CLICKHOUSE_DATASOURCE_PASSWORD`. `PG_PASSWORD` and `GF_PASSWORD`
   are not used. Manage it with External Secrets, Sealed Secrets or SOPS rather than committing
   it. ClickHouse, the `VMUser` and PMM Server take the usernames from values. vmagent alone
   reads its username from the secret, so `PMM_HA_VM_USERNAME` must equal
   `secret.victoriametrics_user` (default `victoriametrics_pmm`).
2. Create the HAProxy certificate secret named `haproxy-tls-secret`. Either a `pmm.pem` key
   holding the certificate followed by the key (`tls.secretFormat: pem`, the default), or a
   `kubernetes.io/tls` secret such as cert-manager writes, with `tls.secretFormat: kubernetes.io/tls`:

   ```sh
   kubectl -n pmm create secret tls haproxy-tls-secret --cert=tls.crt --key=tls.key
   ```

   To use a secret with another name, set that name in `tls.pemSecretName` and in
   `haproxy.mountedSecrets`, see [HAProxy TLS certificate](#haproxy-tls-certificate).
   `tls.existingTLSSecret` fails the render: name that secret in these two values instead,
   and set `tls.secretFormat: kubernetes.io/tls`.
   `tls.cn`, `tls.dnsNames`, `tls.validityDays` and `tls.forceRegenerate` are not used.

Install `pmm-ha-dependencies` as its own application first and let it become healthy: the
`pmm-ha` application creates `VMCluster`, `VMUser`, `ClickHouseInstallation` and
`PerconaPGCluster` objects, whose CRDs that chart installs. In Argo CD, sync
`pmm-ha-dependencies` with `ServerSideApply=true` (some of its CRDs are too large for a
client-side apply), and give `pmm-ha` `SkipDryRunOnMissingResource=true` plus a sync retry, so a
first sync that races the CRDs retries instead of failing.

Use annotation tracking, the Argo CD 3.x default (`application.resourceTrackingMethod:
annotation`). Label tracking rewrites `app.kubernetes.io/instance` to the Application name: the
backup and restore scripts then no longer find the release's objects when the Application name
differs from the release name, and `pg-encryption-key`, which carries that label but is not in the
render, is marked for pruning. Pruning it makes everything PMM encrypted unreadable.

Two objects carry Argo CD annotations with or without `offlineRender.enabled`; nothing else reads
them:

- The backup-scripts ConfigMap is larger than a client-side apply allows (its
  `last-applied-configuration` annotation is capped at 256 KiB), so it is marked
  `argocd.argoproj.io/sync-options: ServerSideApply=true`. If you apply `helm template` output
  yourself, use `kubectl apply --server-side`.
- The central backup PVC, which in `mode: shared` holds the backups themselves, is marked
  `Prune=false,Delete=false`: the Argo CD counterpart of the `helm.sh/resource-policy: keep` it
  already carries, which Argo CD ignores. Turning `centralBackupStorage.enabled` off, or deleting the
  Application, leaves it in place.

`pmm-backup.sh restore` scales the PMM StatefulSet and the VMCluster to 0 while it runs. Argo CD
self-heal would scale them straight back up, and the restore would time out and abort. The script
writes the scale-down as field manager `pmm-backup`, so the application can ignore those replica
counts only while a restore holds them (names shown for release `pmm-ha`).
`RespectIgnoreDifferences=true` makes a sync during the restore leave them alone too; without it
`ignoreDifferences` only changes the diff, and any sync applies the full manifest:

```yaml
spec:
  syncPolicy:
    syncOptions:
      - RespectIgnoreDifferences=true
  ignoreDifferences:
    - group: apps
      kind: StatefulSet
      name: pmm-ha
      managedFieldsManagers: [pmm-backup]
    - group: operator.victoriametrics.com
      kind: VMCluster
      name: pmm-ha-vmcluster
      managedFieldsManagers: [pmm-backup]
```

The restore's scale-up takes the fields back, so self-heal covers them again afterwards. Without
this, turn self-heal off for the duration of a restore.

The checks that need the cluster are skipped with `offlineRender.enabled`: a missing `pmm-secret`
key, a VictoriaMetrics credential that `PMM_VM_URL` cannot carry, a namespace enforcing the
"restricted" Pod Security Standard, and a change to the central backup PVC's access mode, which
Kubernetes then refuses at sync time. A missing key shows up as a pod in
`CreateContainerConfigError` naming it.

Switching an existing Helm release to `offlineRender.enabled` is not supported: it changes where the
PostgreSQL and data source passwords come from.

### PMM HA Configuration

The PMM HA deployment includes several HA-specific environment variables:

```yaml
pmmEnv:
  PMM_HA_ENABLE: "1"               # Enable HA clustering
  PMM_HA_GOSSIP_PORT: "9096"       # Gossip protocol port
  PMM_HA_RAFT_PORT: "9097"         # Raft consensus port
  PMM_HA_GRAFANA_GOSSIP_PORT: "9094"  # Grafana gossip port
  PMM_DISABLE_BUILTIN_CLICKHOUSE: "1"      # Use external ClickHouse
  PMM_DISABLE_BUILTIN_POSTGRES: "1"        # Use external PostgreSQL
  PMM_CLICKHOUSE_IS_CLUSTER: "1"           # Enable ClickHouse clustering
```

### PMM updates

By default UI update feature is disabled and should not be enabled. Do not modify that parameter or add it while modifying the custom `values.yaml` file:

```yaml
pmmEnv:
  PMM_ENABLE_UPDATES: "0"
```

Before updating the helm chart, it is recommended to pre-pull the image on all nodes where PMM replicas are running, as the PMM images could be large and could take time to download.

PMM HA updates should happen in a standard way:

```sh
helm repo update percona
helm upgrade pmm-ha -f values.yaml --namespace pmm percona/pmm-ha
```

This will check updates in the repo and upgrade deployment if the updates are available. The rolling update strategy ensures zero-downtime upgrades.

Helm installs CRDs only once and never upgrades them. If the operators came from an older `pmm-ha-dependencies` (for example 1.0.0, whose PerconaPGCluster CRD caps `postgresVersion` at 17), apply the current CRDs before upgrading, or the install fails with `spec.postgresVersion in body should be less than or equal to 17`:

```sh
# use the pg-operator version your pmm-ha-dependencies release pins (3.1.0 in 1.2.0)
helm show crds percona/pg-operator --version 3.1.0 | kubectl apply --server-side --force-conflicts -f -
```

### Data retention

Set retention with the top-level `dataRetentionDays`, in whole days:

```yaml
dataRetentionDays: 30
```

The chart renders this one value into two places, so both stores keep data for the same period: `PMM_DATA_RETENTION` on every PMM replica, which governs Query Analytics data in ClickHouse, and `retentionPeriod` on the `VMCluster` resource, which governs metrics. Setting either directly, through `pmmEnv.PMM_DATA_RETENTION` or `victoriaMetrics.vmstorage.retentionPeriod`, is rejected at render time.

Retention cannot be changed from the PMM UI in HA. For how to change it, how to check the period a replica is using, and what shortening it does to existing data, see [Adjust data retention](https://docs.percona.com/percona-monitoring-and-management/3/install-pmm/install-HA-clustered.html#adjust-data-retention-and-other-settings) in the PMM documentation.

> **Upgrade note (from a Technical Preview installation)**
>
> `dataRetentionDays` now always sets retention for both stores, and it defaults to `30`.
> Technical Preview versions kept metrics for `90d` by default, through
> `victoriaMetrics.vmstorage.retentionPeriod`, and left Query Analytics retention to the
> PMM UI. A shorter period takes effect in the same `helm upgrade` and deletes older data,
> which cannot be recovered. Before upgrading, check the periods the release is using:
>
> - Metrics: `kubectl get vmcluster -n <namespace> -o jsonpath='{.items[*].spec.retentionPeriod}'`
> - Query Analytics: **Data retention** under *PMM Configuration > Settings > Advanced Settings*
>
> Then set `dataRetentionDays` to the period you want to keep, for example `90` to keep the
> earlier metrics default. If the two periods differ, the shorter store gains data over time
> and needs more storage, see [docs/SIZING.md](docs/SIZING.md). Remove
> `victoriaMetrics.vmstorage.retentionPeriod` from your values, which the chart now rejects.

### [PMM environment variables](https://docs.percona.com/percona-monitoring-and-management/setting-up/server/docker.html#environment-variables)

In case you want to add extra environment variables (useful for advanced operations like custom init scripts), you can use the `pmmEnv` property.

```yaml
pmmEnv:
  PMM_ENABLE_UPDATES: "0"
```

Variables that the chart derives from other values, such as `PMM_DATA_RETENTION`, `PMM_VM_URL` and `PMM_CLICKHOUSE_ADDR`, are set on the container directly and cannot be overridden through `pmmEnv`.

### Pod security

The chart's defaults meet the `restricted` [Pod Security Standard](https://kubernetes.io/docs/concepts/security/pod-security-standards/)
for everything it deploys itself, so PMM HA installs into a namespace labelled
`pod-security.kubernetes.io/enforce=restricted` - with two exceptions, the bundled
node-exporter and the PMM sidecar in the PostgreSQL pods (both below). To check a running
namespace without changing anything:

```bash
kubectl label --dry-run=server --overwrite ns <namespace> pod-security.kubernetes.io/enforce=restricted
```

What runs as what:

| Component                                                     | User                | Root filesystem                          | Set by                                                        |
| ------------------------------------------------------------- | ------------------- | ---------------------------------------- | ------------------------------------------------------------- |
| PMM Server and its init containers                            | 1000 (image user)   | writable, see below                      | `podSecurityContext`, `securityContext`                       |
| PMM Client                                                    | 1002 (image user)   | writable                                 | `pmmClient.podSecurityContext`, `pmmClient.securityContext`   |
| HAProxy                                                       | 1000                | read-only                                | `haproxy.podSecurityContext`, `haproxy.securityContext`       |
| ClickHouse server                                             | 101                 | read-only; logs and `/tmp` on emptyDirs  | `clickhouse.podSecurityContext`, `clickhouse.securityContext` |
| ClickHouse Keeper                                             | 101                 | writable                                 | `clickhouse.keeper.*`                                         |
| VictoriaMetrics (vmagent, vmauth, vmselect, vminsert, vmstorage) | 65534            | read-only                                | `victoriaMetrics.useStrictSecurity`, applied by the operator  |
| PostgreSQL (pg-db)                                            | 26 / 1001           | read-only                                | Percona PostgreSQL Operator, no chart input                   |
| kube-state-metrics                                            | 65534               | read-only                                | subchart defaults                                             |
| Helper Jobs                                                   | 65534               | read-only                                | `jobs.podSecurityContext`, `jobs.securityContext`             |
| Backup tools and the backup/restore Jobs                      | 65534               | writable                                 | `centralBackupStorage.tools.*`                                |
| Backup sidecars (`pmm-backup`, `clickhouse-backup`, `vmbackup`) | their pod's user  | writable                                 | `securityContext`, `clickhouse.backup.securityContext`, `victoriaMetrics.vmstorage.backup.securityContext` |

**Privileges.** PMM Server does not call the Kubernetes API: its pods run with
`automountServiceAccountToken: false` and get no RBAC. The same goes for PMM Client, HAProxy,
ClickHouse and ClickHouse Keeper. The chart creates:

- two Roles for the helper Jobs, each limited to the one Secret its Job manages
  (`pg-encryption-key` and `<release>-pg-db-pmm-secret`) plus `create` on Secrets, which
  Kubernetes cannot narrow by name;
- for vmagent (`victoriaMetrics.vmagent.rbac.create`), a ServiceAccount and:
  - a ClusterRole `<namespace>-<release>-pmm-ha-vmagent`: `get`, `list`, `watch` on `nodes`,
    `get` on `nodes/proxy`, and `get` on the non-resource URL `/metrics`;
  - a Role in the release namespace: discovery (`pods`, `endpoints`, `services`,
    `endpointslices`) and `get`, `list`, `watch` on its own config Secret only;
  - a Role in `default`, to discover the `kubernetes` Service for the apiserver job;
  - with `nodeExporter.mode=openshift`, a Role in `openshift-monitoring`, to discover the
    platform node-exporter.

`nodes/proxy` is the broad one: through the apiserver it reaches every kubelet endpoint that
answers GET, not only the metrics ones - among them `/pods` (the spec of every pod on the node,
in every namespace, environment values included), `/configz` and `/logs/` (the node's
`/var/log`). The kubelet and cAdvisor jobs scrape through it.
kube-state-metrics keeps the cluster-wide read-only ClusterRole its subchart ships.

vmagent's built-in jobs discover only the release namespace, so a job you add under
`victoriaMetrics.vmagent.scrapeConfigs` that discovers pods or endpoints elsewhere gets 403 and
loses its targets, with the error only in vmagent's logs. Grant it what it needs with
`victoriaMetrics.vmagent.rbac.extraClusterRules` (or `extraRules` for the release namespace).

**Storage.** Every pod with a persistent volume runs as a non-root user: PMM Server (1000),
PMM Client (1002), ClickHouse and Keeper (101) and vmstorage (65534). A new volume is
root-owned and `0755`, so each of them can write its data only because the kubelet applies
the pod's `fsGroup` to the volume on mount. PMM Server and PMM Client have always depended on
this; ClickHouse, Keeper and vmstorage used to run as root and did not. Most block-storage
CSI drivers (EBS, GCE PD, Azure Disk, Ceph RBD, Longhorn) apply `fsGroup`. For a
file-storage driver, check what its CSIDriver declares:

```bash
kubectl get csidriver <provisioner> -o jsonpath='{.spec.fsGroupPolicy}'
```

`File` works. `ReadWriteOnceWithFSType` (the default when the field is unset) applies
`fsGroup` only to volumes that have an `fsType`, which NFS, EFS and Azure Files volumes do not,
and `None` never applies it. On such a class, a fresh install leaves PMM Server, PMM Client,
ClickHouse, Keeper and vmstorage unable to write their volumes (`Permission denied`); use a
class that applies `fsGroup` for all of them. Checked on kind with csi-driver-nfs:

| `fsGroupPolicy`  | PMM Server, PMM Client                     | ClickHouse, Keeper, vmstorage                              |
| ---------------- | ------------------------------------------ | ---------------------------------------------------------- |
| `File`           | writes                                     | writes                                                     |
| unset or `None`  | `Permission denied`, as in earlier releases | `Permission denied`; earlier releases ran them as root     |

**Bundled node-exporter.** It needs `hostNetwork`, `hostPID`, hostPath mounts and a hostPort,
which fail even the `baseline` standard. In a `restricted` namespace either disable it
(`prometheus-node-exporter.enabled=false`), use the platform exporter on OpenShift
([Using OpenShift's node exporter](#using-openshifts-node-exporter)), or run the exporter
separately in a namespace that allows privileged pods.

**PMM sidecar in the PostgreSQL pods.** The Percona PostgreSQL Operator adds a `pmm-client`
sidecar to the PostgreSQL pods once the `pmm-token-init` Job has created its token, and renders
it without a security context. In a `restricted` namespace that pod is then rejected, and
PostgreSQL - PMM Server's own database - stays down. The operator accepts
`spec.pmm.containerSecurityContext` for this, and `pg-db.pmm.containerSecurityContext` holds the
right values, but pg-db 3.1.0 does not pass them through yet. The chart therefore refuses to
install or upgrade into a namespace labelled `pod-security.kubernetes.io/enforce=restricted`
while `pg-db.pmm.enabled` is true. Either set `pg-db.pmm.enabled=false` (PMM then does not
monitor its own database), or set `pgDbPmmSidecarPatched=true` and hand the values to the
operator directly after installing:

```bash
kubectl -n <namespace> patch perconapgcluster <release>-pg-db --type merge -p \
  '{"spec":{"pmm":{"containerSecurityContext":{"runAsUser":1002,"runAsNonRoot":true,"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"seccompProfile":{"type":"RuntimeDefault"}}}}}'
```

Run the patch as soon as the install returns: with `helm install --wait` the sidecar can
already have been added and refused by then. PostgreSQL recovers once the patch lands.

The check reads only the namespace's `pod-security.kubernetes.io/enforce` label. A cluster that
enforces `restricted` through a cluster-wide PodSecurity admission default (an
`AdmissionConfiguration` with `defaults.enforce: restricted`, as RKE2's CIS profile ships) is not
detected, so apply the same settings there yourself. The check reads the release namespace,
which the built-in `admin`, `edit` and `view` roles allow; with a custom role that lacks `get` on
it the render fails with `forbidden`, and either setting above skips the check.

On OpenShift none of this is needed: `restricted-v2` fills in the sidecar's security context
itself, and would refuse the pinned uid 1002.

**Operators.** Install `pmm-ha-dependencies` in a namespace of its own. The Altinity and
VictoriaMetrics operators meet `restricted`, but the upstream `pg-operator` chart sets no
seccomp profile, so that namespace can enforce `baseline` only (see
[Pod security](../pmm-ha-dependencies/README.md#pod-security) in the pmm-ha-dependencies README).

**OpenShift.** The `restricted-v2` SCC assigns the user id itself and rejects pods that pin
one outside the project's range. Install with [`examples/values-openshift.yaml`](examples/values-openshift.yaml)
(see [Installing on OpenShift](#installing-on-openshift)). Its `openshift: true` drops the ids
from the PMM Server and PMM Client pods; for everything else the chart pins, the overlay unsets
them itself and turns `victoriaMetrics.useStrictSecurity` off (the operator would pin uid 65534):

```yaml
haproxy:
  podSecurityContext:
    runAsUser: null
clickhouse:
  podSecurityContext:
    runAsUser: null
    runAsGroup: null
    fsGroup: null
  keeper:
    podSecurityContext:
      runAsUser: null
      runAsGroup: null
      fsGroup: null
jobs:
  podSecurityContext:
    runAsUser: null
victoriaMetrics:
  useStrictSecurity: false
```

The SCC then injects runAsNonRoot, no privilege escalation, dropped capabilities and
RuntimeDefault seccomp in their place.

Decide this before the first install. Changing the user id of a running installation - moving
from the pinned ids to arbitrary ones or back - means every persistent volume still belongs to
the old id, and PMM Server, PMM Client, ClickHouse and Keeper all fail to start on data they
cannot write. On CSI volumes the kubelet re-owns the data on mount through `fsGroup`
(`fsGroupChangePolicy: Always`); on hostPath or `local` volumes nothing does, and the ownership
has to be fixed by hand.

**Upgrading from 1.6.x or older.** The VictoriaMetrics pods change from root to uid 65534
(`victoriaMetrics.useStrictSecurity`), and `vmstorage` keeps data on a volume that root wrote.
On CSI storage that supports `fsGroup` (most cloud and Ceph drivers) the kubelet re-owns that
data on the first mount and the upgrade needs nothing from you. On hostPath and `local` volumes,
and on file storage whose driver does not apply `fsGroup` (see Storage above), nothing does, and `vmstorage` crash-loops with
`cannot create lock file "/vmstorage-data/flock.lock": permission denied`; the operator then
holds vmselect and vminsert back, and vmagent buffers the incoming samples on disk. The
operator rolls the replicas one at a time, so each one fails in turn. Fix the ownership of
each replica's volume after its old pod has stopped, which is while the new one crash-loops:
the old pod flushes its caches as root on shutdown, so a chown done before that is undone.
Or opt out first:

```bash
# for each replica N, once vmstorage-<release>-vmcluster-N is in CrashLoopBackOff,
# on the node hosting its volume:
chown -R 65534:65534 /path/to/vmstorage-db-vmstorage-<release>-vmcluster-N
kubectl -n <namespace> delete pod vmstorage-<release>-vmcluster-N
# or keep the old identity for an existing install
helm upgrade ... --set victoriaMetrics.useStrictSecurity=false
```

Verified in place on kind's hostPath volumes: vmagent replayed its buffer after the fix and no
samples were lost. PMM Server, PMM Client, HAProxy, PostgreSQL and the operators need nothing;
ClickHouse and Keeper move to uid 101, but their entrypoint had already chowned the data to
101 while running as root, so they restart cleanly.

Custom scrape jobs also need a look when upgrading from 1.6.x: vmagent no longer runs under a
cluster-wide ClusterRole, so a job in `victoriaMetrics.vmagent.scrapeConfigs` that discovers
outside the release namespace needs `victoriaMetrics.vmagent.rbac.extraClusterRules` (see
Privileges above).

**Read-only root filesystem for PMM Server** is not supported: the image writes generated
configuration at start outside its data volume, among others `/etc/supervisord.d/pmm.ini`,
`/etc/victoriametrics-promscrape.yml`, `/usr/local/percona/pmm/config/pmm-agent.yaml` and
`/usr/share/pmm-server`, so `securityContext.readOnlyRootFilesystem` must stay `false`.

**Offline rendering.** With the default `secret.create: false` the chart looks `pmm-secret` up
in the cluster and refuses to render without it. `helm template`, `helm lint` and CI policy
scanners have no cluster to ask, so pass `--set secret.requireExisting=false` there. Never
apply a render made that way: it leaves out the `gfuser-credentials` and `pmmuser-credentials`
Secrets. Argo CD and `helm template | kubectl apply` always render without a cluster, so
turning this off to get past the failure there deploys PMM without them. Use `offlineRender.enabled`
for those instead (see "Deploying with Argo CD").

### Kubernetes cluster metrics

By default, this chart deploys `kube-state-metrics` and `node-exporter`, and the built-in VMAgent scrapes:

- kube-state-metrics (object state)
- node-exporter (node CPU/memory/disk/network)
- kubelet and cAdvisor (pod/container usage)
- Kubernetes apiserver

To disable exporters:

```yaml
kube-state-metrics:
  enabled: false

prometheus-node-exporter:
  enabled: false
```

**Note on label cardinality**: Container metrics from cAdvisor may have many labels (especially in EKS/GKE with cloud provider labels). The default VMInsert limit is 50 labels per timeseries. If you see "ignoring series... increase -maxLabelsPerTimeseries" warnings, increase the limit:

```yaml
victoriaMetrics:
  vminsert:
    extraArgs:
      maxLabelsPerTimeseries: "60"
```

### Installing on OpenShift

OpenShift's `restricted-v2` SCC gives every namespace its own uid and supplemental-group ranges
and rejects any pod asking for values outside them, and it runs containers without
`NET_BIND_SERVICE`. Install with the bundled overlay, which covers all of it:

```bash
helm install pmm-ha percona/pmm-ha -n pmm -f examples/values-openshift.yaml
```

It sets `openshift: true` (PMM Server and PMM Client let the cluster assign uid and fsGroup),
disables the bundled node-exporter in favour of OpenShift's, turns off the kube-state-metrics
securityContext, moves the HAProxy port to 8443, and points the bundled PostgreSQL cluster's PMM
sidecar at that port. It also unsets the uids the chart pins for HAProxy, ClickHouse, Keeper and
the helper Jobs, and turns `victoriaMetrics.useStrictSecurity` off (see [Pod security](#pod-security)).

`openshift: true` governs the PMM Server and PMM Client pod securityContexts only. Setting it on
its own is refused: the chart fails to render unless `nodeExporter.mode`, the kube-state-metrics
securityContext and `haproxy.containerPorts.https` are set with it. Left at their defaults those
three would be rejected at admission or crash-loop while Helm still reported `STATUS: deployed` -
a green install with no metrics and no reachable UI.

`haproxy.containerPorts.https` is also checked on plain Kubernetes: the HAProxy Service publishes
whatever the container binds, and `pg-db.pmm.serverHost` is the one consumer the chart cannot
rewrite, because the PostgreSQL operator copies it verbatim into `PMM_AGENT_SERVER_ADDRESS`.
Move the port and the chart requires the port in `serverHost` too.

To reach PMM from outside the cluster, create an OpenShift Route pointing at the `pmm-ha-haproxy`
Service. Do not use the chart's own `ingress.enabled` for this - it targets `monitoring-service`
and bypasses HAProxy, which pins you to a single PMM pod with no leader routing.

### Using OpenShift's node exporter

By default (`nodeExporter.mode: internal`) the chart deploys its own `prometheus-node-exporter`
DaemonSet. On OpenShift, whose platform monitoring already runs one, set `nodeExporter.mode: openshift`
to scrape that instead. The bundled DaemonSet must be disabled:

```yaml
nodeExporter:
  mode: openshift
prometheus-node-exporter:
  enabled: false
```

Prerequisites and limitations:

- `mode: openshift` is only valid on OpenShift with platform monitoring enabled. On any other
  cluster the scrape job still renders, but every scrape fails with `cannot read ca_file` because
  the service-CA bundle it verifies against does not exist.

- Unlike the bundled exporter, OpenShift's disables the `cpufreq` collector by default, so the CPU
  frequency panels in PMM's OS dashboards are empty. This was the only gap observed in testing:
  CPU, memory, disk and network panels all report data. To enable the collector, add it to the
  `cluster-monitoring-config` ConfigMap in the `openshift-monitoring` namespace - the ConfigMap is
  not created by default, so you may need to create it:

  ```yaml
  apiVersion: v1
  kind: ConfigMap
  metadata:
    name: cluster-monitoring-config
    namespace: openshift-monitoring
  data:
    config.yaml: |
      nodeExporter:
        collectors:
          cpufreq:
            enabled: true
  ```

### External access to PMM HA

By default, HAProxy is only accessible within the cluster. To enable external access from outside the cluster, configure the HAProxy service type.

#### Using LoadBalancer (Recommended for cloud environments)

This automatically provisions a cloud load balancer with a public IP/DNS:

```yaml
haproxy:
  service:
    type: LoadBalancer
```

After deployment, get the external endpoint:

```sh
kubectl get svc -n pmm -l app.kubernetes.io/name=haproxy
```

The `EXTERNAL-IP` column shows the public access point. Connect via `https://<EXTERNAL-IP>:443`,
or on the port `haproxy.containerPorts.https` is set to (8443 under the OpenShift overlay).

#### Using NodePort (For bare-metal or when LoadBalancer is unavailable)

```yaml
haproxy:
  service:
    type: NodePort
```

Access PMM via `https://<any-node-ip>:<nodeport>`. Get the assigned NodePort:

```sh
kubectl get svc -n pmm -l app.kubernetes.io/name=haproxy -o jsonpath='{.items[0].spec.ports[0].nodePort}'
```

#### Cloud-specific configurations

Configure LoadBalancer settings for your cloud provider:

##### AWS (EKS)

```yaml
haproxy:
  service:
    type: LoadBalancer
    annotations:
      # Use Network Load Balancer (recommended)
      service.beta.kubernetes.io/aws-load-balancer-type: "nlb"
      # Internal (VPC only) - use "internet-facing" for public access
      service.beta.kubernetes.io/aws-load-balancer-scheme: "internal"
      # Optional: Use Elastic IPs for stable IPs (one per AZ, internet-facing only)
      # service.beta.kubernetes.io/aws-load-balancer-eip-allocations: "eipalloc-xxx,eipalloc-yyy"
```

##### Google Cloud (GKE)

```yaml
haproxy:
  service:
    type: LoadBalancer
    # Optional: Use a reserved static IP (created via: gcloud compute addresses create pmm-ip --region=REGION)
    # loadBalancerIP: "35.x.x.x"
    annotations:
      # Internal LB (VPC only) - remove for external/public access
      networking.gke.io/load-balancer-type: "Internal"
```

##### Azure (AKS)

```yaml
haproxy:
  service:
    type: LoadBalancer
    # Optional: Use a pre-created static public IP
    # loadBalancerIP: "20.x.x.x"
    annotations:
      # Internal LB (VNet only) - remove for external/public access
      service.beta.kubernetes.io/azure-load-balancer-internal: "true"
```

##### On-Premise / Bare Metal (MetalLB)

```yaml
haproxy:
  service:
    type: LoadBalancer
    loadBalancerIP: "192.168.1.100"
    annotations:
      metallb.universe.tf/address-pool: "production-pool"
```

#### Static IP summary

| Provider | Static IP Method |
|----------|------------------|
| AWS | Elastic IPs via `aws-load-balancer-eip-allocations` annotation |
| GCP | Reserved IP via `spec.loadBalancerIP` |
| Azure | Static Public IP via `spec.loadBalancerIP` |
| MetalLB | IP from pool via `spec.loadBalancerIP` |
### Scaling and Monitoring

#### Supported scaling range

| Component | Value | Supported range | Enforced |
|---|---|---|---|
| PMM server | `replicas` | any odd value from `1` to `maxReplicas`; `3` (default) and `5` are what QA certifies | Yes — the chart fails the render |
| HAProxy | `haproxy.replicaCount` | `1` or higher; replicas past the worker-node count co-locate and add throughput, not fault tolerance | No |
| ClickHouse | `clickhouse.cluster.replicas` | `3` (default) or higher; scaling up is supported and shown below | No |
| ClickHouse Keeper | `clickhouse.keeper.replicasCount` | any odd value from `1` to `9`; `3` is the default | Yes — the chart fails the render |
| VictoriaMetrics | `victoriaMetrics.*.replicaCount` | defaults, or higher for larger fleets; scale up only | No |

`replicas` is an availability knob, not a capacity knob: more PMM servers buy
tolerance of more simultaneous failures, not more monitored nodes. To monitor a
larger fleet, raise the per-component `resources` and storage rather than adding
PMM replicas.

These constraints are covered under [Known Limitations](#known-limitations).

#### Scaling PMM HA

`helm upgrade` with `--set` and no values flag rebuilds the release from the chart
defaults plus that one `--set`, so every other value set at install time is reverted:
a `LoadBalancer` service goes back to `ClusterIP`, and scaling HAProxy resets
`replicas` to `3`. The commands below pass `--reuse-values` to keep them; with a
values file, change the count there and pass `-f values.yaml` instead. They also pin
`--version` to the chart already running (the `CHART` column of
`helm list --namespace pmm`), because `percona/pmm-ha` alone resolves to the newest
chart in the repository and scaling would upgrade the chart too.

To scale the PMM HA deployment:

```sh
# Scale PMM server replicas (odd values only)
helm upgrade pmm-ha percona/pmm-ha --namespace pmm \
  --version <chart-version> --reuse-values \
  --set replicas=5

# Scale HAProxy replicas
# HAProxy replicas beyond the worker-node count are co-located rather than left
# Pending, so they add throughput but not an extra failure domain.
helm upgrade pmm-ha percona/pmm-ha --namespace pmm \
  --version <chart-version> --reuse-values \
  --set haproxy.replicaCount=5

# Scale ClickHouse replicas
helm upgrade pmm-ha percona/pmm-ha --namespace pmm \
  --version <chart-version> --reuse-values \
  --set clickhouse.cluster.replicas=5

# Scale VictoriaMetrics components
helm upgrade pmm-ha percona/pmm-ha --namespace pmm \
  --version <chart-version> --reuse-values \
  --set victoriaMetrics.vmselect.replicaCount=3 \
  --set victoriaMetrics.vminsert.replicaCount=3 \
  --set victoriaMetrics.vmstorage.replicaCount=5

# Scale the PMM Client pods which carry the delegated monitoring
helm upgrade pmm-ha percona/pmm-ha --namespace pmm \
  --version <chart-version> --reuse-values \
  --set pmmClient.replicas=5
```

Each PMM Client pod is registered in PMM as a Node named `<namespace>-<pod name>`, such
as `pmm-pmm-ha-client-0`, and PMM Server does not let it be removed from the Inventory
while the pod is running: that would leave the pod monitoring nothing, and remove every
Service added to that Node. After scaling the PMM Client pods down, remove the Nodes of
the pods that are gone from the Inventory, together with the Services on them. Move
those Services to another Node first if they are still needed.

#### Monitoring PMM HA Health

Check the health of your PMM HA deployment:

```sh
# Check PMM server pods
kubectl get pods -l app.kubernetes.io/component=pmm-server -n pmm

# Check HAProxy pods
kubectl get pods -l app.kubernetes.io/name=haproxy -n pmm

# Check ClickHouse cluster pods
kubectl get pods -l clickhouse.altinity.com/app=chop -n pmm

# Check VictoriaMetrics cluster resources
kubectl get vmcluster,vmagent,vmauth -n pmm

# Check PostgreSQL cluster pods
kubectl get postgrescluster -n pmm

# Check all PMM-related resources
kubectl get all -l app.kubernetes.io/instance=pmm-ha -n pmm

# Port-forward PMM UI to the host
kubectl port-forward -n pmm svc/monitoring-service 8443:8443
# Then visit https://localhost:8443 to log in to PMM
```

#### Troubleshooting HA Issues

Common troubleshooting steps for PMM HA:

1. **Check pod distribution**: Ensure pods are distributed across different nodes
2. **Verify network connectivity**: Check if all HA ports (9096, 9097, 9094) are accessible
3. **Review logs**: Check logs from all PMM server replicas
4. **Validate secrets**: Ensure all required secrets are properly configured
5. **Check storage**: Verify persistent volumes are properly mounted and accessible. For a full volume, see [When a volume fills up](docs/SIZING.md#when-a-volume-fills-up)

## Known Limitations

### Scaling constraints

- **`replicas` and `clickhouse.keeper.replicasCount` must be odd.** Both are Raft
  ensembles, and Raft elects by majority: an even count adds a voter without adding
  fault tolerance - it widens the majority a leader election needs while surviving no
  more failures - and `2` survives none at all. The chart rejects even values.
- **`clickhouse.keeper.replicasCount` must not exceed `9`.** Unlike `maxReplicas` this
  is a supportability limit rather than a correctness one: every Keeper node is a full
  Raft voter, so each extra pair widens the majority that every write waits on, and `9`
  already survives 4 simultaneous losses.
- **`replicas` must not exceed `maxReplicas`** (default `10`). HAProxy renders only
  `maxReplicas` `server-template` slots and fills them from a headless-service DNS
  answer in arbitrary order, and it marks a backend UP only when that pod answers
  `/v1/server/leaderHealthCheck`. A pod left without a slot is therefore invisible to
  HAProxy, and if the Raft leader lands on it every backend is DOWN and PMM serves
  `503`. The chart rejects this combination.
- **Raising `maxReplicas` needs an HAProxy restart.** It is rendered into the
  `pmm-ha-haproxy` ConfigMap, which the chart does not roll on upgrade. Routing itself
  is DNS-based, so changing `replicas` needs no restart. When you raise `maxReplicas`,
  set a pod annotation of your own to the new value in the same `helm upgrade`, so the
  pods restart and pick up the new `server-template`:

  ```sh
  helm upgrade pmm-ha percona/pmm-ha --namespace pmm \
    --version <chart-version> --reuse-values \
    --set maxReplicas=20 \
    --set-string 'haproxy.podAnnotations.pmm\.percona\.com/max-replicas=20'
  ```

  Or in `values.yaml`:

  ```yaml
  maxReplicas: 20
  haproxy:
    podAnnotations:
      pmm.percona.com/max-replicas: "20"
  ```

  Do not use `pmm.percona.com/haproxy-config-version` for this. The chart raises that
  annotation itself when a release changes the HAProxy configuration. A value you set is
  kept by later upgrades with `--reset-then-reuse-values` or the same values file and
  overrides those raises, so HAProxy would no longer restart on later chart upgrades.

  pmm-ha 1.8.0 suggested setting `pmm.percona.com/config-version` instead. The chart no
  longer uses that annotation, so a value you set there has no effect and you can remove
  it from your values.

  Prefer this over `kubectl rollout restart`: the annotation is part of the same
  declarative upgrade, so the restart is reproducible from your values. An out-of-band restart
  also picks up the new config, but a GitOps controller strips the `restartedAt`
  annotation on its next sync and triggers a second, pointless rollout.
- **`haproxy.replicaCount` past the worker-node count buys throughput, not fault
  tolerance.** HAProxy pods use a soft topology spread on `kubernetes.io/hostname`
  (`whenUnsatisfiable: ScheduleAnyway`), so extra replicas co-locate rather than
  staying `Pending` - but a co-located replica shares a failure domain with the one
  already on that node. pgBouncer still uses required anti-affinity, so its replicas
  do stay `Pending` past the node count while Helm reports success; the same holds for
  the PostgreSQL instances in the sizing examples.
- **`victoriaMetrics.vmstorage.replicaCount` should not be scaled down.** Data is
  sharded across vmstorage pods and is not migrated off a removed pod.

### Scaling Down to Single Replica

When scaling down to a single PMM replica, ensure the **Raft leader is on pmm-ha-0** before scaling. Kubernetes StatefulSets remove pods in reverse ordinal order (highest first), so:

- Scaling from 3→1 removes pmm-ha-2 and pmm-ha-1, keeping only pmm-ha-0
- If the Raft leader is on pmm-ha-1 or pmm-ha-2 when you scale down, **PMM can become unreachable**

Check which pod is the leader first. Only the leader answers `200`:
   ```sh
   for i in 0 1 2; do
     printf 'pmm-ha-%s: ' "$i"
     kubectl exec pmm-ha-$i -n pmm -c pmm-ha -- \
       curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/v1/server/leaderHealthCheck
   done
   ```

Only after confirming pmm-ha-0 is the leader, scale down:
   ```sh
   helm upgrade <release-name> percona/pmm-ha --namespace <namespace> \
     --version <chart-version> --reuse-values --set replicas=1
   ```

Even with the leader on pmm-ha-0, expect PMM to be unavailable for about a minute: the
change to `PMM_HA_PEERS` also recreates pmm-ha-0, which is by then the only PMM server.

# Need help?

**Commercial Support**  | **Community Support** |
:-: | :-: |
| <br/>Enterprise-grade assistance for your mission-critical database deployments in containers and Kubernetes. Get expert guidance for complex tasks like multi-cloud replication, database migration and building platforms.<br/><br/>  | <br/>Connect with our engineers and fellow users for general questions, troubleshooting, and sharing feedback and ideas.<br/><br/>  | 
| **[Get Percona Support](https://hubs.ly/Q02ZTH8Q0)** | **[Visit our Forum](https://forums.percona.com/)** |
