#!/usr/bin/env bash
# AI-Author: Codex (OpenAI model not exposed by runtime)

set -euo pipefail

PACKAGE_ROOT="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

die() {
  printf '[package-validate] ERROR: %s\n' "$*" >&2
  exit 1
}

required=(
  README.md
  AGENTS.md
  VERSION
  AI-AUTHORS.md
  install.sh
  uninstall.sh
  app/telemetry_app.py
  app/network_demo.py
  portal/server.py
  portal/localization.py
  manifests/00-namespaces.yaml
  manifests/07-demo-object-store-quota.yaml
  manifests/10-core-observability.yaml
  manifests/14-troubleshooting-uiplugin.yaml
  manifests/27-netobserv-demo.yaml
  manifests/30-portal.yaml
  scripts/install.sh
  scripts/uninstall.sh
  scripts/preflight.sh
  scripts/verify.sh
  .agents/skills/install-coo-observability/SKILL.md
)

for path in "${required[@]}"; do
  [[ -e "${PACKAGE_ROOT}/${path}" ]] || die "Missing required path: ${path}"
done

for forbidden in \
  wzh-assets wzh-steps wzh-solution backups output \
  manifests/26-netobserv-flow.rollback-round16.yaml \
  scripts/round1_readonly_inventory.sh; do
  [[ ! -e "${PACKAGE_ROOT}/${forbidden}" ]] ||
    die "Forbidden development/private path present: ${forbidden}"
done

unwanted="$(find "${PACKAGE_ROOT}" \
  -path "${PACKAGE_ROOT}/.git" -prune -o \
  \( -name __pycache__ -o -name '*.pyc' -o -name .DS_Store -o -name '._*' \) \
  -print)"
[[ -z "${unwanted}" ]] || die "Generated/OS metadata present: ${unwanted}"

unreadable="$(while IFS= read -r -d '' file; do
  [[ -r "${file}" ]] || printf '%s\n' "${file}"
done < <(find "${PACKAGE_ROOT}" \
  -path "${PACKAGE_ROOT}/.git" -prune -o \
  -type f -print0))"
[[ -z "${unreadable}" ]] ||
  die "Files are unreadable by the current installer user: ${unreadable}"
for executable in \
  "${PACKAGE_ROOT}/install.sh" \
  "${PACKAGE_ROOT}/uninstall.sh" \
  "${PACKAGE_ROOT}"/scripts/*.sh; do
  [[ -x "${executable}" ]] ||
    die "Required executable bit is missing: ${executable#"${PACKAGE_ROOT}/"}"
done

while IFS= read -r -d '' script; do
  bash -n "${script}"
done < <(find "${PACKAGE_ROOT}" \
  -path "${PACKAGE_ROOT}/.git" -prune -o \
  -type f -name '*.sh' -print0)

python - "${PACKAGE_ROOT}" <<'PY'
# AI-Author: Codex (OpenAI model not exposed by runtime)
from pathlib import Path
import re
import sys

root = Path(sys.argv[1])
for path in [root / "app/telemetry_app.py", root / "app/network_demo.py",
             root / "portal/server.py", root / "portal/localization.py",
             root / "scripts/sanitize-k8s-json.py"]:
    compile(path.read_text(encoding="utf-8"), str(path), "exec")

for source in [root / "README.md", root / "docs/installation.md",
               root / ".agents/skills/install-coo-observability/SKILL.md"]:
    for target in re.findall(r"\[[^\]]*\]\(([^)]+)\)", source.read_text(encoding="utf-8")):
        if target.startswith(("http://", "https://", "#", "mailto:")):
            continue
        target_path = target.split("#", 1)[0]
        if target_path and not (source.parent / target_path).resolve().exists():
            raise SystemExit(f"missing local link: {source.relative_to(root)} -> {target}")
print("python_sources_and_local_links=PASS")

credential_patterns = [
    re.compile(r"client-certificate-data", re.I),
    re.compile(r"client-key-data", re.I),
    re.compile(r"BEGIN (?:RSA |OPENSSH )?PRIVATE KEY", re.I),
    re.compile(r"AKIA[0-9A-Z]{16}"),
    re.compile(
        r"(?im)^\s*(?:password|root_password|client_secret)\s*[:=]\s*"
        r"[\"']?(?!\$\{|\$\(|<|REDACTED|generated)"
        r"[A-Za-z0-9+/=_-]{12,}"
    ),
]
excluded = {root / "scripts/validate-package.sh"}
for path in root.rglob("*"):
    if ".git" in path.relative_to(root).parts or not path.is_file() or path in excluded:
        continue
    try:
        text = path.read_text(encoding="utf-8")
    except UnicodeDecodeError:
        continue
    for pattern in credential_patterns:
        if pattern.search(text):
            raise SystemExit(f"potential credential payload: {path.relative_to(root)}")
print("credential_payload_scan=PASS")
PY

if python -c 'import yaml' >/dev/null 2>&1; then
  python - "${PACKAGE_ROOT}" <<'PY'
# AI-Author: Codex (OpenAI model not exposed by runtime)
from pathlib import Path
import sys
import yaml

root = Path(sys.argv[1])
count = 0
for path in sorted((root / "manifests").glob("*.yaml")):
    count += len([item for item in yaml.safe_load_all(path.read_text()) if item])
print(f"yaml_objects={count}")
PY
else
  printf '[package-validate] WARNING: PyYAML unavailable; YAML parse skipped\n' >&2
fi

if [[ -f "${PACKAGE_ROOT}/SHA256SUMS" ]]; then
  if command -v sha256sum >/dev/null 2>&1; then
    (cd "${PACKAGE_ROOT}" && sha256sum -c SHA256SUMS)
  elif command -v shasum >/dev/null 2>&1; then
    (cd "${PACKAGE_ROOT}" && shasum -a 256 -c SHA256SUMS)
  else
    die "Neither sha256sum nor shasum is available"
  fi
fi

printf '[package-validate] PASS: %s\n' "${PACKAGE_ROOT}"
