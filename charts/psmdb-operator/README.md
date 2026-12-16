# Percona Operator for MongoDB

Percona Operator for MongoDB allows users to deploy and manage Percona Server for MongoDB Clusters on Kubernetes.
Useful links:
- [Operator Github repository](https://github.com/percona/percona-server-mongodb-operator)
- [Operator Documentation](https://www.percona.com/doc/kubernetes-operator-for-psmongodb/index.html)

## Pre-requisites
* Kubernetes 1.32+
* Helm v3 or v4

# Installation

This chart will deploy the Operator Pod for the further Percona Server for MongoDB creation in Kubernetes.

## Custom Resource Definitions

By default, `helm install` installs the operator Custom Resource Definitions (CRDs) from this chart's `crds/` directory. `helm upgrade` never upgrades CRDs in `crds/`.

Alternatively, you can install the CRDs with the separate [psmdb-operator-crds](https://github.com/percona/percona-helm-charts/tree/main/charts/psmdb-operator-crds) chart **before** installing the operator. This lets you upgrade the CRDs with `helm upgrade`. See the CRD chart [README](https://github.com/percona/percona-helm-charts/tree/main/charts/psmdb-operator-crds) for install, upgrade and migration instructions.

When the CRDs are already installed in the cluster, install the operator with `--skip-crds` (applies to `helm install` and the first `helm upgrade --install`; works with both Helm 3 and Helm 4):

```sh
helm install my-operator percona/psmdb-operator --version 1.24.0 --namespace my-namespace --skip-crds
```

> **Note:** Helm 3 skips CRDs that already exist, but Helm 4 applies `crds/` with server-side apply on `helm install` even when the CRDs exist:
>
> * **Existing CRDs installed with Helm 4** (for example, by [psmdb-operator-crds](https://github.com/percona/percona-helm-charts/tree/main/charts/psmdb-operator-crds)): Helm overwrites them without an error. For CRDs managed by `psmdb-operator-crds`, this strips the Helm ownership metadata and `helm.sh/resource-policy: keep` annotation from the live CRDs; an older operator chart silently replaces the CRDs with its older version, and Kubernetes then drops the newer fields from your custom resources when they are next updated.
> * **Existing CRDs installed with Helm 3 or `kubectl apply`:** if the versions differ, the install fails with field conflicts.

## Installing the chart

```sh
helm repo add percona https://percona.github.io/percona-helm-charts/
helm install my-operator percona/psmdb-operator --version 1.24.0 --namespace my-namespace --create-namespace
```

The chart can be customized using the following configurable parameters:

| Parameter                    | Description                                                                                                  | Default                                     |
| ---------------------------- | ------------------------------------------------------------------------------------------------------------ | ------------------------------------------- |
| `image.repository`           | PSMDB Operator Container image name                                                                          | `percona/percona-server-mongodb-operator`   |
| `image.tag`                  | PSMDB Operator Container image tag                                                                           | `1.24.0`                                    |
| `image.pullPolicy`           | PSMDB Operator Container pull policy                                                                         | `IfNotPresent`                              |
| `imagePullSecrets`           | PSMDB Operator Pod pull secret                                                                               | `[]`                                        |
| `replicaCount`               | PSMDB Operator Pod quantity                                                                                  | `1`                                         |
| `podDisruptionBudget.enabled` | Create a PodDisruptionBudget for the operator Deployment                                                    | `false`                                     |
| `podDisruptionBudget.maxUnavailable` | PDB maxUnavailable                                                                                   | `1`                                         |
| `podDisruptionBudget.minAvailable` | PDB minAvailable. Do not set together with maxUnavailable                                              | unset                                       |
| `revisionHistoryLimit`       | Quantity of old ReplicaSets to retain for rollback purposes                                                  | `10`                                        |
| `tolerations`                | List of node taints to tolerate                                                                              | `[]`                                        |
| `hostAliases`                | Pod host aliases added to the operator Pod's /etc/hosts                                                      | `[]`                                        |
| `annotations`                | PSMDB Operator Deployment annotations                                                                        | `{}`                                        |
| `podAnnotations`             | PSMDB Operator Pod annotations                                                                               | `{}`                                        |
| `labels`                     | PSMDB Operator Deployment labels                                                                             | `{}`                                        |
| `podLabels`                  | PSMDB Operator Pod labels                                                                                    | `{}`                                        |
| `resources`                  | Resource requests and limits                                                                                 | `{}`                                        |
| `nodeSelector`               | Labels for Pod assignment                                                                                    | `{}`                                        |
| `podSecurityContext`         | Pod Security Context                                                                                         | `{}`                                        |
| `watchNamespace`             | Set when a different from default namespace is needed to watch (comma separated if multiple needed)          | `""`                                        |
| `certManagerNamespace`       | Namespace where cert-manager is installed (used only in namespaced/non-cluster-wide mode)                    | `cert-manager`                              |
| `createNamespace`            | Set if you want to create watched namespaces with helm                                                       | `false`                                     |
| `rbac.create`                | If false RBAC will not be created. RBAC resources will need to be created manually                           | `true`                                      |
| `securityContext`            | Container Security Context                                                                                   | `{}`                                        |
| `serviceAccount.create`      | If false the ServiceAccounts will not be created. The ServiceAccounts must be created manually               | `true`                                      |
| `serviceAccount.annotations` | PSMDB Operator ServiceAccount annotations                                                                    | `{}`                                        |
| `logStructured`              | Force PSMDB operator to print JSON-wrapped log messages                                                      | `false`                                     |
| `logLevel`                   | PSMDB Operator logging level                                                                                 | `INFO`                                      |
| `disableTelemetry`           | Disable sending PSMDB Operator telemetry data to Percona                                                     | `false`                                     |
| `maxConcurrentReconciles`    | Number of concurrent workers that can reconcile resources in Percona Server for MongoDB clusters in parallel | `1`                                         |
| `livenessProbe`              | Liveness probe for the operator container (served on the `health` port). Set to `null` to disable            | `{httpGet: {path: /healthz, port: health}}` |
| `readinessProbe`             | Readiness probe for the operator container (served on the `health` port). Set to `null` to disable           | `{httpGet: {path: /readyz, port: health}}`  |
| `env.reconcileInterval`      | PSMDB Operator reconciliation interval                                                                       | `5s`                                        |
| `env.backupReconcileInterval`   | Reconciliation interval of the backup controller (minimum `5s`)                                         | `5s`                                        |
| `env.restoreReconcileInterval`  | Reconciliation interval of the restore controller (minimum `5s`)                                        | `5s`                                        |

Specify parameters using `--set key=value[,key=value]` argument to `helm install`

Alternatively a YAML file that specifies the values for the parameters can be provided like this:

```sh
helm install psmdb-operator -f values.yaml percona/psmdb-operator
```

## Upgrading the chart

Upgrading the operator is a two-step process: upgrade the CRDs first, then upgrade the operator.

### Step 1: Upgrade the CRDs

The procedure depends on how the CRDs were originally installed:

- **Using the [psmdb-operator-crds](https://github.com/percona/percona-helm-charts/tree/main/charts/psmdb-operator-crds) chart:** follow the [upgrade instructions](https://github.com/percona/percona-helm-charts/tree/main/charts/psmdb-operator-crds#upgrading) in the CRD chart README.
- **From the `crds/` directory of this chart:** Helm does not upgrade these CRDs, so use one of the following options:
  - **Apply the CRDs manually** with `kubectl`:

    ```sh
    kubectl apply --server-side --force-conflicts -f https://raw.githubusercontent.com/percona/percona-server-mongodb-operator/v1.24.0/deploy/crd.yaml
    ```

  - **Migrate the CRDs to the CRD chart** by following [Migrating from the `crds/` directory](https://github.com/percona/percona-helm-charts/tree/main/charts/psmdb-operator-crds#migrating-from-the-crds-directory). Subsequent CRD upgrades can then be performed with `helm upgrade`.

### Step 2: Upgrade the operator

```sh
helm repo update
helm upgrade my-operator percona/psmdb-operator --version 1.24.0 --namespace my-namespace
```

If you installed the operator with custom values, save them and pass them to the upgrade:

```sh
helm get values my-operator --namespace my-namespace -o yaml > my-values.yaml
helm upgrade my-operator percona/psmdb-operator --version 1.24.0 --namespace my-namespace -f my-values.yaml
```

> **Note:** Don't use `helm get values --all` (`-a`) or `--reuse-values`: both keep the default values of the previous chart version, including `image.tag`, so the operator image is not upgraded. If you don't want to save your values to a file, use `--reset-then-reuse-values` (Helm 3.14.0+).

## Deploy the database

To deploy Percona Server for MongoDB run the following command:

```sh
helm install my-db percona/psmdb-db
```

See more about Percona Server for MongoDB deployment in its chart [here](https://github.com/percona/percona-helm-charts/tree/main/charts/psmdb-db) or in the [Helm chart installation guide](https://www.percona.com/doc/kubernetes-operator-for-psmongodb/helm.html).

# Need help?

**Commercial Support**  | **Community Support** |
:-: | :-: |
| <br/>Enterprise-grade assistance for your mission-critical database deployments in containers and Kubernetes. Get expert guidance for complex tasks like multi-cloud replication, database migration and building platforms.<br/><br/>  | <br/>Connect with our engineers and fellow users for general questions, troubleshooting, and sharing feedback and ideas.<br/><br/>  | 
| **[Get Percona Support](https://hubs.ly/Q02ZTH8Q0)** | **[Visit our Forum](https://forums.percona.com/)** |
