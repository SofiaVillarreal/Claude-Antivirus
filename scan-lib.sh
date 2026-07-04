#!/bin/bash
# scan-lib.sh
# Biblioteca compartida de escaneo heurístico, usada por security-gate.sh,
# skill-write-scan.sh y skill-postinstall-scan.sh.
#
# IMPORTANTE (límite honesto): esto es un grep de patrones conocidos, no un
# sandbox que ejecuta el código. Código bien ofuscado puede pasar sin ser
# detectado. Ver INSTRUCCIONES.md.

# resolve_jq: encuentra jq aunque no esté en el PATH heredado por este
# proceso. Choco lo instala en Machine PATH, pero un proceso ya arrancado
# (como el que lanza estos hooks) puede tener cacheado un PATH viejo de
# antes de la instalación. Sin esto, "jq: command not found" hace que
# $COMMAND/$CONTENT queden vacíos y el hook entero pase de largo en
# silencio: era el bug más grave, más que el de "skill-install".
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

CRITICAL_PATTERNS=(
  '(curl|wget)[^\n|]*\|[[:space:]]*(sudo[[:space:]]+)?(ba)?sh\b'
  'base64[[:space:]]+-d[^\n]*\|[[:space:]]*(ba)?sh\b'
  'rm[[:space:]]+-rf[[:space:]]+("?(~|/|\$HOME)"?)([[:space:]]|$)'
  '/dev/tcp/'
  '\bnc\b[^\n]*-e[[:space:]]'
  '\.ssh/id_rsa\b'
  '\.aws/credentials\b'
  '\.claude[/\\]\.credentials\.json'
  'eval\([[:space:]]*(atob|Buffer\.from)\('
)

HIGH_PATTERNS=(
  '\bsudo\b'
  'chmod[[:space:]]+777'
  'curl[^\n]*-X[[:space:]]*POST[^\n]*\$\('
  '[A-Za-z0-9+/]{200,}={0,2}'
  '\beval\('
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

# scan_path_for_danger <directorio>
# Concatena los archivos de texto del árbol y los pasa por scan_text_for_danger.
scan_path_for_danger() {
  local dir="$1"
  local combined
  combined=$(find "$dir" -type f \( \
      -iname "*.sh" -o -iname "*.md" -o -iname "*.js" -o -iname "*.ts" \
      -o -iname "*.py" -o -iname "*.json" -o -iname "*.ps1" -o -iname "*.yaml" \
      -o -iname "*.yml" -o -iname "*.mjs" -o -iname "*.cjs" \
    \) -exec cat {} + 2>/dev/null)
  scan_text_for_danger "$combined"
}

# path_targets_skills_dir <ruta>
# True si la ruta (con / o \) contiene un segmento .claude/skills o .claude\skills.
path_targets_skills_dir() {
  local path="$1"
  [[ "$path" =~ [/\\]\.claude[/\\]skills([/\\]|$) ]]
}
