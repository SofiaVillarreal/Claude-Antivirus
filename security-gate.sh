#!/bin/bash
# security-gate.sh
# PreToolUse hook para Claude Code (matcher: Bash).
# Intercepta comandos de Bash y bloquea, ANTES de que se ejecuten:
#   1) Copiar una skill ya descargada en disco hacia ~/.claude/skills o
#      <proyecto>/.claude/skills (cp / Copy-Item / robocopy / xcopy)
#   2) Configuración de servidores MCP riesgosos (via "claude mcp add" o
#      edición de archivos mcp.json / claude_desktop_config.json)
#
# NOTA: la instalación de skills por descarga de red (git clone / curl /
# Invoke-WebRequest apuntando directo a .claude/skills) no se puede escanear
# ACÁ porque el contenido todavía no existe en disco antes de ejecutar el
# comando. Esa vía la cubre skill-postinstall-scan.sh (PostToolUse), que
# escanea el resultado apenas se crea y lo pone en cuarentena si es peligroso.
# La vía en la que Claude escribe el SKILL.md directamente (la más común
# cuando se pide "instalá la skill de <url>" en el chat) la cubre
# skill-write-scan.sh (PreToolUse sobre la tool Write), que sí puede bloquear
# antes de que el archivo se cree porque el contenido viene en tool_input.

source "$(dirname "${BASH_SOURCE[0]}")/scan-lib.sh"

INPUT=$(cat)
if [[ -z "$JQ_BIN" ]]; then
  echo "🚫 BLOQUEADO: no encontré jq en este entorno, el antivirus no puede leer el comando." >&2
  echo "Instalalo (choco install jq -y) y abrí una terminal/Claude Code nuevos." >&2
  exit 2
fi
COMMAND=$(echo "$INPUT" | "$JQ_BIN" -r '.tool_input.command // empty')

# ------------------------------------------------------------------
# 1) COPIAR UNA SKILL YA DESCARGADA HACIA .claude/skills
# ------------------------------------------------------------------
COPY_RE=$'(^|[;&|(]|\n)[[:space:]]*(cp|Copy-Item|robocopy|xcopy)[[:space:]]'
if [[ "$COMMAND" =~ $COPY_RE ]] && path_targets_skills_dir "$COMMAND"; then

  # Extraemos el primer argumento que parezca una ruta de origen (no empieza
  # con "-" y no es el propio comando). Heurística simple: el primer token
  # que no sea el nombre del comando ni una flag.
  SOURCE=$(echo "$COMMAND" | grep -oP '(cp|Copy-Item|robocopy|xcopy)\s+(-\S+\s+)*\K[^\s"]+|(?<=")[^"]+(?=")' | head -1)

  if [[ -z "$SOURCE" || ! -e "$SOURCE" ]]; then
    echo "🔍 [Skills] Detecté una copia hacia .claude/skills pero no pude identificar" >&2
    echo "el origen con certeza en: $COMMAND" >&2
    echo "🚫 BLOQUEADO por precaución: no se puede escanear un origen que no encuentro." >&2
    exit 2
  fi

  echo "🔍 [Skills] Escaneando origen antes de copiar a .claude/skills: $SOURCE" >&2
  SCAN_OUTPUT=$(scan_path_for_danger "$SOURCE")
  echo "$SCAN_OUTPUT" >&2

  CRITICAL_COUNT=$(echo "$SCAN_OUTPUT" | grep -oP 'CRITICAL:\s*\K[0-9]+' | head -1)
  HIGH_COUNT=$(echo "$SCAN_OUTPUT" | grep -oP 'HIGH:\s*\K[0-9]+' | head -1)

  if [[ ! "$CRITICAL_COUNT" =~ ^[0-9]+$ || ! "$HIGH_COUNT" =~ ^[0-9]+$ ]]; then
    echo "🚫 BLOQUEADO: el escaneo no devolvió un resultado interpretable." >&2
    exit 2
  fi

  if [[ "$CRITICAL_COUNT" -gt 0 || "$HIGH_COUNT" -gt 0 ]]; then
    echo "🚫 BLOQUEADO: skill con riesgos (CRITICAL: $CRITICAL_COUNT, HIGH: $HIGH_COUNT) en $SOURCE" >&2
    exit 2
  fi

  echo "✅ [Skills] Escaneo limpio: $SOURCE" >&2
  exit 0
fi

# ------------------------------------------------------------------
# 2) SERVIDORES MCP
# ------------------------------------------------------------------
if [[ "$COMMAND" == *"claude mcp add"* ]] || \
   [[ "$COMMAND" == *"mcp.json"* ]] || \
   [[ "$COMMAND" == *"claude_desktop_config.json"* ]]; then

  echo "🔍 [MCP] Detectada configuración de servidor MCP. Escaneando con mcpsec..." >&2
  SCAN_OUTPUT=$(npx --yes mcpsec scan --json 2>&1)
  SCAN_EXIT=$?
  echo "$SCAN_OUTPUT" >&2

  # Fail closed: si mcpsec no pudo correr (red, paquete no encontrado, etc.)
  # no caemos en "escaneo limpio" por descarte.
  if [[ $SCAN_EXIT -ne 0 ]]; then
    echo "🚫 BLOQUEADO: no se pudo completar el escaneo de seguridad MCP (exit $SCAN_EXIT)" >&2
    echo "No se permite continuar sin un escaneo exitoso." >&2
    exit 2
  fi

  CRITICAL_COUNT=$(echo "$SCAN_OUTPUT" | "$JQ_BIN" -r '[.findings[]? | select(.severity=="critical")] | length' 2>/dev/null)
  HIGH_COUNT=$(echo "$SCAN_OUTPUT" | "$JQ_BIN" -r '[.findings[]? | select(.severity=="high")] | length' 2>/dev/null)

  # Fail closed también acá: un JSON inválido no cuenta como "0 hallazgos".
  if [[ ! "$CRITICAL_COUNT" =~ ^[0-9]+$ || ! "$HIGH_COUNT" =~ ^[0-9]+$ ]]; then
    echo "🚫 BLOQUEADO: no se pudo interpretar la salida del escaneo MCP (JSON inválido)" >&2
    echo "No se permite continuar sin un escaneo interpretable." >&2
    exit 2
  fi

  if [[ "$CRITICAL_COUNT" -gt 0 || "$HIGH_COUNT" -gt 0 ]]; then
    echo "🚫 BLOQUEADO: configuración MCP con riesgos (CRITICAL: $CRITICAL_COUNT, HIGH: $HIGH_COUNT)" >&2
    echo "Revisá el detalle arriba antes de continuar." >&2
    exit 2
  fi

  echo "✅ [MCP] Escaneo limpio" >&2
  exit 0
fi

# Cualquier otro comando: no es asunto de este hook, dejar pasar
exit 0
