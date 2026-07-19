#!/bin/bash
# scan-lib.sh (v3)
# Biblioteca compartida de escaneo heurístico y helpers, usada por
# security-gate.sh, skill-write-scan.sh, skill-postinstall-scan.sh y
# npm-audit-check.sh.
#
# IMPORTANTE (límite honesto): esto es un grep de patrones conocidos, no un
# sandbox que ejecuta el código. Código bien ofuscado puede pasar sin ser
# detectado. Ver INSTRUCCIONES.md.

# resolve_jq: encuentra jq aunque no esté en el PATH heredado por este
# proceso. Choco lo instala en Machine PATH, pero un proceso ya arrancado
# (como el que lanza estos hooks) puede tener cacheado un PATH viejo de
# antes de la instalación. Sin esto, "jq: command not found" hace que
# $COMMAND/$CONTENT queden vacíos y el hook entero pase de largo en
# silencio.
resolve_jq() {
  if command -v jq >/dev/null 2>&1; then
    JQ_BIN="jq"
    return 0
  fi
  local candidate
  for candidate in \
    "/c/ProgramData/chocolatey/bin/jq.exe" \
    "C:/ProgramData/chocolatey/bin/jq.exe" \
    "/mingw64/bin/jq" \
    "/usr/bin/jq"
  do
    if [[ -x "$candidate" ]]; then
      JQ_BIN="$candidate"
      return 0
    fi
  done
  JQ_BIN=""
  return 1
}
resolve_jq

# resolve_npm: mismo problema potencial que jq.
resolve_npm() {
  if command -v npm >/dev/null 2>&1; then
    NPM_BIN="npm"
    return 0
  fi
  local candidate
  for candidate in \
    "/c/Program Files/nodejs/npm.cmd" \
    "C:/Program Files/nodejs/npm.cmd" \
    "/c/ProgramData/chocolatey/bin/npm.exe"
  do
    if [[ -x "$candidate" ]]; then
      NPM_BIN="$candidate"
      return 0
    fi
  done
  NPM_BIN=""
  return 1
}

CRITICAL_PATTERNS=(
  # descargar y ejecutar en un solo paso (Linux/Git Bash)
  '(curl|wget)[^\n|]*\|[[:space:]]*(sudo[[:space:]]+)?(ba)?sh\b'
  'base64[[:space:]]+-d[^\n]*\|[[:space:]]*(ba)?sh\b'
  # descargar y ejecutar (Windows/PowerShell)
  'DownloadString[^\n]*Invoke-Expression'
  'Invoke-Expression[^\n]*(DownloadString|Invoke-WebRequest|Invoke-RestMethod|iwr\b|irm\b)'
  '(iwr|irm)\b[^\n]*\|[^\n]*(iex\b|Invoke-Expression)'
  'certutil[^\n]*-urlcache'
  '-EncodedCommand|[[:space:]]-enc[[:space:]]'
  # destrucción / sabotaje
  'rm[[:space:]]+-rf[[:space:]]+("?(~|/|\$HOME)"?)([[:space:]]|$)'
  'Set-MpPreference'
  'Add-MpPreference[^\n]*Exclusion'
  # reverse shells
  '/dev/tcp/'
  '\bnc\b[^\n]*-e[[:space:]]'
  # robo de credenciales
  '\.ssh/id_rsa\b'
  '\.aws/credentials\b'
  '\.claude[/\\]\.credentials\.json'
  # ejecución de contenido decodificado
  'eval\([[:space:]]*(atob|Buffer\.from)\('
  'FromBase64String[^\n]*(Invoke-Expression|iex\b)'
)

HIGH_PATTERNS=(
  '\bsudo\b'
  'chmod[[:space:]]+777'
  'curl[^\n]*-X[[:space:]]*POST[^\n]*\$\('
  'Invoke-(WebRequest|RestMethod)[^\n]*-Method[[:space:]]+Post'
  '[A-Za-z0-9+/]{200,}={0,2}'
  '\beval\('
  '\bInvoke-Expression\b|\biex\b'
  'DownloadString|DownloadFile'
  'FromBase64String'
  # persistencia (arranque automático / tareas programadas)
  'reg(\.exe)?[[:space:]]+add[^\n]*(\\|/)Run\b'
  'schtasks[^\n]*/create'
)

# scan_text_for_danger <texto>
# Imprime "CRITICAL: N", "HIGH: N" y el detalle de qué patrón matcheó.
scan_text_for_danger() {
  local text="$1"
  local critical=0 high=0
  local detail=""
  local pat
  for pat in "${CRITICAL_PATTERNS[@]}"; do
    if grep -qEi -- "$pat" <<< "$text"; then
      critical=$((critical + 1))
      detail+=$'\n'"  [CRITICAL] patrón sospechoso: $pat"
    fi
  done
  for pat in "${HIGH_PATTERNS[@]}"; do
    if grep -qEi -- "$pat" <<< "$text"; then
      high=$((high + 1))
      detail+=$'\n'"  [HIGH] patrón sospechoso: $pat"
    fi
  done
  echo "CRITICAL: $critical"
  echo "HIGH: $high"
  if [[ -n "$detail" ]]; then
    echo "Detalle:$detail"
  fi
}

# scan_path_for_danger <directorio-o-archivo>
# find -L: sigue symlinks. Las skills instaladas con el CLI de skills
# (`npx skills add`) son symlinks en ~/.claude/skills que apuntan a
# ~/.agents/skills; sin -L un symlink se recorre vacío y el escaneo daría
# "limpio" sin haber mirado un solo archivo.
scan_path_for_danger() {
  local target="$1"
  local combined
  combined=$(find -L "$target" -type f \( \
      -iname "*.sh" -o -iname "*.md" -o -iname "*.js" -o -iname "*.ts" \
      -o -iname "*.py" -o -iname "*.json" -o -iname "*.ps1" -o -iname "*.psm1" \
      -o -iname "*.yaml" -o -iname "*.yml" -o -iname "*.mjs" -o -iname "*.cjs" \
      -o -iname "*.bat" -o -iname "*.cmd" -o -iname "*.vbs" -o -iname "*.txt" \
      -o -iname "*.html" \
    \) -exec cat {} + 2>/dev/null)
  scan_text_for_danger "$combined"
}

# path_targets_skills_dir <ruta o texto>
# True si contiene un segmento .claude/skills o .agents/skills (con / o \).
# .agents/skills es donde instala de verdad el CLI de skills
# (`npx skills add`), que después symlinkea cada skill desde .claude/skills.
# El segmento puede terminar en separador de ruta, espacio, comillas o fin
# de string (antes solo / \ o fin: `cd ~/.claude/skills && ...` se escapaba).
path_targets_skills_dir() {
  [[ "$1" =~ [/\\]\.claude[/\\]skills([/\\]|[[:space:]\"\']|$) ]] && return 0
  [[ "$1" =~ [/\\]\.agents[/\\]skills([/\\]|[[:space:]\"\']|$) ]] && return 0
  return 1
}

# command_is_skills_cli <texto>
# True si el comando invoca el CLI de skills (npx/bunx/pnpm dlx/yarn dlx
# skills, o `skills` instalado global) con un verbo que instala o actualiza.
# Ese CLI no menciona ninguna ruta en el comando: instala en ~/.agents/skills
# y symlinkea desde ~/.claude/skills, así que la detección por ruta nunca lo
# ve — hay que detectar el comando en sí.
SKILLS_CLI_RE=$'(^|[;&|(]|\n)[[:space:]]*((npx|bunx)[[:space:]]+(-y[[:space:]]+|--yes[[:space:]]+)*|pnpm[[:space:]]+dlx[[:space:]]+|yarn[[:space:]]+dlx[[:space:]]+)?skills(@[^[:space:]]+)?[[:space:]]+(add|install|update|upgrade)([[:space:]]|$)'
command_is_skills_cli() {
  [[ "$1" =~ $SKILLS_CLI_RE ]]
}

# path_targets_protected_config <ruta o texto>
# True si contiene rutas del propio antivirus: .claude/hooks o los
# settings.json de Claude Code. Es la base de la protección
# anti-manipulación (que una skill maliciosa no pueda desactivar esto).
path_targets_protected_config() {
  [[ "$1" =~ [/\\]\.claude[/\\]hooks([/\\]|[[:space:]\"\']|$) ]] && return 0
  [[ "$1" =~ [/\\]\.claude[/\\]settings(\.local)?\.json ]] && return 0
  return 1
}

# parse_counts <salida-de-scan>
# Setea CRITICAL_COUNT y HIGH_COUNT; devuelve 1 si no son numéricos.
parse_counts() {
  CRITICAL_COUNT=$(echo "$1" | grep -oP 'CRITICAL:\s*\K[0-9]+' | head -1)
  HIGH_COUNT=$(echo "$1" | grep -oP 'HIGH:\s*\K[0-9]+' | head -1)
  [[ "$CRITICAL_COUNT" =~ ^[0-9]+$ && "$HIGH_COUNT" =~ ^[0-9]+$ ]]
}
