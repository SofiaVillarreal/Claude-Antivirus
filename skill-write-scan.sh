#!/bin/bash
# skill-write-scan.sh
# PreToolUse hook para Claude Code (matcher: Write).
# Esta es la capa que cubre el caso real de "instalá la skill de <URL>":
# cuando Claude trae el contenido (por WebFetch, git clone a un temp, etc.)
# y lo materializa con la tool Write dentro de .claude/skills, este hook
# escanea ESE contenido antes de que el archivo se cree. Si es peligroso,
# bloquea con exit 2 y el archivo nunca se llega a escribir.

source "$(dirname "${BASH_SOURCE[0]}")/scan-lib.sh"

INPUT=$(cat)
if [[ -z "$JQ_BIN" ]]; then
  echo "🚫 BLOQUEADO: no encontré jq en este entorno, el antivirus no puede leer el contenido a escribir." >&2
  echo "Instalalo (choco install jq -y) y abrí una terminal/Claude Code nuevos." >&2
  exit 2
fi
FILE_PATH=$(echo "$INPUT" | "$JQ_BIN" -r '.tool_input.file_path // empty')
CONTENT=$(echo "$INPUT" | "$JQ_BIN" -r '.tool_input.content // empty')

if [[ -z "$FILE_PATH" ]]; then
  exit 0
fi

if ! path_targets_skills_dir "$FILE_PATH"; then
  exit 0
fi

echo "🔍 [Skills] Escaneando contenido antes de escribir: $FILE_PATH" >&2
SCAN_OUTPUT=$(scan_text_for_danger "$CONTENT")
echo "$SCAN_OUTPUT" >&2

CRITICAL_COUNT=$(echo "$SCAN_OUTPUT" | grep -oP 'CRITICAL:\s*\K[0-9]+' | head -1)
HIGH_COUNT=$(echo "$SCAN_OUTPUT" | grep -oP 'HIGH:\s*\K[0-9]+' | head -1)

if [[ ! "$CRITICAL_COUNT" =~ ^[0-9]+$ || ! "$HIGH_COUNT" =~ ^[0-9]+$ ]]; then
  echo "🚫 BLOQUEADO: el escaneo no devolvió un resultado interpretable." >&2
  exit 2
fi

if [[ "$CRITICAL_COUNT" -gt 0 || "$HIGH_COUNT" -gt 0 ]]; then
  echo "🚫 BLOQUEADO: contenido de skill con riesgos (CRITICAL: $CRITICAL_COUNT, HIGH: $HIGH_COUNT) en $FILE_PATH" >&2
  exit 2
fi

echo "✅ [Skills] Escaneo limpio: $FILE_PATH" >&2
exit 0
