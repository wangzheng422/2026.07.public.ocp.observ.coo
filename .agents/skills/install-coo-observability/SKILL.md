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

   Omit `--install-operators` when the required CRDs already exist. Omit
   `--enable-shared-changes` for a namespaced-only partial install. Use
   `--skip-network` or `--skip-perses` when target prerequisites are unavailable.

7. Verify:

   ```bash
   scripts/verify.sh --expect-shared
   ```

8. Preserve output, exact versions, Portal Route, validation results, and
   rollback boundary in the project audit records.

## Safety rules

- Treat `coo-observe-lab` and `coo-observe-portal` as project-owned only when
  label `wzh.openshift.io/owner=coo-observe-project` is present.
- Create application, Network Demo, Portal source, and Portal asset ConfigMaps
  from repository files; do not hand-edit their live data.
- Generate a fresh Portal OAuth cookie Secret on every new cluster. Never back
  up or reuse Secret payloads, bound tokens, kubeconfigs, registry credentials,
  or environment access credentials.
- Derive `CONSOLE_URL` and `APPS_DOMAIN` from `oc whoami --show-console`.
- Apply Perses Dashboard/Datasource only after `UIPlugin/monitoring` creates the
  Perses CRDs.
- Modify an existing ClusterLogForwarder only through the additive,
  idempotent Namespace include in `scripts/install.sh`, and preserve its full
  pre-change YAML.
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

The wrapper removes project Namespaces and project-owned shared resources. It
removes a Logging include only when the installer recorded that exact delta.
Operators and foreign shared resources are preserved.
