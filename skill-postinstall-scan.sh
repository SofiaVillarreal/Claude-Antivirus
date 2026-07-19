#!/bin/bash
# skill-postinstall-scan.sh (v3)
# PostToolUse hook para Claude Code (matcher: Bash|PowerShell).
# Cubre las vías de instalación cuyo contenido no existe antes de ejecutar
# el comando:
#   a) descargas/extracciones directas (git clone / curl / wget /
#      Invoke-WebRequest / tar / unzip / Expand-Archive / mv) apuntando a
#      .claude/skills o .agents/skills;
#   b) el CLI de skills (`npx skills add/update/...`), que instala en
#      ~/.agents/skills y symlinkea desde ~/.claude/skills SIN mencionar
#      ninguna ruta en el comando — por eso acá el disparador es el comando
#      mismo, no la ruta.
# Corre DESPUÉS del comando, escanea lo que quedó en disco y, si es
# peligroso, lo mueve a CUARENTENA (~/.claude/quarantine) en vez de
# borrarlo: reversible si fue un falso positivo, inofensivo si era malware
# de verdad. Una ACTUALIZACIÓN de skill se trata igual que una instalación
# nueva: toda carpeta tocada recientemente se re-escanea completa.

source "$(dirname "${BASH_SOURCE[0]}")/scan-lib.sh"

# CLAUDE_AV_HOME existe SOLO para poder testear este hook contra un HOME de
# mentira (bash skill-postinstall-scan.sh < test.json). Claude Code nunca la
# setea, y el texto del comando escaneado no puede influir en el entorno de
# este proceso.
AV_HOME="${CLAUDE_AV_HOME:-$HOME}"
QUARANTINE_ROOT="$AV_HOME/.claude/quarantine"

# Ventana de "recién tocado" (minutos) para decidir qué carpetas re-escanear
# tras un add/update. Verificado en esta máquina: el CLI de skills deja
# mtimes frescos en carpeta y archivos al instalar.
RECENT_MMIN=60

INPUT=$(cat)
if [[ -z "$JQ_BIN" ]]; then
  # PostToolUse: el comando ya corrió, no hay nada que bloquear acá. Avisamos
  # fuerte porque sin jq no podemos ni saber si instaló o actualizó skills.
  echo "⚠️  [Skills] No encontré jq: no pude verificar si el comando recién ejecutado instaló o actualizó skills." >&2
  echo "Instalá jq (choco install jq -y) para que el escaneo post-instalación funcione." >&2
  exit 0
fi
COMMAND=$(echo "$INPUT" | "$JQ_BIN" -r '.tool_input.command // empty')

FETCH_RE='(git[[:space:]]+clone|curl|wget|Invoke-WebRequest|Invoke-RestMethod|iwr|irm|Start-BitsTransfer|tar|unzip|7z|Expand-Archive|mv|Move-Item)([[:space:]]|$)'

SKILLS_CLI=0
if command_is_skills_cli "$COMMAND"; then
  SKILLS_CLI=1
elif path_targets_skills_dir "$COMMAND"; then
  if [[ ! "$COMMAND" =~ $FETCH_RE ]]; then
    exit 0
  fi
else
  exit 0
fi

# remove_links_to <carpeta-que-va-a-cuarentena>
# Borra los symlinks de los roots de skills que apunten a esa carpeta (si
# quedaran, serían links rotos; la skill igual no cargaría, pero mejor no
# dejar basura colgando). La comparación es por identidad de archivo (-ef,
# mismo device+inodo), no por string de ruta: en Windows la misma carpeta
# puede canonicalizarse con formas distintas (/tmp/... vs /c/Users/.../Temp)
# y la comparación textual falla.
remove_links_to() {
  local real="$1" link
  for link in "$AV_HOME/.claude/skills"/* "$AV_HOME/.agents/skills"/*; do
    [[ -L "$link" ]] || continue
    if [[ "$link" -ef "$real" ]]; then
      rm -f -- "$link"
      echo "   (symlink que apuntaba ahí eliminado: $link)" >&2
    fi
  done
}

# quarantine_and_report <dir>
quarantine_and_report() {
  local dir="${1%/}"
  local real name ts dest
  # Si nos pasaron un symlink (p. ej. ~/.claude/skills/X -> ~/.agents/skills/X),
  # a cuarentena va el DESTINO real: mover solo el symlink dejaría el
  # contenido malicioso intacto en .agents/skills.
  if [[ -L "$dir" ]]; then
    real=$(readlink -f -- "$dir")
  else
    real="$dir"
  fi
  name=$(basename "$real")
  ts=$(date +%Y%m%d-%H%M%S)
  dest="$QUARANTINE_ROOT/$name-$ts"
  mkdir -p "$QUARANTINE_ROOT"
  # Primero desenganchar los symlinks que apuntan a la carpeta (-ef solo
  # funciona mientras el destino sigue existiendo) y recién después moverla.
  # Si el mv fallara, la skill queda sin symlink: deshabilitada, que es el
  # lado seguro.
  remove_links_to "$real"
  if mv -- "$real" "$dest"; then
    echo "🚫 CUARENTENA: la skill quedó movida a $dest y NO está instalada." >&2
    echo "Si creés que es un falso positivo, revisala ahí a mano antes de restaurarla." >&2
  else
    echo "⚠️  No pude mover $real a cuarentena. Revisala y borrala a mano YA." >&2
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

# ------------------------------------------------------------------
# Caso 1: el comando menciona una ruta destino explícita → escanear esa.
# (No aplica al CLI de skills, que no menciona rutas.)
# ------------------------------------------------------------------
DEST=$(echo "$COMMAND" | grep -ozP '[^\s"]*\.(claude|agents)[/\\]skills[/\\][^\s"]*' | tr '\0' '\n' | tail -1)

if [[ "$SKILLS_CLI" -eq 0 ]]; then
  if [[ -n "$DEST" && -d "$DEST" ]]; then
    scan_and_quarantine "$DEST"
    exit 0
  fi
  if [[ -n "$DEST" && -f "$DEST" ]]; then
    scan_and_quarantine "$(dirname "$DEST")"
    exit 0
  fi
fi

# ------------------------------------------------------------------
# Caso 2 (CLI de skills, o destino no aislable): barrer las carpetas de
# skills TOCADAS RECIENTEMENTE en todos los roots, global y del proyecto.
# Escanear solo lo recién tocado cubre tanto `add` como `update` (la
# carpeta actualizada se re-escanea COMPLETA, igual que una instalación
# nueva) sin re-escanear skills viejas que este comando no tocó — que
# además podrían irse a cuarentena por un falso positivo sin que nadie
# las haya modificado.
# ------------------------------------------------------------------
CWD=$(echo "$INPUT" | "$JQ_BIN" -r '.cwd // empty')

declare -A SCANNED
FOUND_RECENT=0

# sweep_recent_in_root <root>
# Detecta con un solo find -L por root cualquier entrada (carpeta o archivo,
# a cualquier profundidad, siguiendo symlinks) modificada en la ventana, y
# escanea la carpeta de primer nivel que la contiene. El mapa SCANNED evita
# escanear dos veces la misma skill vista por dos roots (symlink en
# .claude/skills + carpeta real en .agents/skills).
sweep_recent_in_root() {
  local root="$1" name target canon
  [[ -d "$root" ]] || return 0
  while IFS= read -r name; do
    [[ -n "$name" ]] || continue
    target="$root/$name"
    [[ -e "$target" ]] || continue
    canon=$(readlink -f -- "$target" 2>/dev/null || echo "$target")
    [[ -n "${SCANNED[$canon]:-}" ]] && continue
    SCANNED[$canon]=1
    FOUND_RECENT=1
    scan_and_quarantine "$target"
  done < <(cd "$root" && find -L . -mindepth 1 -mmin "-$RECENT_MMIN" 2>/dev/null | cut -d/ -f2 | sort -u)
}

for skills_root in \
  "$AV_HOME/.agents/skills" \
  "$AV_HOME/.claude/skills" \
  "$CWD/.agents/skills" \
  "$CWD/.claude/skills"
do
  sweep_recent_in_root "$skills_root"
done

if [[ "$FOUND_RECENT" -eq 0 && "$SKILLS_CLI" -eq 1 ]]; then
  echo "⚠️  [Skills] El comando parece un add/update del CLI de skills, pero no encontré" >&2
  echo "ninguna carpeta tocada en los últimos $RECENT_MMIN minutos en ~/.agents/skills ni" >&2
  echo "~/.claude/skills. Si el comando instaló algo, no lo pude escanear: revisá a mano." >&2
fi

exit 0
