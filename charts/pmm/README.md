# Percona Monitoring and Management (PMM)

## Introduction

PMM is an open source database monitoring, observability and management tool.

Check more info here: https://docs.percona.com/percona-monitoring-and-management/3/

## Prerequisites

- Kubernetes 1.22+
- Helm 3.2.0+
- PV provisioner support in the underlying infrastructure

## Installing the Chart

To install the chart with the release name `pmm`:

```sh
helm repo add percona https://percona.github.io/percona-helm-charts/
helm install pmm percona/pmm
```

The command deploys PMM on the Kubernetes cluster in the default configuration. The [Parameters](#parameters) section lists the parameters that can be configured during installation.

> **Tip**: List all releases using `helm list`

## Uninstalling the Chart

To uninstall `pmm` deployment:

```sh
helm uninstall pmm
```

This command takes a release name and uninstalls the release.

It removes all of the resources associated with the last release of the chart as well as the release history.

## Parameters

### Percona Monitoring and Management (PMM) parameters

| Name                                 | Description                                                                                                                                                                                                                                   | Value                |
| ------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |----------------------|
| `image.repository`                   | PMM image repository                                                                                                                                                                                                                          | `percona/pmm-server` |
| `image.pullPolicy`                   | PMM image pull policy                                                                                                                                                                                                                         | `IfNotPresent`       |
| `image.tag`                          | PMM image tag (immutable tags are recommended)                                                                                                                                                                                                | `3.12.0`             |
| `image.imagePullSecrets`             | Global Docker registry secret names as an array                                                                                                                                                                                               | `[]`                 |
| `pmmEnv.PMM_ENABLE_UPDATES`          | Enables a periodic check for new PMM versions as well as the ability to apply upgrades using the UI (needs to be disabled in k8s environment as updates are rolled out with 'helm update')                                                        | `0`                  |
| `pmmResources`                       | optional [Resources](https://kubernetes.io/docs/concepts/configuration/manage-resources-containers/) requested for [PMM container](https://docs.percona.com/percona-monitoring-and-management/setting-up/server/index.html#set-up-pmm-server) | `{}`                 |
| `readyProbeConf.initialDelaySeconds` | Number of seconds after the container has started before readiness probes is initiated                                                                                                                                                        | `1`                  |
| `readyProbeConf.periodSeconds`       | How often (in seconds) to perform the probe                                                                                                                                                                                                   | `5`                  |
| `readyProbeConf.failureThreshold`    | When a probe fails, Kubernetes will try failureThreshold times before giving up                                                                                                                                                               | `6`                  |


### PMM secrets

| Name                  | Description                                                                                                                                                                        | Value        |
| --------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------ |
| `secret.name`         | Defines the name of the k8s secret that holds passwords and other secrets                                                                                                          | `pmm-secret` |
| `secret.annotations`  | Defines the annotations of the k8s secret that holds passwords and other secrets                                                                                                   | `{}`         |
| `secret.create`       | If true, the chart creates the Secret. Otherwise you create it, and all of its keys reach PMM Server as environment variables, unless `secret.usePasswordFiles` is true: see "Credentials as files". | `true`       |
| `secret.pmm_password` | Initial PMM password - it changes only on the first deployment, ignored if PMM was already provisioned and just restarted. If PMM admin password is not set, it will be generated. | `""`         |
| `secret.usePasswordFiles` | Give PMM Server its credentials as files mounted from the Secret instead of environment variables. Needs PMM Server 3.11.0 or later. See "Credentials as files". | `false` |
| `secret.secretKeys.adminPasswordKey` | Key in the Secret that holds the PMM admin password. A Secret you created (`secret.create: false`) needs `secret.usePasswordFiles` for any other key than the default: as an environment variable, PMM Server would write it to its log. | `PMM_ADMIN_PASSWORD` |
| `secret.secretKeys.grafanaSecretKeyKey` | Key in the Secret that holds Grafana's secret key. Set it only with `secret.usePasswordFiles`. When empty, the chart mounts no file for Grafana's secret key. | `""` |
| `secret.secretKeys.postgresPasswordKey` | Key in the Secret that holds the password of PMM Server's PostgreSQL user. Set it only with an external PostgreSQL and `secret.usePasswordFiles`. When empty, the chart mounts no file for this password. | `""` |
| `secret.secretKeys.grafanaDbPasswordKey` | Key in the Secret that holds the password of Grafana's PostgreSQL user. Set it only with an external PostgreSQL and `secret.usePasswordFiles`. When empty, the chart mounts no file for this password. | `""` |
| `secret.secretKeys.clickhousePasswordKey` | Key in the Secret that holds the password of PMM Server's ClickHouse user. Set it only with an external ClickHouse and `secret.usePasswordFiles`. When empty, the chart mounts no file for this password. | `""` |
| `secret.secretKeys.clickhouseDatasourcePasswordKey` | Key in the Secret that holds the password of the read-only ClickHouse user of the Query Analytics data source. Set it only with an external ClickHouse and `secret.usePasswordFiles`. When empty, the chart mounts no file for this password. | `""` |
| `secret.secretKeys.grafanaSettings` | Grafana settings that hold a secret, such as `GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET`, each mapped to the key in the Secret that holds it. Set it only with `secret.usePasswordFiles`. See "Credentials as files". | `{}` |
| `secret.secretKeys.vmPasswordKey` | Key in the Secret that holds the password of an external VictoriaMetrics, whose `pmmEnv.PMM_VM_URL` then has the username but no password. Set it only with `secret.usePasswordFiles` and PMM Server 3.12.0 or later. When empty, the chart mounts no file for this password. | `""` |
| `certs`               | Optional certificates, if not provided PMM would use generated self-signed certificates,                                                                                           | `{}`         |

`helm upgrade` keeps the Secret that the chart creates. If an upgrade with an earlier chart version deleted it, set `secret.pmm_password` to the current admin password to have the chart create it again: the chart never fills it with a new random password. The same applies when you change `secret.secretKeys.adminPasswordKey` on an existing release: the chart doesn't move the password to the new key, so it stops the upgrade unless `secret.pmm_password` is set.

### Credentials as files

With `secret.usePasswordFiles: true`, PMM Server gets its credentials as files instead of environment variables:

- The chart mounts the keys that `secret.secretKeys` names from the `secret.name` Secret, read-only and in memory, at `/etc/pmm/secrets`, and points PMM Server at each file with its file variable, such as `PMM_ADMIN_PASSWORD_FILE`.
- The files have mode 0440, so only root and the pod's group can read them. Keep `podSecurityContext.fsGroup` set, as it is by default, or run the container with group 0. Without either, PMM Server exits with `permission denied` on the first file and the pod doesn't start. On OpenShift the cluster sets the group.
- The Secret's keys no longer reach the container as environment variables. Map each Grafana setting that holds a secret, such as the OAuth client secret or the SMTP password, to the key that holds it in `secret.secretKeys.grafanaSettings`. The chart mounts each key at `/etc/pmm/grafana-secrets/<setting>` and sets the setting to a `$__file{}` reference to that file:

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

  When the file reaches the pod another way, set the setting in `pmmEnv` as a `$__file{}` reference to it, for example with a Secret mounted through `extraVolumes` and `extraVolumeMounts`:

  ```yaml
  pmmEnv:
    GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET: $__file{/etc/pmm/oauth/client-secret}
  extraVolumes:
    - name: pmm-config
      emptyDir: {}
    - name: oauth
      secret:
        secretName: pmm-oauth
        defaultMode: 0440
  extraVolumeMounts:
    - name: pmm-config
      mountPath: /usr/local/percona/pmm/config
    - name: oauth
      mountPath: /etc/pmm/oauth
      readOnly: true
  ```

  The `pmm-config` entries repeat the chart's defaults: a list you set replaces the default list.

- With `secret.create: false` and an empty `secret.name` the chart mounts nothing. Use this when the files reach the pod another way, such as the Vault Agent Injector, the CyberArk Secrets Provider or a CSI volume, and name each file in `pmmEnv`, for example `PMM_ADMIN_PASSWORD_FILE: /vault/secrets/admin-password`.
- If your Secret holds Grafana's secret key, for example under `GF_SECURITY_SECRET_KEY`, name that key in `secret.secretKeys.grafanaSecretKeyKey`. Otherwise the key no longer reaches Grafana, which then can't read the data source and contact point secrets it has stored.
- With an external PostgreSQL or ClickHouse, keep the database passwords in your Secret and name their keys in `secret.secretKeys`. Set the connection settings, such as `PMM_POSTGRES_ADDR` and `PMM_CLICKHOUSE_ADDR`, in `pmmEnv`:

  ```yaml
  secret:
    create: false
    name: pmm-secret
    usePasswordFiles: true
    secretKeys:
      postgresPasswordKey: PMM_POSTGRES_DBPASSWORD
      grafanaDbPasswordKey: GF_DATABASE_PASSWORD
      clickhousePasswordKey: PMM_CLICKHOUSE_PASSWORD
      clickhouseDatasourcePasswordKey: PMM_CLICKHOUSE_DATASOURCE_PASSWORD
  pmmEnv:
    PMM_POSTGRES_ADDR: pg.example.com:5432
    PMM_CLICKHOUSE_ADDR: clickhouse.example.com:9000
  ```

  With the built-in databases, leave these keys empty: PMM Server doesn't apply the passwords to them, and a ClickHouse password other than the default breaks Query Analytics.
- With an external VictoriaMetrics that needs a password, name its key in `secret.secretKeys.vmPasswordKey` and set `PMM_VM_URL` in `pmmEnv` with the username but without the password, such as `http://pmm@victoriametrics.example.com:8428/`. This needs PMM Server 3.12.0 or later.
- The chart stops the install or upgrade in these cases:
    - `pmmEnv` sets a credential as an environment variable, or `pmmEnv.PMM_VM_URL` has a password.
    - `pmmEnv.GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET` holds the client secret itself rather than a `$__file{}` reference.
    - `secret.secretKeys.grafanaSettings` names a setting that Grafana doesn't read (upper-case `GF_<SECTION>_<KEY>`) or that PMM Server passes to Grafana itself, has an empty key, names a setting that `pmmEnv` also sets, is set without `secret.usePasswordFiles` or without `secret.name`, or, with `secret.create: true`, maps anything but the OAuth client secret, or maps it while `secret.GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET` is empty.
    - `secret.create` is true, `secret.GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET` is set, and neither `secret.secretKeys.grafanaSettings` nor `pmmEnv` passes it to Grafana.
    - `pmmEnv` sets the file variable of a credential that the chart mounts, such as `PMM_ADMIN_PASSWORD_FILE`. The chart sets that variable itself and its value wins, so the file you name would never be read.
    - The Secret lacks a key that `secret.secretKeys` or `secret.secretKeys.grafanaSettings` names, or holds an empty value under it.
    - `secret.create` is true and `secret.secretKeys` names a key for a credential other than the admin password: the Secret that the chart creates holds only the admin password.
    - `secret.name` is set and `secret.secretKeys` names no key to mount from it.
    - The Secret has a `GF_SECURITY_SECRET_KEY` key and `secret.secretKeys.grafanaSecretKeyKey` is empty.
    - A Secret you created holds other keys that reached PMM Server as environment variables, such as `GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET`. The message lists them. Name the key of a credential, such as `PMM_POSTGRES_DBPASSWORD`, in `secret.secretKeys`. Map each Grafana secret in `secret.secretKeys.grafanaSettings`, set each plain setting in `pmmEnv`, or remove the key from the Secret if PMM Server doesn't need it.
    - `image.tag` is a PMM Server version before 3.11.0, or before 3.12.0 with `secret.secretKeys.vmPasswordKey` set.

  The checks of a Secret you created need access to the cluster, so `helm template` skips them.

  The chart compares `image.tag` only when it starts with a version number, such as `3.11.0` or `3.11`. It can't check any other tag, such as `3`, `latest` or one of your own: make sure that image is PMM Server 3.11.0 or later, or 3.12.0 or later with `secret.secretKeys.vmPasswordKey`.

PMM Server reads the files when it starts. Restart it after you change a credential: `kubectl rollout restart statefulset <name>`. With `upgrade.strategy: recreate` a rollout restart doesn't replace the pod, so delete it instead: `kubectl delete pod <name>-0`.

Switching to files doesn't change the credentials or remove the copies made while they were environment variables. To retire those, change the credentials after you switch.


### PMM encryption key

PMM encrypts the credentials of monitored services with a key stored at `/srv/pmm-encryption.key` on the PMM data volume, or at `PMM_ENCRYPTION_KEY_PATH` when `pmmEnv` overrides it. By default the chart also keeps a copy of that key in a Kubernetes secret, so the credentials stay readable if the data volume is lost while the database survives, which is possible when PMM is pointed at an external PostgreSQL.

The key on the data volume is the one PMM encrypted with, and it always takes precedence: the secret is only read to restore a key when the volume has none, so restarts, upgrades and reinstalls over retained data keep working. The copy is brought in line with the volume when the pod starts, so restart the pod after rotating the key.

The secret is named `<fullname>-encryption-key` unless `encryptionKey.secretName` overrides it. It is not owned by the Helm release, so it outlives `helm uninstall`. Back up the key it holds together with the rest of your PMM configuration:

```sh
kubectl get secret <fullname>-encryption-key -o jsonpath='{.data.key}' | base64 -d > pmm-encryption.key
```

To supply your own key, or to restore a backed-up one, create the secret from the key file before installing the chart:

```sh
kubectl create secret generic <fullname>-encryption-key --from-file=key=pmm-encryption.key
```

The key must be a base64-encoded Tink keyset. Generate a new one with `pmm-encryption-rotation`, which ships in the PMM Server image; see [PMM data encryption](https://docs.percona.com/percona-monitoring-and-management/3/admin/security/data_encryption.html):

```sh
docker run --rm --entrypoint /usr/sbin/pmm-encryption-rotation percona/pmm-server:3 --generate-key > pmm-encryption.key
```

| Name                                 | Description                                                                                                                                                                                                                                                          | Value           |
| ------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------- |
| `encryptionKey.backupToSecret`       | Keep a copy of the PMM encryption key in a Kubernetes secret. Grants the PMM pod's service account create on secrets in the release namespace, plus get and update on the key secret itself; since `serviceAccount.create` is false by default that is the namespace's `default` service account, so every pod in the namespace running as it gets the same rights: install PMM in a namespace of its own. Token automount is turned off for the PMM pod and only the init container that manages the secret gets a token; mount one through `extraVolumes` and `extraVolumeMounts` if something in the PMM container needs the Kubernetes API. The key has to be on the data volume, so rendering fails when `pmmEnv.PMM_ENCRYPTION_KEY_PATH` or `extraVolumeMounts` put it anywhere else. | `true`          |
| `encryptionKey.secretName`           | Name of the secret holding the copy of the encryption key. Defaults to `<fullname>-encryption-key`.                                                                                                                                                                   | `""`            |
| `encryptionKey.image.repository`     | Repository for the image used to reconcile the key secret                                                                                                                                                                                                            | `alpine/kubectl` |
| `encryptionKey.image.tag`            | Tag for the image used to reconcile the key secret                                                                                                                                                                                                                   | `1.34.1`        |
| `encryptionKey.image.pullPolicy`     | Pull policy for the image used to reconcile the key secret                                                                                                                                                                                                           | `IfNotPresent`  |
| `encryptionKey.resources`            | Optional [resources](https://kubernetes.io/docs/concepts/configuration/manage-resources-containers/) requested for the encryption key init containers                                                                                                                 | `{}`            |


### PMM network configuration

| Name                              | Description                                                                                                                                    | Value                 |
| --------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------- | --------------------- |
| `service.name`                    | Service name that is dns name monitoring services would send data to. `monitoring-service` used by default by pmm-client in Percona operators. | `monitoring-service`  |
| `service.type`                    | Kubernetes Service type                                                                                                                        | `NodePort`            |
| `service.ports[0].port`           | https port number                                                                                                                              | `443`                 |
| `service.ports[0].targetPort`     | target port to map for statefulset and ingress                                                                                                 | `https`               |
| `service.ports[0].protocol`       | protocol for https                                                                                                                             | `TCP`                 |
| `service.ports[0].name`           | port name                                                                                                                                      | `https`               |
| `service.ports[1].port`           | http port number                                                                                                                               | `80`                  |
| `service.ports[1].targetPort`     | target port to map for statefulset and ingress                                                                                                 | `http`                |
| `service.ports[1].protocol`       | protocol for http                                                                                                                              | `TCP`                 |
| `service.ports[1].name`           | port name                                                                                                                                      | `http`                |
| `ingress.enabled`                 | -- Enable ingress controller resource                                                                                                          | `false`               |
| `ingress.nginxInc`                | -- Using ingress controller from NGINX Inc                                                                                                     | `false`               |
| `ingress.annotations`             | -- Ingress annotations configuration                                                                                                           | `{}`                  |
| `ingress.community.annotations`   | -- Ingress annotations configuration for community managed ingress (nginxInc = false)                                                          | `{}`                  |
| `ingress.ingressClassName`        | -- Sets the ingress controller class name to use.                                                                                              | `""`                  |
| `ingress.hosts[0].host`           | hostname                                                                                                                                       | `chart-example.local` |
| `ingress.hosts[0].paths`          | path mapping                                                                                                                                   | `[]`                  |
| `ingress.pathType`                | -- How ingress paths should be treated.                                                                                                        | `Prefix`              |
| `ingress.tls`                     | -- Ingress TLS configuration                                                                                                                   | `[]`                  |


### PMM storage configuration

| Name                       | Description                                                                                                                                                                             | Value         |
| -------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------- |
| `storage.name`             | name of PVC                                                                                                                                                                             | `pmm-storage` |
| `storage.storageClassName` | optional PMM data Persistent Volume Storage Class                                                                                                                                       | `""`          |
| `storage.size`             | size of storage [depends](https://docs.percona.com/percona-monitoring-and-management/setting-up/server/index.html#set-up-pmm-server) on number of monitored services and data retention | `10Gi`        |
| `storage.dataSource`       | VolumeSnapshot to start from                                                                                                                                                            | `{}`          |
| `storage.selector`         | select existing PersistentVolume                                                                                                                                                        | `{}`          |


### PMM kubernetes configurations

| Name                         | Description                                                                                                         | Value                 |
| ---------------------------- | ------------------------------------------------------------------------------------------------------------------- | --------------------- |
| `nameOverride`               | String to partially override common.names.fullname template with a string (will prepend the release name)           | `""`                  |
| `extraLabels`                | Labels to add to all deployed objects                                                                               | `{}`                  |
| `serviceAccount.create`      | Specifies whether a ServiceAccount should be created                                                                | `false`               |
| `serviceAccount.annotations` | Annotations for service account. Evaluated as a template. Only used if `create` is `true`.                          | `{}`                  |
| `serviceAccount.name`        | Name of the service account to use. If not set and create is true, a name is generated using the fullname template. | `""`                  |
| `podAnnotations`             | Pod annotations                                                                                                     | `{}`                  |
| `podSecurityContext`         | Configure Pods Security Context                                                                                     | `{}`                  |
| `securityContext`            | Configure Container Security Context                                                                                | `{}`                  |
| `nodeSelector`               | Node labels for pod assignment                                                                                      | `{}`                  |
| `tolerations`                | Tolerations for pod assignment                                                                                      | `[]`                  |
| `affinity`                   | Affinity for pod assignment                                                                                         | `{}`                  |


Specify each parameter using the `--set key=value[,key=value]` or `--set-string key=value[,key=value]` arguments to `helm install`. For example,

```sh
helm install pmm \
  --set service.type="NodePort" \
  --set storage.storageClassName="linode-block-storage-retain" \
    percona/pmm
```

The above command installs PMM with the Service network type set to `NodePort` and storage class to `linode-block-storage-retain` for persistence storage on LKE.

> NOTE: Once this chart is deployed, it is impossible to change the application's access credentials, such as password, using Helm. To change these application credentials after deployment, delete any persistent volumes (PVs) used by the chart and re-deploy it, or use the application's built-in administrative tools if available.

Alternatively, a YAML file that specifies the values for the above parameters can be provided while installing the chart. For example:

```sh
helm install pmm -f values.yaml percona/pmm
```

> **Tip**: You can use the default [values.yaml](values.yaml) or get them from chart definition: `helm show values percona/pmm > values.yaml`

## Configuration and installation details

### [Image tags](https://kubernetes.io/docs/concepts/containers/images/#updating-images)

It is strongly recommended to use immutable tags in a production environment. This ensures your deployment does not change automatically if the same tag is updated with a different image.

Percona will release a new chart updating its containers if a new version of the main container is available, there are any significant changes, or critical vulnerabilities exist.

### PMM admin password

PMM admin password would be set only on the first deployment. That setting is ignored if PMM was already provisioned and just restarted and/or updated. In real-life situations it is recommended to create the `pmm-secret` secret manually before the release and set `secret.create` to false. The chart then won't overwrite secret during install or upgrade and values.yaml won't contain any secret.

If PMM admin password is not set explicitly (default), it will be generated.

To get admin password execute:

```sh
kubectl get secret pmm-secret -o jsonpath='{.data.PMM_ADMIN_PASSWORD}' | base64 --decode
```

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

### PMM updates

By default UI update feature is disabled and should not be enabled. Do not modify that parameter or add it while modifying the custom `values.yaml` file:

```yaml
pmmEnv:
  PMM_ENABLE_UPDATES: "0"
```

Before updating the helm chart,  it is recommended to pre-pull the image on the node where PMM is running, as the PMM images could be large and could take time to download

PMM updates should happen in a standard way:

```sh
helm repo update percona
helm upgrade pmm -f values.yaml percona/pmm
```

This will check updates in the repo and upgrade deployment if the updates are available.

### [PMM environment variables](https://docs.percona.com/percona-monitoring-and-management/setting-up/server/docker.html#environment-variables)

In case you want to add extra environment variables (useful for advanced operations like custom init scripts), you can use the `pmmEnv` property.

```yaml
pmmEnv:
  PMM_ENABLE_UPDATES: "0"
  PMM_DATA_RETENTION: "2160h" # 90 days
```

### Kubernetes cluster monitoring for Percona Everest (optional)

[Percona Everest](https://github.com/openeverest/openeverest) ships database metrics to a PMM instance through its `MonitoringConfig` custom resource. That mechanism only needs the VictoriaMetrics Operator CRDs (`VMAgent`) to be present in the cluster — Everest itself no longer bundles or installs the operator.

If you also want full Kubernetes cluster infrastructure metrics (nodes, pods, `kube-state-metrics`) shipped into this PMM instance — the way Everest used to bundle by default — you can recreate that setup yourself with a handful of commands. None of this is required for Everest's core "ship database metrics to PMM" flow; it only adds cluster-wide infra visibility.

1. Install the VictoriaMetrics Operator. It provides the `VMAgent` CRD that Everest's `MonitoringConfig` controller uses, as well as the `VMServiceScrape`/`VMNodeScrape`/`VMPodScrape` CRDs used by the scrape resources below:

   ```sh
   helm repo add vm https://victoriametrics.github.io/helm-charts/
   helm repo update

   helm install vm-operator vm/victoria-metrics-operator \
     --namespace everest-monitoring --create-namespace \
     --set admissionWebhooks.enabled=true
   ```

   > Use the same namespace here as the `monitoringNamespace` value configured for the `everest` Helm chart (`everest-monitoring` by default), since that is the namespace Everest's controller uses for the `VMAgent` and credentials `Secret` it creates.

2. Install `kube-state-metrics` to expose cluster/object-level metrics:

   ```sh
   helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
   helm repo update

   helm install kube-state-metrics prometheus-community/kube-state-metrics \
     --namespace everest-monitoring
   ```

3. Apply the scrape resources so the operator starts collecting `kube-state-metrics`, cAdvisor, kubelet, and PMM-client pod metrics. The cAdvisor scrape hits each node's kubelet directly on `/metrics/cadvisor` rather than proxying through the API server, since recent VictoriaMetrics Operator versions no longer grant the `VMAgent` service account `nodes/proxy` RBAC by default (that permission can be used for privilege escalation, see [VictoriaMetrics/operator#1753](https://github.com/VictoriaMetrics/operator/issues/1753)):

   ```sh
   kubectl apply -n everest-monitoring -f - <<'EOF'
   apiVersion: operator.victoriametrics.com/v1beta1
   kind: VMServiceScrape
   metadata:
     name: kube-state-metrics
   spec:
     jobLabel: app.kubernetes.io/name
     namespaceSelector: {}
     endpoints:
       - scheme: http
         port: http
         honorLabels: true
     selector:
       matchLabels:
         app.kubernetes.io/name: kube-state-metrics
   ---
   apiVersion: operator.victoriametrics.com/v1beta1
   kind: VMNodeScrape
   metadata:
     name: pmm-vm-cadvisor-metrics
   spec:
     scheme: "https"
     interval: "10s"
     honorLabels: true
     scrapeTimeout: "2s"
     path: /metrics/cadvisor
     selector: {}
     tlsConfig:
       insecureSkipVerify: true
       caFile: "/var/run/secrets/kubernetes.io/serviceaccount/ca.crt"
     bearerTokenFile: "/var/run/secrets/kubernetes.io/serviceaccount/token"
     relabelConfigs:
       - action: labelmap
         regex: __meta_kubernetes_node_label_(.+)
     metricRelabelConfigs:
       - action: labeldrop
         regex: cloud_google_com.*
       - source_labels: [namespace, pod]
         target_label: node_name
         regex: (.+);(.+)
         replacement: $1-$2
   ---
   apiVersion: operator.victoriametrics.com/v1beta1
   kind: VMNodeScrape
   metadata:
     name: pmm-vm-kubelet-metrics
   spec:
     bearerTokenFile: /var/run/secrets/kubernetes.io/serviceaccount/token
     honorLabels: true
     interval: 30s
     metricRelabelConfigs:
       - action: labeldrop
         regex: (uid)
       - action: labeldrop
         regex: (id|name)
       - action: drop
         regex: (rest_client_request_duration_seconds_bucket|rest_client_request_duration_seconds_sum|rest_client_request_duration_seconds_count)
         source_labels: [__name__]
       - action: labeldrop
         regex: cloud_google_com.*
     relabelConfigs:
       - action: labelmap
         regex: __meta_kubernetes_node_label_(.+)
       - sourceLabels: [__metrics_path__]
         targetLabel: metrics_path
       - replacement: kubelet
         targetLabel: job
     scheme: https
     scrapeTimeout: 5s
     tlsConfig:
       caFile: /var/run/secrets/kubernetes.io/serviceaccount/ca.crt
       insecureSkipVerify: true
   ---
   apiVersion: operator.victoriametrics.com/v1beta1
   kind: VMPodScrape
   metadata:
     name: pmm-vm-pod-scrape
   spec:
     podMetricsEndpoints:
       - port: metrics
         scheme: http
     selector:
       matchLabels:
         monitored-by: vm-operator
   EOF
   ```

4. Create a `MonitoringConfig` in Everest pointing at this PMM instance (see the [Everest monitoring documentation](https://docs.percona.com/everest/monitoring/overview.html)). Everest's `MonitoringConfig` controller will create a `VMAgent` resource using the operator installed above, which both ships database metrics and remote-writes the cluster metrics collected by the scrape resources above into this PMM instance.

To remove the optional cluster-monitoring setup, reverse the steps above:

```sh
kubectl delete -n everest-monitoring \
  vmservicescrape/kube-state-metrics \
  vmnodescrape/pmm-vm-cadvisor-metrics vmnodescrape/pmm-vm-kubelet-metrics \
  vmpodscrape/pmm-vm-pod-scrape
helm uninstall kube-state-metrics --namespace everest-monitoring
helm uninstall vm-operator --namespace everest-monitoring
```

# Need help?

**Commercial Support**  | **Community Support** |
:-: | :-: |
| <br/>Enterprise-grade assistance for your mission-critical database deployments in containers and Kubernetes. Get expert guidance for complex tasks like multi-cloud replication, database migration and building platforms.<br/><br/>  | <br/>Connect with our engineers and fellow users for general questions, troubleshooting, and sharing feedback and ideas.<br/><br/>  | 
| **[Get Percona Support](https://hubs.ly/Q02ZTH8Q0)** | **[Visit our Forum](https://forums.percona.com/)** |
