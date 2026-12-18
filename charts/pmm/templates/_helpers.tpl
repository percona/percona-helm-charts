{{/*
Expand the name of the chart.
*/}}
{{- define "pmm.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "pmm.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "pmm.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Allows overriding the install namespace in combined charts.
*/}}
{{- define "pmm.namespace" -}}
{{- default .Release.Namespace .Values.namespaceOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Determines whether to include namespace specification.
Includes namespace for:
- Fresh installs
- Upgrades from chart version 1.4.1+ (detected by existing namespace field)
*/}}
{{- define "pmm.includeNamespace" -}}
{{- $shouldInclude := true -}}
{{- if not .Release.IsInstall -}}
  {{- /* Try to detect previous chart version from existing StatefulSet labels/annotations */ -}}
  {{- $prevVersion := "" -}}
  {{- $sts := lookup "apps/v1" "StatefulSet" .Release.Namespace (include "pmm.fullname" .) -}}
  {{- if $sts -}}
    {{- $labels := (index $sts "metadata" "labels" | default (dict)) -}}
    {{- $annotations := (index $sts "metadata" "annotations" | default (dict)) -}}
    {{- $tplLabels := (index $sts "spec" "template" "metadata" "labels" | default (dict)) -}}
    {{- $tplAnn := (index $sts "spec" "template" "metadata" "annotations" | default (dict)) -}}
    {{- $chartLabel := (index $labels "helm.sh/chart" 
                      | default (index $tplLabels "helm.sh/chart" 
                      | default (index $annotations "helm.sh/chart" 
                      | default (index $tplAnn "helm.sh/chart" | default "")))) -}}
    {{- if $chartLabel -}}
      {{- /* Extract semver (x.y.z with optional -prerelease or +build) from label */ -}}
      {{- $found := regexFind "[0-9]+\\.[0-9]+\\.[0-9]+(?:[-+][0-9A-Za-z\\.-]+)?" $chartLabel -}}
      {{- if $found -}}
        {{- $prevVersion = $found -}}
      {{- end -}}
    {{- end -}}
  {{- end -}}
  {{- $prevVersion = (regexFind "^[0-9]+\\.[0-9]+\\.[0-9]+" (trim $prevVersion)) -}}
  {{- if and $prevVersion (semverCompare "<=1.4.1" $prevVersion) -}}
    {{- $shouldInclude = false -}}
  {{- end -}}
{{- end -}}
{{- if $shouldInclude -}}
namespace: {{ include "pmm.namespace" . }}
{{- end -}}
{{- end }}

{{/*
Common labels
*/}}
{{- define "pmm.labels" -}}
helm.sh/chart: {{ include "pmm.chart" . }}
{{ include "pmm.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Labels for objects that are embedded in the pod template, such as the Secret manifest the
encryption-key init container renders inside its own command. Identical to pmm.labels but
without helm.sh/chart: that label changes on every chart version bump, and anything inside
the pod template rolls the StatefulSet when it changes.
*/}}
{{- define "pmm.podTemplateEmbeddedLabels" -}}
{{ include "pmm.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "pmm.selectorLabels" -}}
app.kubernetes.io/name: {{ include "pmm.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: pmm-server
app.kubernetes.io/part-of: percona-platform
{{- if .Values.extraLabels }}
{{ toYaml .Values.extraLabels }}
{{- end }}
{{- end }}

{{/*
Create the name of the service account to use
*/}}
{{- define "pmm.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "pmm.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Pod annotation
*/}}
{{- define "pmm.podAnnotations" -}}
app.kubernetes.io/managed-by: {{ .Release.Service }}
checksum/config: {{ include "pmm.configMapOrSecretContentHash" (dict "ctx" . "name" "/configmap.yaml") }}
{{- if .Values.podAnnotations }}
{{ toYaml .Values.podAnnotations }}
{{- end }}
{{- end }}

{{/*
Name of the secret holding a copy of the PMM encryption key.
*/}}
{{- define "pmm.encryptionKeySecretName" -}}
{{- $name := default (printf "%s-encryption-key" (include "pmm.fullname" .)) .Values.encryptionKey.secretName }}
{{- if not (regexMatch `^[a-z0-9]([-a-z0-9]*[a-z0-9])?(\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)*$` $name) }}
{{- fail (printf "encryptionKey.secretName %q is not a valid Kubernetes object name" $name) }}
{{- end }}
{{- $name }}
{{- end }}

{{/*
Path of the PMM encryption key on the data volume, as PMM itself resolves it. Fails when the key
is anywhere else, since the init containers that back it up mount nothing but the data volume.
*/}}
{{- define "pmm.encryptionKeyPath" -}}
{{- $path := clean (default "/srv/pmm-encryption.key" (dig "PMM_ENCRYPTION_KEY_PATH" "" (.Values.pmmEnv | default dict))) }}
{{- if not (regexMatch `^[A-Za-z0-9._/-]+$` $path) }}
{{- fail (printf "PMM_ENCRYPTION_KEY_PATH %q may only contain letters, digits, '.', '_', '/' and '-'" $path) }}
{{- end }}
{{- $onDataVolume := hasPrefix "/srv/" $path }}
{{- range .Values.extraVolumeMounts }}
{{- $mountPath := clean .mountPath }}
{{- if or (eq $path $mountPath) (hasPrefix (printf "%s/" $mountPath) $path) }}
{{- $onDataVolume = false }}
{{- end }}
{{- end }}
{{- if not $onDataVolume }}
{{- fail (printf "encryptionKey.backupToSecret needs the PMM encryption key on the data volume, but %s is not on it; set encryptionKey.backupToSecret to false" $path) }}
{{- end }}
{{- $path }}
{{- end }}

{{/*
The credentials PMM Server reads as files, by file name: the secret.secretKeys value that names each one's key,
its file variable, and the environment variables that carry its value.
*/}}
{{- define "pmm.passwordFiles.catalog" -}}
admin-password: {secretKey: adminPasswordKey, fileVar: PMM_ADMIN_PASSWORD_FILE, envVars: [PMM_ADMIN_PASSWORD, GF_SECURITY_ADMIN_PASSWORD]}
grafana-secret-key: {secretKey: grafanaSecretKeyKey, fileVar: PMM_GRAFANA_SECRET_KEY_FILE, envVars: [GF_SECURITY_SECRET_KEY]}
postgres-password: {secretKey: postgresPasswordKey, fileVar: PMM_POSTGRES_PASSWORD_FILE, envVars: [PMM_POSTGRES_DBPASSWORD]}
grafana-db-password: {secretKey: grafanaDbPasswordKey, fileVar: PMM_GRAFANA_DB_PASSWORD_FILE, envVars: [GF_DATABASE_PASSWORD]}
clickhouse-password: {secretKey: clickhousePasswordKey, fileVar: PMM_CLICKHOUSE_PASSWORD_FILE, envVars: [PMM_CLICKHOUSE_PASSWORD]}
clickhouse-datasource-password: {secretKey: clickhouseDatasourcePasswordKey, fileVar: PMM_CLICKHOUSE_DATASOURCE_PASSWORD_FILE, envVars: [PMM_CLICKHOUSE_DATASOURCE_PASSWORD]}
vm-password: {secretKey: vmPasswordKey, fileVar: PMM_VM_PASSWORD_FILE, envVars: []}
{{- end -}}

{{/*
secret.secretKeys as a dict, with defaults for the values it doesn't set.
*/}}
{{- define "pmm.secretKeys" -}}
{{- $keys := dict -}}
{{- range $file, $credential := include "pmm.passwordFiles.catalog" . | fromYaml -}}
{{- $_ := set $keys $credential.secretKey "" -}}
{{- end -}}
{{- $_ := set $keys "adminPasswordKey" "PMM_ADMIN_PASSWORD" -}}
{{- range $name, $key := .Values.secret.secretKeys | default dict -}}
{{- if ne $name "grafanaSettings" -}}
{{- $_ := set $keys $name ($key | default "" | toString) -}}
{{- end -}}
{{- end -}}
{{- toYaml $keys -}}
{{- end -}}

{{/*
Key of the Secret that holds the admin password.
*/}}
{{- define "pmm.secretKeys.admin" -}}
{{- (include "pmm.secretKeys" . | fromYaml).adminPasswordKey -}}
{{- end -}}

{{/*
The credential files to mount from the secret.name Secret, as a dict of file name to key.
*/}}
{{- define "pmm.passwordFiles.keys" -}}
{{- $keys := include "pmm.secretKeys" . | fromYaml -}}
{{- $files := dict -}}
{{- range $file, $credential := include "pmm.passwordFiles.catalog" . | fromYaml -}}
{{- with get $keys $credential.secretKey -}}
{{- $_ := set $files $file . -}}
{{- end -}}
{{- end -}}
{{- toYaml $files -}}
{{- end -}}

{{/*
Create password if it does not exist or reuse existing one.
*/}}
{{- define "pmm.password" -}}
{{- $key := (include "pmm.secretKeys.admin" .) -}}
{{- $secret := lookup "v1" "Secret" (include "pmm.namespace" .) .Values.secret.name -}}
{{- if and $secret (get ($secret.data | default dict) $key) -}}
{{ get $secret.data $key }}
{{- else if and $secret (not .Release.IsInstall) (not .Values.secret.pmm_password) -}}
{{- fail (printf "Secret %s in namespace %s holds no value under %s, the key that secret.secretKeys.adminPasswordKey names. The chart doesn't write a new random password there, which wouldn't match the one PMM Server uses. Keep the key name that the Secret already uses, or set secret.pmm_password to the current admin password." .Values.secret.name (include "pmm.namespace" .) $key) -}}
{{- else -}}
{{ .Values.secret.pmm_password | default (randAscii 16) | b64enc }}
{{- end -}}
{{- end -}}

{{/*
Whether to render the chart's Secret: on install, or on upgrade when the release owns it or secret.pmm_password
can refill it, never with a random password that wouldn't match the one PMM Server uses.
*/}}
{{- define "pmm.secret.render" -}}
{{- if .Values.secret.create -}}
{{- $secret := lookup "v1" "Secret" (include "pmm.namespace" .) .Values.secret.name -}}
{{- if .Release.IsInstall -}}
true
{{- else if $secret -}}
{{- $annotations := $secret.metadata.annotations | default dict -}}
{{- if and (eq (get $annotations "meta.helm.sh/release-name") .Release.Name) (eq (get $annotations "meta.helm.sh/release-namespace") .Release.Namespace) -}}
true
{{- end -}}
{{- else if .Values.secret.pmm_password -}}
true
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Mount path of the credential files the chart supplies with secret.usePasswordFiles.
*/}}
{{- define "pmm.passwordFiles.dir" -}}
/etc/pmm/secrets
{{- end -}}

{{/*
secret.secretKeys.grafanaSettings as a dict of Grafana setting to key of the secret.name Secret, without the settings
set to null.
*/}}
{{- define "pmm.grafanaSettings" -}}
{{- $settings := dict -}}
{{- range $name, $key := (.Values.secret.secretKeys | default dict).grafanaSettings | default dict -}}
{{- if not (kindIs "invalid" $key) -}}
{{- $_ := set $settings $name ($key | toString) -}}
{{- end -}}
{{- end -}}
{{- toYaml $settings -}}
{{- end -}}

{{/*
Mount path of the Grafana settings that secret.secretKeys.grafanaSettings supplies as files.
*/}}
{{- define "pmm.grafanaSettings.dir" -}}
/etc/pmm/grafana-secrets
{{- end -}}

{{/*
Fails on a secret.secretKeys.adminPasswordKey that can't work: an empty one, and one that renames the key of a Secret
whose keys all become environment variables.
*/}}
{{- define "pmm.secretKeys.validate" -}}
{{- $key := include "pmm.secretKeys.admin" . -}}
{{- if .Values.secret.create -}}
{{- if not $key -}}
{{- fail "secret.secretKeys.adminPasswordKey is empty, but secret.create is true. Name the key that holds the admin password." -}}
{{- end -}}
{{- else if and .Values.secret.name (not .Values.secret.usePasswordFiles) (ne $key "PMM_ADMIN_PASSWORD") -}}
{{- if not $key -}}
{{- fail (printf "secret.secretKeys.adminPasswordKey is empty, but PMM Server reads the admin password from Secret %s. Set it to PMM_ADMIN_PASSWORD." .Values.secret.name) -}}
{{- end -}}
{{- fail (printf "secret.secretKeys.adminPasswordKey is %s, but every key of Secret %s reaches PMM Server as an environment variable, and PMM Server writes a variable it doesn't know to its log, value included. Keep the admin password under PMM_ADMIN_PASSWORD, or set secret.usePasswordFiles to true, which mounts the key as a file." $key .Values.secret.name) -}}
{{- end -}}
{{- end -}}

{{/*
Fails on secret.secretKeys.grafanaSettings entries that can't work.
*/}}
{{- define "pmm.grafanaSettings.validate" -}}
{{- $settings := include "pmm.grafanaSettings" . | fromYaml -}}
{{- if $settings -}}
{{- if not .Values.secret.usePasswordFiles -}}
{{- fail "secret.secretKeys.grafanaSettings is set, but secret.usePasswordFiles is false: the chart supplies Grafana settings as files only with secret.usePasswordFiles. Set secret.usePasswordFiles to true, or remove secret.secretKeys.grafanaSettings." -}}
{{- end -}}
{{- if not .Values.secret.name -}}
{{- fail "secret.secretKeys.grafanaSettings is set, but secret.name is empty, so there is no Secret to mount the settings from. Name the Secret, or set each setting in pmmEnv as a $__file{} reference to a file that reaches the pod another way." -}}
{{- end -}}
{{- $owned := dict "GF_SECURITY_ADMIN_PASSWORD" "adminPasswordKey" "GF_SECURITY_SECRET_KEY" "grafanaSecretKeyKey" "GF_DATABASE_PASSWORD" "grafanaDbPasswordKey" -}}
{{- $pmmEnv := dict -}}
{{- range $name, $value := .Values.pmmEnv | default dict -}}
{{- if not (kindIs "invalid" $value) -}}
{{- $_ := set $pmmEnv $name $value -}}
{{- end -}}
{{- end -}}
{{- range $name := keys $settings | sortAlpha -}}
{{- $key := get $settings $name -}}
{{- if not (regexMatch "^GF_[A-Z0-9_]+$" $name) -}}
{{- fail (printf "secret.secretKeys.grafanaSettings names %s, which Grafana doesn't read: Grafana reads a setting from a variable named GF_<SECTION>_<KEY> in upper case, and only Grafana reads a $__file{} reference. Use a name such as GF_SMTP_PASSWORD." $name) -}}
{{- end -}}
{{- if hasKey $owned $name -}}
{{- fail (printf "secret.secretKeys.grafanaSettings names %s, which PMM Server supplies to Grafana itself. Name its key in secret.secretKeys.%s instead." $name (get $owned $name)) -}}
{{- end -}}
{{- if not $key -}}
{{- fail (printf "secret.secretKeys.grafanaSettings.%s is empty. Name the key of Secret %s that holds it, or remove the entry." $name $.Values.secret.name) -}}
{{- end -}}
{{- if hasKey $pmmEnv $name -}}
{{- fail (printf "secret.secretKeys.grafanaSettings and pmmEnv both set %s, and the chart's setting takes precedence over pmmEnv. Remove pmmEnv.%s, or remove the secret.secretKeys.grafanaSettings entry if pmmEnv holds a $__file{} reference to a file that reaches the pod another way." $name $name) -}}
{{- end -}}
{{- if and $.Values.secret.create (or (ne $name "GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET") (ne $key "GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET")) -}}
{{- fail (printf "secret.secretKeys.grafanaSettings maps %s to key %s, but the Secret the chart creates holds only the OAuth client secret, under GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET. Create the Secret yourself and set secret.create to false." $name $key) -}}
{{- end -}}
{{- end -}}
{{- $existing := lookup "v1" "Secret" (include "pmm.namespace" .) .Values.secret.name -}}
{{- $data := ($existing | default dict).data | default dict -}}
{{- if .Values.secret.create -}}
{{- if and (hasKey $settings "GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET") (not .Values.secret.GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET) (or (eq (include "pmm.secret.render" .) "true") (not (get $data "GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET"))) -}}
{{- fail "secret.secretKeys.grafanaSettings maps GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET, but the Secret the chart creates doesn't hold the OAuth client secret. Set secret.GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET, or remove the entry." -}}
{{- end -}}
{{- else if $existing -}}
{{- range $name := keys $settings | sortAlpha -}}
{{- if not (get $data (get $settings $name)) -}}
{{- fail (printf "Secret %s in namespace %s has no value under key %s, which secret.secretKeys.grafanaSettings names for %s. Add the key, or point the entry at the key that holds the setting." $.Values.secret.name (include "pmm.namespace" $) (get $settings $name) $name) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Fails on settings that can't work with secret.usePasswordFiles.
*/}}
{{- define "pmm.passwordFiles.validate" -}}
{{- include "pmm.grafanaSettings.validate" . -}}
{{- if .Values.secret.usePasswordFiles -}}
{{- $tag := toString (.Values.image.tag | default .Chart.AppVersion) -}}
{{- $version := regexFind "^[0-9]+\\.[0-9]+(\\.[0-9]+)?" $tag -}}
{{- if and $version (semverCompare "<3.11.0" $version) -}}
{{- fail (printf "secret.usePasswordFiles needs PMM Server 3.11.0 or later, but image.tag is %s: earlier versions ignore the credential files. Use a newer image or set secret.usePasswordFiles to false." $tag) -}}
{{- end -}}
{{- $catalog := include "pmm.passwordFiles.catalog" . | fromYaml -}}
{{- $keys := include "pmm.secretKeys" . | fromYaml -}}
{{- $mounted := include "pmm.passwordFiles.keys" . | fromYaml -}}
{{- if and $version (hasKey $mounted "vm-password") (semverCompare "<3.12.0" $version) -}}
{{- fail (printf "secret.secretKeys.vmPasswordKey needs PMM Server 3.12.0 or later, but image.tag is %s: earlier versions ignore the VictoriaMetrics password file. Use a newer image or leave secret.secretKeys.vmPasswordKey empty." $tag) -}}
{{- end -}}
{{- $fileOf := dict -}}
{{- range $file, $credential := $catalog -}}
{{- range $name := $credential.envVars -}}
{{- $_ := set $fileOf $name $file -}}
{{- end -}}
{{- end -}}
{{- $pmmEnv := dict -}}
{{- range $name, $value := .Values.pmmEnv | default dict -}}
{{- if not (kindIs "invalid" $value) -}}
{{- $_ := set $pmmEnv $name $value -}}
{{- end -}}
{{- end -}}
{{- range $name := keys $fileOf | sortAlpha -}}
{{- if hasKey $pmmEnv $name -}}
{{- $credential := get $catalog (get $fileOf $name) -}}
{{- if and $.Values.secret.create (ne $credential.secretKey "adminPasswordKey") -}}
{{- fail (printf "pmmEnv.%s passes a credential as an environment variable, which secret.usePasswordFiles turns off. Remove it and supply the credential as a file: the Secret the chart creates holds only the admin password, so create the Secret yourself with the key, set secret.create to false and name the key in secret.secretKeys.%s, or set %s to a file that reaches the pod another way." $name $credential.secretKey $credential.fileVar) -}}
{{- end -}}
{{- fail (printf "pmmEnv.%s passes a credential as an environment variable, which secret.usePasswordFiles turns off. Remove it and supply the credential as a file, through secret.secretKeys.%s or %s." $name $credential.secretKey $credential.fileVar) -}}
{{- end -}}
{{- end -}}
{{- if regexMatch "^[^:/?#]+://[^/?#]*:[^/?#]*@" (get $pmmEnv "PMM_VM_URL" | toString) -}}
{{- fail "pmmEnv.PMM_VM_URL has a password, which secret.usePasswordFiles keeps out of the environment. Keep only the username in the URL and supply the password as a file, through secret.secretKeys.vmPasswordKey or PMM_VM_PASSWORD_FILE." -}}
{{- end -}}
{{- if and (hasKey $pmmEnv "GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET") (not (regexMatch "^\\$__file\\{.+\\}$" (get $pmmEnv "GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET" | toString))) -}}
{{- fail "pmmEnv.GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET holds the OAuth client secret itself, so it would reach PMM Server as an environment variable, which secret.usePasswordFiles turns off. Set it to a file reference, such as $__file{/etc/pmm/oauth/client-secret}, with its Secret mounted through extraVolumes and extraVolumeMounts." -}}
{{- end -}}
{{- /* The StatefulSet sets the file variable of each file it mounts in env, which wins over the same variable from pmmEnv. */ -}}
{{- if .Values.secret.name -}}
{{- range $file, $key := $mounted -}}
{{- $credential := get $catalog $file -}}
{{- if hasKey $pmmEnv $credential.fileVar -}}
{{- $remedy := printf "or leave secret.secretKeys.%s empty, so that the chart doesn't mount the file" $credential.secretKey -}}
{{- if $.Values.secret.create -}}
{{- $remedy = "or, when the credential files reach the pod another way, set secret.create to false and secret.name to empty" -}}
{{- end -}}
{{- fail (printf "pmmEnv.%s is %v, but the chart sets %s itself, to the file it mounts from key %s of Secret %s, and that setting takes precedence: PMM Server would never read %v. Remove pmmEnv.%s, %s." $credential.fileVar (get $pmmEnv $credential.fileVar) $credential.fileVar $key $.Values.secret.name (get $pmmEnv $credential.fileVar) $credential.fileVar $remedy) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if .Values.secret.create -}}
{{- if not .Values.secret.name -}}
{{- fail "secret.name is empty, but secret.create is true. Name the Secret, or set secret.create to false to supply the credential files another way." -}}
{{- end -}}
{{- range $file, $key := $mounted -}}
{{- if ne $file "admin-password" -}}
{{- $name := (get $catalog $file).secretKey -}}
{{- fail (printf "secret.secretKeys.%s is %s, but the Secret the chart creates holds only the admin password. Create the Secret yourself and set secret.create to false, or leave secret.secretKeys.%s empty." $name $key $name) -}}
{{- end -}}
{{- end -}}
{{- if and .Values.secret.GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET (not (hasKey $pmmEnv "GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET")) (not (hasKey (include "pmm.grafanaSettings" . | fromYaml) "GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET")) -}}
{{- fail (printf "Secret %s holds the OAuth client secret (secret.GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET), which doesn't reach Grafana with secret.usePasswordFiles. Map it in secret.secretKeys.grafanaSettings as GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET: GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET, or set pmmEnv.GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET to a $__file{} reference to a file that reaches the pod another way. If Grafana doesn't use OAuth, remove secret.GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET." .Values.secret.name) -}}
{{- end -}}
{{- /* A render that can't read the cluster, such as helm template, sees no StatefulSet and skips this check. */ -}}
{{- $statefulSet := lookup "apps/v1" "StatefulSet" (include "pmm.namespace" .) (include "pmm.fullname" .) -}}
{{- if and (not .Release.IsInstall) $statefulSet (ne (include "pmm.secret.render" .) "true") (not (lookup "v1" "Secret" (include "pmm.namespace" .) .Values.secret.name)) -}}
{{- fail (printf "Secret %s doesn't exist in namespace %s: an earlier upgrade of this release deleted it. Set secret.pmm_password to the current admin password, so that the chart creates the Secret again." .Values.secret.name (include "pmm.namespace" .)) -}}
{{- end -}}
{{- $existing := lookup "v1" "Secret" (include "pmm.namespace" .) .Values.secret.name -}}
{{- if and $existing (ne (include "pmm.secret.render" .) "true") (not (get ($existing.data | default dict) (include "pmm.secretKeys.admin" .))) -}}
{{- fail (printf "Secret %s in namespace %s has no value under key %s, which secret.secretKeys.adminPasswordKey names. This release didn't create the Secret, so the chart leaves it as it is. Add the key, or point secret.secretKeys.adminPasswordKey at the key that holds the admin password." .Values.secret.name (include "pmm.namespace" .) (include "pmm.secretKeys.admin" .)) -}}
{{- end -}}
{{- else if .Values.secret.name -}}
{{- if not $mounted -}}
{{- if include "pmm.grafanaSettings" . | fromYaml -}}
{{- fail (printf "secret.name is %s, but secret.secretKeys names no credential to mount from it, and secret.secretKeys.grafanaSettings alone isn't enough. Name the key of at least one credential, such as secret.secretKeys.adminPasswordKey." .Values.secret.name) -}}
{{- end -}}
{{- fail (printf "secret.name is %s, but secret.secretKeys names no key to mount from it. Name the key that holds a credential, or set secret.name to empty when the credential files reach the pod another way." .Values.secret.name) -}}
{{- end -}}
{{- $secret := lookup "v1" "Secret" (include "pmm.namespace" .) .Values.secret.name -}}
{{- if $secret -}}
{{- if and (not $keys.grafanaSecretKeyKey) (get ($secret.data | default dict) "GF_SECURITY_SECRET_KEY") -}}
{{- fail (printf "Secret %s in namespace %s holds Grafana's secret key under GF_SECURITY_SECRET_KEY, but secret.secretKeys.grafanaSecretKeyKey is empty. With secret.usePasswordFiles the key would no longer reach Grafana, which then couldn't read the secrets it has stored. Set secret.secretKeys.grafanaSecretKeyKey to GF_SECURITY_SECRET_KEY." .Values.secret.name (include "pmm.namespace" .)) -}}
{{- end -}}
{{- range $key := values $mounted | sortAlpha | uniq -}}
{{- if not (get ($secret.data | default dict) $key) -}}
{{- fail (printf "Secret %s in namespace %s has no value under key %s, which secret.secretKeys names. Add the key, or point secret.secretKeys at the key that holds the credential." $.Values.secret.name (include "pmm.namespace" $) $key) -}}
{{- end -}}
{{- end -}}
{{- $known := concat (values $mounted) (values (include "pmm.grafanaSettings" . | fromYaml)) -}}
{{- $unmapped := list -}}
{{- $credentials := list -}}
{{- $others := list -}}
{{- range $key := keys ($secret.data | default dict) | sortAlpha -}}
{{- if not (has $key $known) -}}
{{- $file := get $fileOf $key -}}
{{- if $file -}}
{{- $credential := get $catalog $file -}}
{{- if not (or (hasKey $mounted $file) (hasKey $pmmEnv $credential.fileVar)) -}}
{{- $unmapped = append $unmapped $key -}}
{{- $credentials = append $credentials (printf "%s in secret.secretKeys.%s" $key $credential.secretKey) -}}
{{- end -}}
{{- else if not (hasKey $pmmEnv $key) -}}
{{- $unmapped = append $unmapped $key -}}
{{- $others = append $others $key -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if $unmapped -}}
{{- $message := printf "Secret %s in namespace %s holds keys that reached PMM Server as environment variables and no longer do with secret.usePasswordFiles: %s." .Values.secret.name (include "pmm.namespace" .) (join ", " $unmapped) -}}
{{- if $credentials -}}
{{- $message = printf "%s Name the key of each credential in secret.secretKeys: %s." $message (join ", " $credentials) -}}
{{- end -}}
{{- if $others -}}
{{- $message = printf "%s Map each %s that holds a Grafana secret in secret.secretKeys.grafanaSettings, such as GF_SMTP_PASSWORD: <key>, and set each plain setting in pmmEnv by value. Remove a key that PMM Server doesn't need from the Secret." $message (ternary "of the others" "one" (gt (len $credentials) 0)) -}}
{{- end -}}
{{- fail $message -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Compute a ConfigMap or Secret checksum from its data only, for the checksum/* pod annotations.
The full manifest carries the helm.sh/chart label, which changes on every chart version bump.
The template may render several documents, so hash the data of each one.
*/}}
{{- define "pmm.configMapOrSecretContentHash" -}}
{{- $data := list -}}
{{- range regexSplit "(?m)^---$" (include (print .ctx.Template.BasePath .name) .ctx) -1 -}}
{{- $data = append $data (pick (fromYaml .) "data" "stringData") -}}
{{- end -}}
{{ $data | toYaml | sha256sum }}
{{- end -}}
