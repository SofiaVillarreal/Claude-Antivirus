#!/bin/bash
# npm-audit-check.sh (v2)
# PostToolUse hook para Claude Code (matcher: Bash|PowerShell).
# Después de cualquier "npm install", corre "npm audit" y muestra un
# resumen si hay vulnerabilidades conocidas (CVEs) en los paquetes.
# Es informativo (el paquete ya se instaló), pero avisa de inmediato
# para que decidas si desinstalarlo.

source "$(dirname "${BASH_SOURCE[0]}")/scan-lib.sh"

INPUT=$(cat)
if [[ -z "$JQ_BIN" ]]; then
  echo "⚠️  [npm] No encontré jq: no pude verificar si el comando fue un npm install." >&2
  exit 0
fi
COMMAND=$(echo "$INPUT" | "$JQ_BIN" -r '.tool_input.command // empty')

if [[ "$COMMAND" != *"npm install"* && "$COMMAND" != *"npm i "* ]]; then
  exit 0
fi

resolve_npm
if [[ -z "$NPM_BIN" ]]; then
  echo "⚠️  [npm] Se detectó un npm install pero no encuentro npm en este entorno," >&2
  echo "así que no pude correr npm audit. Si acabás de instalar Node, reiniciá Claude Code." >&2
  exit 0
fi

# Si no hay package.json en el directorio actual, npm audit no aplica
if [[ ! -f "package.json" ]]; then
  exit 0
fi

echo "🔍 [npm] Verificando vulnerabilidades conocidas en dependencias..." >&2
AUDIT_OUTPUT=$("$NPM_BIN" audit --audit-level=high 2>&1)
echo "$AUDIT_OUTPUT" >&2

if echo "$AUDIT_OUTPUT" | grep -qiE "found [1-9][0-9]* (high|critical)"; then
  echo "⚠️  ATENCIÓN: se instalaron paquetes con vulnerabilidades conocidas de riesgo alto/crítico." >&2
  echo "Considerá correr 'npm audit fix' o revisar el paquete manualmente." >&2
fi

# No bloquea (exit 0 siempre): el paquete ya se instaló, esto es aviso.
exit 0
