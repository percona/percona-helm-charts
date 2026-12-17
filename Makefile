HELM ?= helm

PSMDB_CRD_SRC ?= charts/psmdb-operator/crds/crd.yaml
PSMDB_CRD_DST ?= charts/psmdb-operator-crds/templates

.PHONY: split-psmdb-crds
split-psmdb-crds:
	@rm -f $(PSMDB_CRD_DST)/*.psmdb.percona.com.yaml
	@awk -v dst="$(PSMDB_CRD_DST)" ' \
		function flush() { \
			if (name != "" && buf != "") { printf "%s", buf > (dst "/" name ".yaml") } \
			buf = ""; name = "" \
		} \
		/^---[[:space:]]*$$/ { flush(); next } \
		{ \
			buf = buf $$0 "\n"; \
			if ($$0 ~ /^  name: .*\.psmdb\.percona\.com[[:space:]]*$$/) { name = $$2 } \
			if ($$0 ~ /^    controller-gen\.kubebuilder\.io\/version:/) { \
				buf = buf "    {{- if .Values.preserveCrds }}\n"; \
				buf = buf "    helm.sh/resource-policy: keep\n"; \
				buf = buf "    {{- end }}\n"; \
			} \
		} \
		END { flush() } \
	' $(PSMDB_CRD_SRC)
	@echo "Split $(PSMDB_CRD_SRC) into $(PSMDB_CRD_DST)"

.PHONY: helm-unittest
helm-unittest:
	$(HELM) plugin list 2>/dev/null | grep -q '^unittest' || $(HELM) plugin install https://github.com/helm-unittest/helm-unittest.git

.PHONY: test
test: test-pxc-operator test-pxc-db test-pmm-ha test-ps-operator test-ps-db test-psmdb-operator test-psmdb-operator-crds test-psmdb-db test-pmm-backup

.PHONY: test-pxc-operator
test-pxc-operator:
	$(HELM) unittest charts/pxc-operator

.PHONY: test-pxc-db
test-pxc-db:
	$(HELM) unittest charts/pxc-db

.PHONY: test-psmdb-operator
test-psmdb-operator:
	$(HELM) unittest charts/psmdb-operator

.PHONY: test-psmdb-operator-crds
test-psmdb-operator-crds:
	$(HELM) unittest charts/psmdb-operator-crds

.PHONY: test-psmdb-db
test-psmdb-db:
	$(HELM) unittest charts/psmdb-db

.PHONY: test-ps-operator
test-ps-operator:
	$(HELM) unittest charts/ps-operator

.PHONY: test-ps-db
test-ps-db:
	$(HELM) unittest charts/ps-db
# The suites render subchart templates, so the gitignored subchart archives must be built first.
# Needs the chart's repositories added (see charts/pmm-ha/Chart.yaml); Helm names any missing one.
.PHONY: test-pmm-ha
test-pmm-ha:
	$(HELM) dependency build --skip-refresh charts/pmm-ha
	$(HELM) unittest charts/pmm-ha
	charts/pmm-ha/tests/k8s-monitoring-render.sh

# pmm-ha's backup orchestrator (charts/pmm-ha/files/pmm-backup.sh) carries its own suites,
# because the bugs it keeps citing in its comments are invisible to `sh -n`: a `set -u` read of
# a variable a refactor deleted, a dash-only expansion, a helper whose non-zero return aborts
# the run between the upload and the manifest write. Run these before touching that file.
# The same two suites run in .github/workflows/pmm-ha-pr-checks.yaml.
SH ?= sh

.PHONY: test-pmm-backup
test-pmm-backup: lint-pmm-backup
	$(SH) charts/pmm-ha/tests/pmm-backup-unit.sh

.PHONY: lint-pmm-backup
lint-pmm-backup:
	$(SH) -n charts/pmm-ha/files/pmm-backup.sh
	$(SH) -n charts/pmm-ha/files/backup-entrypoint.sh
	$(SH) charts/pmm-ha/tests/pmm-backup-lint.sh
