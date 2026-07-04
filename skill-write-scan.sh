#!/bin/bash
# skill-write-scan.sh (v2)
# PreToolUse hook para Claude Code (matcher: Write|Edit|NotebookEdit).
# Dos funciones:
#   1) Anti-manipulación: bloquea que las tools de archivos modifiquen el
#      propio antivirus (.claude/hooks/*) o los settings.json de Claude.
#   2) Escaneo de skills: cuando Claude materializa una skill escribiendo o
#      editando archivos dentro de .claude/skills (el caso típico de
#      "instalá la skill de <URL>" en el chat), escanea ESE contenido antes
#      de que toque el disco. Si es peligroso, bloquea con exit 2 y el
#      archivo nunca se llega a crear/modificar.

source "$(dirname "${BASH_SOURCE[0]}")/scan-lib.sh"

INPUT=$(cat)
if [[ -z "$JQ_BIN" ]]; then
  echo "🚫 BLOQUEADO: no encontré jq en este entorno, el antivirus no puede leer el contenido a escribir." >&2
  echo "Instalalo (choco install jq -y) y abrí una terminal/Claude Code nuevos." >&2
  exit 2
fi
FILE_PATH=$(echo "$INPUT" | "$JQ_BIN" -r '.tool_input.file_path // .tool_input.notebook_path // empty')
# Write manda .content; Edit manda .new_string; NotebookEdit manda .new_source
CONTENT=$(echo "$INPUT" | "$JQ_BIN" -r '.tool_input.content // .tool_input.new_string // .tool_input.new_source // empty')

if [[ -z "$FILE_PATH" ]]; then
  exit 0
fi

# ------------------------------------------------------------------
# 1) ANTI-MANIPULACIÓN
# ------------------------------------------------------------------
if path_targets_protected_config "$FILE_PATH"; then
  echo "🚫 BLOQUEADO [anti-manipulación]: intento de modificar el propio antivirus: $FILE_PATH" >&2
  echo "Si el cambio lo pediste vos a propósito, hacelo a mano con el Bloc de notas" >&2
  echo "(fuera de Claude Code), o quitá temporalmente el bloque \"hooks\" de" >&2
  echo "~/.claude/settings.json y reintentalo." >&2
  exit 2
fi

# ------------------------------------------------------------------
# 2) ESCANEO DE SKILLS
# ------------------------------------------------------------------
if ! path_targets_skills_dir "$FILE_PATH"; then
  exit 0
fi

echo "🔍 [Skills] Escaneando contenido antes de escribir: $FILE_PATH" >&2
SCAN_OUTPUT=$(scan_text_for_danger "$CONTENT")
echo "$SCAN_OUTPUT" >&2

if ! parse_counts "$SCAN_OUTPUT"; then
  echo "🚫 BLOQUEADO: el escaneo no devolvió un resultado interpretable." >&2
  exit 2
fi

if [[ "$CRITICAL_COUNT" -gt 0 || "$HIGH_COUNT" -gt 0 ]]; then
  echo "🚫 BLOQUEADO: contenido de skill con riesgos (CRITICAL: $CRITICAL_COUNT, HIGH: $HIGH_COUNT) en $FILE_PATH" >&2
  exit 2
fi

echo "✅ [Skills] Escaneo limpio: $FILE_PATH" >&2
exit 0
