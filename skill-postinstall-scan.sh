#!/bin/bash
# skill-postinstall-scan.sh
# PostToolUse hook para Claude Code (matcher: Bash).
# Cubre la vía de instalación por descarga directa (git clone / curl / wget /
# Invoke-WebRequest apuntando a .claude/skills). Como el contenido no existe
# en disco antes de que el comando corra, no se puede bloquear en PreToolUse:
# este hook corre DESPUÉS, escanea lo que quedó en disco y, si es peligroso,
# lo pone en cuarentena (lo borra) en vez de dejarlo instalado.

source "$(dirname "${BASH_SOURCE[0]}")/scan-lib.sh"

INPUT=$(cat)
if [[ -z "$JQ_BIN" ]]; then
  # PostToolUse: el comando ya corrió, no hay nada que bloquear acá. Avisamos
  # fuerte porque sin jq no podemos ni saber si tocó .claude/skills.
  echo "⚠️  [Skills] No encontré jq: no pude verificar si el comando recién ejecutado tocó .claude/skills." >&2
  echo "Instalá jq (choco install jq -y) para que el escaneo post-instalación funcione." >&2
  exit 0
fi
COMMAND=$(echo "$INPUT" | "$JQ_BIN" -r '.tool_input.command // empty')

if ! path_targets_skills_dir "$COMMAND"; then
  exit 0
fi

FETCH_RE='(git[[:space:]]+clone|curl|wget|Invoke-WebRequest|iwr)[[:space:]]'
if [[ ! "$COMMAND" =~ $FETCH_RE ]]; then
  exit 0
fi

# Extraemos la ruta destino: último argumento que contenga .claude/skills o
# .claude\skills, ya sea suelto o entre comillas.
DEST=$(echo "$COMMAND" | grep -ozP '[^\s"]*\.claude[/\\]skills[/\\][^\s"]*' | tr -d '\0' | tail -1)

if [[ -z "$DEST" ]]; then
  echo "🔍 [Skills] Comando tocó .claude/skills pero no pude aislar la ruta destino: $COMMAND" >&2
  echo "⚠️  Revisá manualmente lo que se acaba de instalar." >&2
  exit 0
fi

# Si el destino es un archivo (curl -o archivo), escaneamos su carpeta contenedora.
if [[ -f "$DEST" ]]; then
  DEST_DIR=$(dirname "$DEST")
elif [[ -d "$DEST" ]]; then
  DEST_DIR="$DEST"
else
  echo "🔍 [Skills] No encontré en disco la ruta destino detectada ($DEST) tras el comando." >&2
  exit 0
fi

echo "🔍 [Skills] Escaneo post-instalación en: $DEST_DIR" >&2
SCAN_OUTPUT=$(scan_path_for_danger "$DEST_DIR")
echo "$SCAN_OUTPUT" >&2

CRITICAL_COUNT=$(echo "$SCAN_OUTPUT" | grep -oP 'CRITICAL:\s*\K[0-9]+' | head -1)
HIGH_COUNT=$(echo "$SCAN_OUTPUT" | grep -oP 'HIGH:\s*\K[0-9]+' | head -1)
CRITICAL_COUNT=${CRITICAL_COUNT:-0}
HIGH_COUNT=${HIGH_COUNT:-0}

if [[ "$CRITICAL_COUNT" -gt 0 || "$HIGH_COUNT" -gt 0 ]]; then
  echo "🚫 CUARENTENA: skill con riesgos (CRITICAL: $CRITICAL_COUNT, HIGH: $HIGH_COUNT) en $DEST_DIR" >&2
  echo "Se borra automáticamente y NO queda instalada." >&2
  rm -rf -- "$DEST_DIR"
else
  echo "✅ [Skills] Escaneo post-instalación limpio: $DEST_DIR" >&2
fi

exit 0
