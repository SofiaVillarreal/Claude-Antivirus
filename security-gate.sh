#!/bin/bash
# security-gate.sh (v2)
# PreToolUse hook para Claude Code (matcher: Bash|PowerShell).
# Intercepta comandos de terminal y bloquea, ANTES de que se ejecuten:
#   0) Manipulación del propio antivirus (.claude/hooks, settings.json)
#   1) Copiar/mover una skill ya en disco hacia .claude/skills
#   2) Escribir contenido inline (echo/heredoc/Set-Content) en .claude/skills
#   3) Configuración de servidores MCP riesgosos
#
# Las vías que no se pueden ver antes de ejecutar (git clone / curl directo
# a .claude/skills) las cubre skill-postinstall-scan.sh con cuarentena.
# La vía en la que Claude escribe archivos con las tools Write/Edit la
# cubre skill-write-scan.sh.

source "$(dirname "${BASH_SOURCE[0]}")/scan-lib.sh"

INPUT=$(cat)
if [[ -z "$JQ_BIN" ]]; then
  echo "🚫 BLOQUEADO: no encontré jq en este entorno, el antivirus no puede leer el comando." >&2
  echo "Instalalo (choco install jq -y) y abrí una terminal/Claude Code nuevos." >&2
  exit 2
fi
COMMAND=$(echo "$INPUT" | "$JQ_BIN" -r '.tool_input.command // empty')

# ------------------------------------------------------------------
# 0) ANTI-MANIPULACIÓN: nadie toca el antivirus por acá
# ------------------------------------------------------------------
# Si el comando usa un verbo que escribe/borra Y menciona .claude/hooks o
# settings.json, se bloquea. Esto evita que una skill o instrucción
# maliciosa desactive los hooks, borre los scripts o reescriba la config.
# Leer (cat/ls/grep/bash script.sh) sigue permitido.
TAMPER_VERB_RE=$'(^|[;&|(]|\n)[[:space:]]*(rm|rmdir|mv|cp|tee|chmod|chown|truncate|sed|Remove-Item|Move-Item|Copy-Item|Set-Content|Add-Content|Out-File|New-Item)[[:space:]]'
TAMPER_REDIR_RE='>>?[[:space:]]*["'\'']?[^[:space:]"'\'']*\.claude[/\\](hooks|settings)'
if path_targets_protected_config "$COMMAND"; then
  if [[ "$COMMAND" =~ $TAMPER_VERB_RE || "$COMMAND" =~ $TAMPER_REDIR_RE ]]; then
    echo "🚫 BLOQUEADO [anti-manipulación]: este comando modificaría el propio antivirus" >&2
    echo "(.claude/hooks o settings.json): $COMMAND" >&2
    echo "Si el cambio lo pediste vos a propósito, hacelo a mano con el Bloc de notas" >&2
    echo "(fuera de Claude Code), o quitá temporalmente el bloque \"hooks\" de" >&2
    echo "~/.claude/settings.json y reintentalo." >&2
    exit 2
  fi
fi

# ------------------------------------------------------------------
# 1) COPIAR/MOVER UNA SKILL YA EN DISCO HACIA .claude/skills
# ------------------------------------------------------------------
COPY_RE=$'(^|[;&|(]|\n)[[:space:]]*(cp|mv|Copy-Item|Move-Item|robocopy|xcopy)[[:space:]]'
if [[ "$COMMAND" =~ $COPY_RE ]] && path_targets_skills_dir "$COMMAND"; then

  # Token que sigue inmediatamente al verbo de copia (y sus flags), sea
  # entre comillas o suelto. El \K va DESPUÉS del nombre del comando para
  # anclar la búsqueda ahí y no confundirse con otras rutas entre comillas
  # que pueda haber antes en el comando (ej. una asignación de variable en
  # una línea previa de un comando multilínea, que es un falso positivo
  # real que vimos: agarraba la primera ruta entre comillas de TODO el
  # comando en vez de la del argumento de cp).
  SOURCE=$(echo "$COMMAND" | grep -ozP '(cp|mv|Copy-Item|Move-Item|robocopy|xcopy)[[:space:]]+(-\S+[[:space:]]+)*\K("[^"]+"|'"'"'[^'"'"']+'"'"'|[^[:space:]"'"'"']+)' | tr -d '\0' | head -1)

  # Limpiamos comillas sueltas y globs tipo carpeta/* para poder escanear.
  SOURCE="${SOURCE%\"}"; SOURCE="${SOURCE#\"}"
  SOURCE="${SOURCE%\'}"; SOURCE="${SOURCE#\'}"
  SOURCE="${SOURCE%/\*}"
  SOURCE="${SOURCE%\\\*}"

  if [[ -z "$SOURCE" || ! -e "$SOURCE" ]]; then
    echo "🔍 [Skills] Detecté una copia hacia .claude/skills pero no pude identificar" >&2
    echo "el origen con certeza en: $COMMAND" >&2
    echo "🚫 BLOQUEADO por precaución: no se puede escanear un origen que no encuentro." >&2
    echo "Tip: copiá la carpeta completa (sin comodines) para que el escáner la encuentre." >&2
    exit 2
  fi

  echo "🔍 [Skills] Escaneando origen antes de copiar a .claude/skills: $SOURCE" >&2
  SCAN_OUTPUT=$(scan_path_for_danger "$SOURCE")
  echo "$SCAN_OUTPUT" >&2

  if ! parse_counts "$SCAN_OUTPUT"; then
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
# 2) CONTENIDO INLINE HACIA .claude/skills (echo >, heredoc, Set-Content)
# ------------------------------------------------------------------
# Si el comando menciona .claude/skills y no fue una copia (ya cubierta
# arriba), el contenido peligroso — si lo hay — viene inline en el propio
# comando (heredoc, echo redirigido, Set-Content -Value, etc.). Escaneamos
# el texto completo del comando. Comandos inocentes (ls, cat) que solo
# mencionan la ruta pasan limpios sin fricción.
if path_targets_skills_dir "$COMMAND"; then
  SCAN_OUTPUT=$(scan_text_for_danger "$COMMAND")

  if ! parse_counts "$SCAN_OUTPUT"; then
    echo "🚫 BLOQUEADO: el escaneo no devolvió un resultado interpretable." >&2
    exit 2
  fi

  if [[ "$CRITICAL_COUNT" -gt 0 || "$HIGH_COUNT" -gt 0 ]]; then
    echo "🔍 [Skills] Comando que toca .claude/skills con contenido sospechoso:" >&2
    echo "$SCAN_OUTPUT" >&2
    echo "🚫 BLOQUEADO: (CRITICAL: $CRITICAL_COUNT, HIGH: $HIGH_COUNT)" >&2
    exit 2
  fi
  # Limpio: dejamos pasar; skill-postinstall-scan.sh revisará además lo
  # que haya quedado en disco después (git clone, unzip, etc.).
fi

# ------------------------------------------------------------------
# 3) SERVIDORES MCP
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
