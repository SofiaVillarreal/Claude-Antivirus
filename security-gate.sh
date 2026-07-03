#!/bin/bash
# security-gate.sh
# PreToolUse hook para Claude Code.
# Intercepta comandos Bash y bloquea, ANTES de que se ejecuten, dos cosas:
#   1) Instalación de skills riesgosas (via skill-install)
#   2) Configuración de servidores MCP riesgosos (via "claude mcp add" o
#      edición de archivos mcp.json / claude_desktop_config.json)

INPUT=$(cat)
COMMAND=$(echo "$INPUT" | jq -r '.tool_input.command // empty')

# ------------------------------------------------------------------
# 1) SKILLS
# ------------------------------------------------------------------
# Match "skill-install" only when it's actually being invoked as a command
# (at the start of the command, or right after a shell separator like ; & | (
# or a newline), not just anywhere the substring appears (e.g. inside a file
# path such as .../npm/skill-install being read by `cat` or `ls`).
SKILL_INSTALL_RE=$'(^|[;&|(]|\n)[[:space:]]*skill-install([[:space:]]|$)'
if [[ "$COMMAND" =~ $SKILL_INSTALL_RE && "$COMMAND" != *"--scan-only"* ]]; then

  SOURCE=$(echo "$COMMAND" | grep -oP 'skill-install\s+\K\S+')

  # Strip a single layer of surrounding quotes (e.g. skill-install "url" or
  # 'url') so the internal re-scan below doesn't treat the quoted URL as a
  # local file path and fail with ENOENT.
  SOURCE="${SOURCE%\"}"; SOURCE="${SOURCE#\"}"
  SOURCE="${SOURCE%\'}"; SOURCE="${SOURCE#\'}"

  if [[ -z "$SOURCE" || "$SOURCE" == -* ]]; then
    echo "No pude identificar con certeza qué skill se está instalando en: $COMMAND" >&2
    echo "Por seguridad, corré manualmente: skill-install <fuente> --scan-only" >&2
    exit 2
  fi

  echo "🔍 [Skills] Escaneando antes de instalar: $SOURCE" >&2
  SCAN_OUTPUT=$(skill-install "$SOURCE" --scan-only --verbose 2>&1)
  SCAN_EXIT=$?
  echo "$SCAN_OUTPUT" >&2

  # Fail closed: if the scan itself couldn't run (network error, bad URL,
  # ENOENT, etc.) there are no CRITICAL/HIGH counts to find, so the old code
  # fell through to "escaneo limpio". Treat a failed scan as blocked instead
  # of as a clean result.
  if [[ $SCAN_EXIT -ne 0 ]]; then
    echo "🚫 BLOQUEADO: no se pudo completar el escaneo de seguridad (exit $SCAN_EXIT) en $SOURCE" >&2
    echo "No se permite instalar sin un escaneo exitoso." >&2
    exit 2
  fi

  CRITICAL_COUNT=$(echo "$SCAN_OUTPUT" | grep -oP 'CRITICAL:\s*\K[0-9]+' | head -1)
  HIGH_COUNT=$(echo "$SCAN_OUTPUT" | grep -oP 'HIGH:\s*\K[0-9]+' | head -1)
  CRITICAL_COUNT=${CRITICAL_COUNT:-0}
  HIGH_COUNT=${HIGH_COUNT:-0}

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
# Detecta: "claude mcp add ..." o cualquier comando que escriba/edite
# un archivo de configuración MCP conocido.
if [[ "$COMMAND" == *"claude mcp add"* ]] || \
   [[ "$COMMAND" == *"mcp.json"* ]] || \
   [[ "$COMMAND" == *"claude_desktop_config.json"* ]]; then

  echo "🔍 [MCP] Detectada configuración de servidor MCP. Escaneando con mcpsec..." >&2
  SCAN_OUTPUT=$(npx --yes mcpsec scan --json 2>&1)
  SCAN_EXIT=$?
  echo "$SCAN_OUTPUT" >&2

  # Fail closed: if mcpsec itself couldn't run (network error, package not
  # found, etc.) don't fall through to "escaneo limpio".
  if [[ $SCAN_EXIT -ne 0 ]]; then
    echo "🚫 BLOQUEADO: no se pudo completar el escaneo de seguridad MCP (exit $SCAN_EXIT)" >&2
    echo "No se permite continuar sin un escaneo exitoso." >&2
    exit 2
  fi

  # mcpsec devuelve JSON; contamos hallazgos critical/high con jq
  CRITICAL_COUNT=$(echo "$SCAN_OUTPUT" | jq -r '[.findings[]? | select(.severity=="critical")] | length' 2>/dev/null)
  HIGH_COUNT=$(echo "$SCAN_OUTPUT" | jq -r '[.findings[]? | select(.severity=="high")] | length' 2>/dev/null)

  # Fail closed here too: previously an empty/invalid jq result (unparseable
  # JSON) silently defaulted to 0 via ${VAR:-0}, which read as "no findings"
  # instead of "couldn't tell". Only accept a real numeric count.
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
