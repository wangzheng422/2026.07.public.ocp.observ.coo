<!-- AI-Author: Codex (OpenAI model not exposed by runtime) -->

# COO Observability Explorer

This package installs an isolated OpenShift observability lab, continuous Demo
traffic, and an OpenShift OAuth Portal with guided Console workflows.

![English COO Observability Explorer](docs/images/coo-observability-explorer-english.jpg)

## Included

- structured logs, low-cardinality metrics, SLIs, recording rules, and alerts;
- OTLP traces/logs, tail sampling, OpenTelemetry Collector, and Tempo;
- COO Troubleshooting Panel with Korrel8r correlation and a scoped Perses dashboard;
- Network Observability service chains, topology, DNS, TLS, RTT, packet drops,
  UDN traffic, and FlowMetric;
- sample applications and generators that keep signals flowing continuously;
- exact OpenShift Console deep links, Kubernetes object lists, backend API
  maps, and illustrated procedures;
- one-command plan, install, verification, backup, and uninstall workflows.

Power and GPU cards are prerequisite checks. GPU Operator is not included.
The package installs an application-only Logging 6.4 pipeline, a `1x.demo`
LokiStack, and isolated MinIO object storage with fresh generated credentials.
This storage is for the Demo only; production object storage, sizing,
retention, availability, and tenancy remain platform decisions.

## Install

Prerequisites: cluster-admin-equivalent access, active `oc login`, `oc`, `jq`,
`openssl`, `python`, and Red Hat catalog/registry access.

```bash
./install.sh --plan
./install.sh
```

The plan stops on foreign or incompatible resources. Installation uses
`coo-observe-lab`, `coo-observe-portal`, and `coo-observe-logging`, installs or
compatibly reuses the COO Troubleshooting Panel, waits for Korrel8r and
reconciliation, performs a real authenticated LogQL query, and prints the
Portal and Console URLs. If the cluster has no default StorageClass, set
`LOKI_STORAGE_CLASS=<name>` before installation.

```bash
scripts/verify.sh --expect-shared --expect-logging
```

Sign in to the Portal with an existing OpenShift user. No password, token,
kubeconfig, reusable OAuth cookie, or Secret payload is included.

## Uninstall

```bash
./uninstall.sh
```

The command removes the project-owned Logging/Loki stack, Demo object store,
other Demo resources, and only the exact foreign logging delta recorded by this
installation. Operators are retained for other cluster users.

## Validate the package

```bash
scripts/validate-package.sh
```

`SHA256SUMS` verifies every shipped file except itself.

For prerequisites, advanced modes, migration, backup, and rollback, see
[`docs/installation.md`](docs/installation.md).

An Agent should read `AGENTS.md`, then
`.agents/skills/install-coo-observability/SKILL.md`, run the plan first, report
conflicts instead of bypassing them, and preserve verification output.
