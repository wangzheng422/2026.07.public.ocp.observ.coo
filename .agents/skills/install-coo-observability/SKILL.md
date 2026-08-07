---
name: install-coo-observability
description: Safely inventory, back up, preflight, install, verify, migrate, or remove the COO Observability Explorer on OpenShift. Use for new-cluster installation, configuration drift checks, disaster-recovery backups, migration rehearsals, reinstallations, and rollback while protecting foreign COO, RHOAI, Logging, Perses, Tempo, NetObserv, or other shared platform resources.
---

<!-- AI-Author: Codex (OpenAI model not exposed by runtime) -->

# Install COO Observability

Operate from this repository root. Keep this Skill project-local; do not copy it
to a global Skill directory.

## Workflow

1. Re-resolve the target endpoint and verify the intended cluster:

   ```bash
   oc whoami
   oc whoami --show-server
   oc whoami --show-console
   ```

   The installer validates OpenShift 4.20 through 4.22 explicitly. Other
   OpenShift 4.x minors continue with a warning and capability checks; an
   unidentifiable or non-OpenShift version fails closed.

2. Read [ownership-and-phases.md](references/ownership-and-phases.md) before
   touching cluster-scoped or shared resources.

3. Back up the current source configuration before mutation:

   ```bash
   scripts/backup.sh --output "backups/$(date +%Y%m%d-%H%M%S)"
   ```

4. For the customer package, run its root one-command plan:

   ```bash
   ./install.sh --plan
   ```

5. Resolve every preflight conflict. Never relabel, patch, delete, or adopt a
   foreign Namespace, UIPlugin, FlowCollector, ClusterLogForwarder, Perses
   object, RHOAI object, or Operator-generated child merely to make the install
   pass.

6. Install the complete customer Demo:

   ```bash
   ./install.sh
   ```

   The root entrypoint includes the isolated Demo Logging/Loki stack. When
   calling `scripts/install.sh` directly, add `--install-demo-logging` on a
   clean cluster. Omit `--install-operators` when the required CRDs already
   exist. Omit `--enable-shared-changes` for a namespaced-only partial install.
   Use `--skip-network` or `--skip-perses` when target prerequisites are
   unavailable. Set `LOKI_STORAGE_CLASS` only when the cluster has no default
   StorageClass or a different class is required.

7. Verify:

   ```bash
   scripts/verify.sh --expect-shared --expect-logging
   ```

8. Preserve output, exact versions, Portal Route, validation results, and
   rollback boundary in the project audit records.

## Safety rules

- Treat `coo-observe-lab` and `coo-observe-portal` as project-owned only when
  label `wzh.openshift.io/owner=coo-observe-project` is present.
- Create application, Network Demo, Portal source, and Portal asset ConfigMaps
  from repository files; do not hand-edit their live data.
- Generate distinct fresh OAuth cookie Secrets for the English and Chinese
  Portals on every new cluster. Never back up or reuse Secret payloads, bound tokens, kubeconfigs, registry credentials,
  or environment access credentials.
- Derive `CONSOLE_URL` and `APPS_DOMAIN` from `oc whoami --show-console`.
- Keep platform-specific behavior capability-gated. The shared Demo feature set
  must remain installable on both OpenShift 4.20 and 4.22; do not add a 4.22-only
  CR field without detecting its API/schema and providing a 4.20-safe path.
- For Demo Logging, discover the highest channel common to the Red Hat
  `cluster-logging` and `loki-operator` PackageManifests. Keep both operators
  on the same major/minor, reject downgrade or jumps beyond N+2, and never
  mutate a foreign Subscription. Use `LOGGING_CHANNEL=stable-X.Y` only for an
  explicit supported pin.
- Apply Perses Dashboard/Datasource only after `UIPlugin/monitoring` creates the
  Perses CRDs.
- A full shared installation must ensure a compatible
  `UIPlugin/troubleshooting-panel`, then wait for the COO-generated
  Troubleshooting ConsolePlugin, UI deployment, and Korrel8r service. Reuse a
  compatible foreign source without overwriting it; never patch generated
  children.
- Prefer the project-owned application-only ClusterLogForwarder and LokiStack
  installed by `--install-demo-logging`. Modify a foreign ClusterLogForwarder
  only through the additive, idempotent Namespace include in
  `scripts/install.sh`, and preserve its full pre-change YAML.
- Treat the bundled MinIO and `1x.demo` LokiStack as demonstration storage, not
  a production logging architecture. Never export their generated credentials.
- Do not patch Operator-generated Deployments, Services, ConfigMaps, RBAC,
  NetworkPolicies, Secrets, or ConsolePlugins. Change their source CR.
- Do not install GPU Operator on a cluster without GPUs. Do not install Power
  Monitoring on unsupported KVM guest nodes.

## Backup and rollback

Create a sanitized source backup with:

```bash
scripts/backup.sh --output backups/<cluster-and-timestamp>
```

The backup excludes Secret payloads and generated runtime children but records
Secret names/types. Use manifests plus `scripts/install.sh` for restoration.

For complete customer Demo removal, preview the scope in
[docs/installation.md](../../../docs/installation.md), then run:

```bash
./uninstall.sh
```

The wrapper removes the project-owned LokiStack, application-only forwarder,
Logging UIPlugin, Demo object store, project Namespaces, and project-owned
shared resources including Troubleshooting Panel. It removes a foreign Logging include only when the installer
recorded that exact delta. Logging/Loki and all other Operators are retained
unless the user explicitly runs
`scripts/uninstall.sh --confirm --remove-project-operators`. Foreign resources
are always preserved.
