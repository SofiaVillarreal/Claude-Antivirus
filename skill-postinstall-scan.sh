#!/bin/bash
# skill-postinstall-scan.sh (v2)
# PostToolUse hook para Claude Code (matcher: Bash|PowerShell).
# Cubre las vías de instalación cuyo contenido no existe antes de ejecutar
# el comando: git clone / curl / wget / Invoke-WebRequest / tar / unzip /
# Expand-Archive apuntando a .claude/skills. Corre DESPUÉS del comando,
# escanea lo que quedó en disco y, si es peligroso, lo mueve a CUARENTENA
# (~/.claude/quarantine) en vez de borrarlo: reversible si fue un falso
# positivo, inofensivo si era malware de verdad (las skills solo se cargan
# desde .claude/skills).

source "$(dirname "${BASH_SOURCE[0]}")/scan-lib.sh"

QUARANTINE_ROOT="$HOME/.claude/quarantine"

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

FETCH_RE='(git[[:space:]]+clone|curl|wget|Invoke-WebRequest|Invoke-RestMethod|iwr|irm|Start-BitsTransfer|tar|unzip|7z|Expand-Archive|mv|Move-Item)([[:space:]]|$)'
if [[ ! "$COMMAND" =~ $FETCH_RE ]]; then
  exit 0
fi

# quarantine_and_report <dir>
quarantine_and_report() {
  local dir="$1"
  local name ts dest
  name=$(basename "$dir")
  ts=$(date +%Y%m%d-%H%M%S)
  dest="$QUARANTINE_ROOT/$name-$ts"
  mkdir -p "$QUARANTINE_ROOT"
  if mv -- "$dir" "$dest"; then
    echo "🚫 CUARENTENA: la skill quedó movida a $dest y NO está instalada." >&2
    echo "Si creés que es un falso positivo, revisala ahí a mano antes de restaurarla." >&2
  else
    echo "⚠️  No pude mover $dir a cuarentena. Revisala y borrala a mano YA." >&2
  fi
}

# scan_and_quarantine <dir>  -> devuelve 0 si limpio, 1 si hubo cuarentena/duda
scan_and_quarantine() {
  local dir="$1"
  local scan_output
  echo "🔍 [Skills] Escaneo post-instalación en: $dir" >&2
  scan_output=$(scan_path_for_danger "$dir")
  echo "$scan_output" >&2
  if ! parse_counts "$scan_output"; then
    echo "⚠️  Escaneo no interpretable en $dir; por precaución va a cuarentena." >&2
    quarantine_and_report "$dir"
    return 1
  fi
  if [[ "$CRITICAL_COUNT" -gt 0 || "$HIGH_COUNT" -gt 0 ]]; then
    echo "🚫 Skill con riesgos (CRITICAL: $CRITICAL_COUNT, HIGH: $HIGH_COUNT) en $dir" >&2
    quarantine_and_report "$dir"
    return 1
  fi
  echo "✅ [Skills] Escaneo post-instalación limpio: $dir" >&2
  return 0
}

# Intentamos aislar la ruta destino exacta del comando.
DEST=$(echo "$COMMAND" | grep -ozP '[^\s"]*\.claude[/\\]skills[/\\][^\s"]*' | tr -d '\0' | tail -1)

if [[ -n "$DEST" && -d "$DEST" ]]; then
  scan_and_quarantine "$DEST"
  exit 0
fi
if [[ -n "$DEST" && -f "$DEST" ]]; then
  scan_and_quarantine "$(dirname "$DEST")"
  exit 0
fi

# No pudimos aislar el destino (variables, comodines, cd previo...): red de
# seguridad — escaneamos TODAS las skills instaladas, global y del proyecto.
CWD=$(echo "$INPUT" | "$JQ_BIN" -r '.cwd // empty')
for skills_root in "$HOME/.claude/skills" "$CWD/.claude/skills"; do
  [[ -d "$skills_root" ]] || continue
  for skill_dir in "$skills_root"/*/; do
    [[ -d "$skill_dir" ]] || continue
    scan_and_quarantine "${skill_dir%/}"
  done
done

exit 0
