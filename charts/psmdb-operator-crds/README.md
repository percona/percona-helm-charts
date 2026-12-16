# Percona Operator for MongoDB CRDs

This chart installs the Custom Resource Definitions (CRDs) required by the [Percona Operator for MongoDB](https://github.com/percona/percona-helm-charts/tree/main/charts/psmdb-operator).
Useful links:
- [Operator Github repository](https://github.com/percona/percona-server-mongodb-operator)
- [Operator Documentation](https://www.percona.com/doc/kubernetes-operator-for-psmongodb/index.html)

## Pre-requisites
* Kubernetes 1.32+
* Helm v3 or v4 (Helm 3.17.0+ if you want to use `--take-ownership`)
* Permissions to create cluster-scoped resources (`CustomResourceDefinition`)

## Custom Resource Definitions

| Kind                              | CRD name                                              | Description                                                                                                   |
| --------------------------------- | ----------------------------------------------------- | ------------------------------------------------------------------------------------------------------------- |
| `PerconaServerMongoDB`            | `perconaservermongodbs.psmdb.percona.com`             | A MongoDB cluster managed by the operator                                                                     |
| `PerconaServerMongoDBBackup`      | `perconaservermongodbbackups.psmdb.percona.com`       | A backup of a MongoDB cluster                                                                                 |
| `PerconaServerMongoDBRestore`     | `perconaservermongodbrestores.psmdb.percona.com`      | A restore operation for a MongoDB cluster                                                                     |
| `PerconaServerMongoDBClusterSync` | `perconaservermongodbclustersyncs.psmdb.percona.com`  | A Percona ClusterSync for MongoDB (PCSM) replication job for migrating data into an operator-managed cluster |

> **Note:** CRDs are cluster-scoped. The `--namespace` passed to Helm only defines where the Helm release metadata is stored.

# Installation

## Installing the chart

Install the CRD chart first, then the operator:

```sh
helm repo add percona https://percona.github.io/percona-helm-charts/
helm install psmdb-operator-crds percona/psmdb-operator-crds --version 1.24.0 --namespace psmdb --create-namespace
helm install psmdb-operator percona/psmdb-operator --version 1.24.0 --namespace psmdb --skip-crds
```

> **Warning:** Always pass `--skip-crds` when installing the operator chart while this chart manages the CRDs. Unlike Helm 3, Helm 4 applies the operator chart's `crds/` directory with server-side apply on `helm install` (and on the first `helm upgrade --install`) even when the CRDs already exist:
>
> * **If this chart was installed with Helm 4:** both use the same field manager, so Helm overwrites the live CRDs without an error. This removes the Helm ownership metadata and `helm.sh/resource-policy: keep` annotation from the live CRDs (the next `helm upgrade` of this chart restores them). Installing an **older** operator chart — for example in another namespace — silently replaces the CRDs with its older version; Kubernetes then drops newer fields from your custom resources on their next update, and clusters using those fields can go to the `error` state.
> * **If this chart was installed with Helm 3 (or with `--server-side=false`):** `helm install` with Helm 4 fails with field conflicts when the CRD versions differ.
>
> `helm upgrade` on an existing operator release doesn't apply `crds/`, so `--skip-crds` is needed only when installing a new release (`helm install` or the first `helm upgrade --install`). It works with Helm 3 too.

> **Note:** If the CRDs are already in the cluster (installed by the operator chart from its `crds/` directory), see [Migrating from the `crds/` directory](#migrating-from-the-crds-directory).

The chart can be customized using the following configurable parameters:

| Parameter      | Description                                                                                                                                  | Default |
| -------------- | -------------------------------------------------------------------------------------------------------------------------------------------- | ------- |
| `preserveCrds` | Add the `helm.sh/resource-policy: keep` annotation to the CRDs so they survive `helm uninstall`. Set to `false` to let uninstall remove them | `true`  |

Specify parameters using `--set key=value[,key=value]` argument to `helm install`

Alternatively a YAML file that specifies the values for the parameters can be provided like this:

```sh
helm install psmdb-operator-crds -f values.yaml percona/psmdb-operator-crds --namespace psmdb
```

# Upgrading

Upgrade the CRDs **first**, then the operator:

```sh
helm repo update
helm upgrade psmdb-operator-crds percona/psmdb-operator-crds --version 1.24.0 --namespace psmdb
helm upgrade psmdb-operator percona/psmdb-operator --version 1.24.0 --namespace psmdb
```

## Migrating from the `crds/` directory

If you installed the operator chart without this CRD chart, the CRDs came from the operator chart's `crds/` directory. `helm upgrade` never upgrades those CRDs, and they lack the Helm ownership metadata this chart needs to manage them. Installing this chart over them fails with an `invalid ownership metadata` error.

To move the existing CRDs to this chart (taking ownership), use one of the options below. Your existing clusters and other custom resources are not affected.

### Option 1: Use `--take-ownership` (Helm 3.17.0+)

```sh
helm upgrade --install psmdb-operator-crds percona/psmdb-operator-crds --version 1.24.0 --namespace psmdb --take-ownership
```

### Option 2: Add ownership metadata manually (Helm < 3.17.0)

Add the Helm labels and annotations, then install the chart as usual. The release name and namespace must match the ones you use for the CRD chart:

```sh
CRDS=(perconaservermongodbs.psmdb.percona.com perconaservermongodbbackups.psmdb.percona.com perconaservermongodbclustersyncs.psmdb.percona.com perconaservermongodbrestores.psmdb.percona.com)
kubectl label crds "${CRDS[@]}" app.kubernetes.io/managed-by=Helm --overwrite
kubectl annotate crds "${CRDS[@]}" meta.helm.sh/release-name=psmdb-operator-crds --overwrite
kubectl annotate crds "${CRDS[@]}" meta.helm.sh/release-namespace=psmdb --overwrite
helm upgrade --install psmdb-operator-crds percona/psmdb-operator-crds --version 1.24.0 --namespace psmdb
```

# Uninstalling

> **Warning:** Deleting the CRDs deletes every custom resource stored under them, i.e. **all your MongoDB clusters, backups and restores**. Uninstalling the `percona/psmdb-operator-crds` chart should be approached with caution.

## Protecting CRDs from deletion

A GitOps tool (Flux, Argo CD, etc.) can delete the CRDs accidentally by pruning or reinstalling the chart. To guard against that, the chart sets `preserveCrds: true` by default, which adds the [`helm.sh/resource-policy: keep`](https://helm.sh/docs/howto/charts_tips_and_tricks/#tell-helm-not-to-uninstall-a-resource) annotation to the CRDs. Helm then leaves the CRDs in place on `helm uninstall` instead of deleting them.

```sh
helm uninstall psmdb-operator-crds --namespace psmdb
```

With the default `preserveCrds: true`, the command above removes only the Helm release; the CRDs and your clusters stay in place. If you truly want the CRDs gone, delete them manually:

```sh
kubectl delete crd perconaservermongodbs.psmdb.percona.com perconaservermongodbbackups.psmdb.percona.com perconaservermongodbclustersyncs.psmdb.percona.com perconaservermongodbrestores.psmdb.percona.com
```

If you deliberately want `helm uninstall` to remove the CRDs (for example, in an ephemeral test cluster), install or upgrade the chart with `--set preserveCrds=false` before uninstalling.

# Troubleshooting

### Error: "invalid ownership metadata" when installing the CRD chart

If you see an error like:

```
Error: invalid ownership metadata; label validation error: missing key "app.kubernetes.io/managed-by"
```

the CRDs were previously installed via the `crds/` directory and lack Helm ownership metadata. Follow [Migrating from the `crds/` directory](#migrating-from-the-crds-directory) to fix it.

# Need help?

**Commercial Support**  | **Community Support** |
:-: | :-: |
| <br/>Enterprise-grade assistance for your mission-critical database deployments in containers and Kubernetes. Get expert guidance for complex tasks like multi-cloud replication, database migration and building platforms.<br/><br/>  | <br/>Connect with our engineers and fellow users for general questions, troubleshooting, and sharing feedback and ideas.<br/><br/>  | 
| **[Get Percona Support](https://hubs.ly/Q02ZTH8Q0)** | **[Visit our Forum](https://forums.percona.com/)** |
