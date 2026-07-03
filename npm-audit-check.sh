#!/bin/bash
# npm-audit-check.sh
# PostToolUse hook para Claude Code.
# Después de cualquier "npm install", corre "npm audit" y muestra un
# resumen si hay vulnerabilidades conocidas (CVEs) en los paquetes.
# Es informativo (el paquete ya se instaló), pero avisa de inmediato
# para que decidas si desinstalarlo.

INPUT=$(cat)
COMMAND=$(echo "$INPUT" | jq -r '.tool_input.command // empty')

if [[ "$COMMAND" != *"npm install"* && "$COMMAND" != *"npm i "* ]]; then
  exit 0
fi

# Si no hay package.json en el directorio actual, npm audit no aplica
if [[ ! -f "package.json" ]]; then
  exit 0
fi

echo "🔍 [npm] Verificando vulnerabilidades conocidas en dependencias..." >&2
AUDIT_OUTPUT=$(npm audit --audit-level=high 2>&1)
echo "$AUDIT_OUTPUT" >&2

if echo "$AUDIT_OUTPUT" | grep -qiE "found [1-9][0-9]* (high|critical)"; then
  echo "⚠️  ATENCIÓN: se instalaron paquetes con vulnerabilidades conocidas de riesgo alto/crítico." >&2
  echo "Considerá correr 'npm audit fix' o revisar el paquete manualmente." >&2
fi

# No bloquea (exit 0 siempre): el paquete ya se instaló, esto es aviso.
exit 0
