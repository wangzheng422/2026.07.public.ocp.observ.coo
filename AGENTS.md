# Customer package Agent rules

<!-- AI-Author: Codex (OpenAI model not exposed by runtime) -->

1. Work from the package root.
2. Read `.agents/skills/install-coo-observability/SKILL.md` and its ownership
   reference before any cluster mutation.
3. Confirm `oc whoami`, `oc whoami --show-server`, and
   `oc whoami --show-console` identify the intended cluster.
4. Run `./install.sh --plan` before `./install.sh`.
5. Never bypass a foreign-resource or ownership conflict by relabeling,
   deleting, adopting, or directly patching another experiment.
6. Never export Secret payloads, tokens, kubeconfigs, private keys, registry
   credentials, or environment-access credentials.
7. Use `./uninstall.sh` for full Demo removal. It intentionally retains
   Operators.
8. Preserve `run-logs/` and the final Portal/Console URLs for support.
9. Do not install GPU Operator; it is outside this package.

