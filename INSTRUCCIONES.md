# Antivirus completo para Claude Code — Skills + MCP + npm

Esto pone tres capas de protección automática en Claude Code:

| Capa | Qué cubre | Cómo escanea | ¿Bloquea? |
|---|---|---|---|
| 1a. Skills (Write) | Claude escribe archivos de una skill directo dentro de `.claude/skills` (el caso típico de "instalá la skill de \<URL\>" en el chat) | Escaneo heurístico propio (`scan-lib.sh`) sobre el contenido, ANTES de crear el archivo | Sí, antes de escribir |
| 1b. Skills (copia local) | `cp` / `Copy-Item` / `robocopy` / `xcopy` de una skill ya en disco hacia `.claude/skills` | Mismo escaneo, sobre el origen, antes de copiar | Sí, antes de copiar |
| 1c. Skills (descarga por red) | `git clone` / `curl` / `wget` / `Invoke-WebRequest` directo a `.claude/skills` | Mismo escaneo, DESPUÉS de la descarga (no hay forma de ver el contenido antes) | Cuarentena: si es peligroso, borra la carpeta apenas se crea |
| 2. MCP servers | `claude mcp add` o edición de `mcp.json` / `claude_desktop_config.json` | mcpsec (vía npx, no requiere instalación aparte) | Sí, antes de configurar |
| 3. Paquetes npm | `npm install` / `npm i` | `npm audit` (ya lo tenés, viene con npm) | No bloquea (el paquete ya se instaló), pero avisa fuerte apenas termina |

La capa 3 no puede bloquear porque `npm audit` solo funciona sobre paquetes
ya instalados (así funciona la herramienta). Pero te avisa inmediatamente si
encuentra vulnerabilidades conocidas, así podés desinstalar antes de usarlo.

**Corrección importante (2026-07-03):** la v1 de esto asumía que existía un
comando llamado `skill-install` que hacía el escaneo. Ese comando nunca
existió — Claude Code no lo tiene, así que el antivirus original nunca se
disparaba cuando de verdad se instalaba una skill desde el chat. Las capas
1a/1b/1c de arriba reemplazan esa idea por detección de las acciones reales
(Write / cp / git clone / curl) y un escáner de patrones propio en
`scan-lib.sh`, sin depender de ninguna herramienta externa inexistente.

## Requisitos previos

- Git Bash (viene con Git para Windows): https://git-scm.com/download/win
- jq: `choco install jq -y` en PowerShell (ya tenés Chocolatey)
- Node.js y npm (ya los tenés instalados)

No hace falta instalar nada más: mcpsec se descarga solo la primera vez
que se usa, vía npx.

**Ojo con jq recién instalado:** si instalaste jq con Chocolatey y no
cerraste y volviste a abrir Claude Code (o la terminal) después, los hooks
pueden no encontrarlo en el PATH aunque `choco install` haya terminado bien
— un proceso ya corriendo no ve el PATH actualizado hasta que se reinicia.
`scan-lib.sh` ya intenta ubicar jq en la ruta típica de Chocolatey aunque no
esté en el PATH, así que esto normalmente no debería pasar, pero si ves
"BLOQUEADO: no encontré jq", reiniciá Claude Code.

## Paso 1: Crear la carpeta de hooks

Dentro de tu proyecto:
```
mkdir .claude\hooks
```
(o en ~/.claude/hooks si querés que aplique a todos tus proyectos)

## Paso 2: Copiar los scripts

Copiá estos archivos adjuntos dentro de .claude/hooks/:
- scan-lib.sh (biblioteca de escaneo, la usan los otros tres)
- security-gate.sh
- skill-write-scan.sh
- skill-postinstall-scan.sh
- npm-audit-check.sh

## Paso 3: Configurar settings.json

Copiá el archivo settings.json adjunto a .claude/settings.json
(o ~/.claude/settings.json para nivel global).

Si ya tenés un settings.json con otras cosas, no lo pises: fusioná el
bloque "hooks" con el tuyo. Notá que ahora hay un matcher nuevo para la
tool "Write" en PreToolUse, y un segundo hook en el PostToolUse de "Bash".

## Paso 4: Probar cada capa

Skills (vía Write, el caso típico del chat):
> "Instalá la skill de https://github.com/usuario/algo"

Skills (copia local):
> "Copiá la carpeta ./mi-skill-local a mis skills"

MCP:
> "Agregá el servidor MCP de [nombre]"

npm:
> "Instalá el paquete X con npm"

En todos los casos deberías ver el escaneo correspondiente correr solo,
antes (o después, en el caso de npm y de las descargas por red) de que la
acción se complete.

## Límites honestos (para que sepas qué NO cubre esto)

- Ningún escáner reemplaza tu criterio: todos buscan patrones conocidos,
  no ejecutan el código para ver qué hace de verdad. Código muy bien
  ofuscado puede pasar sin ser detectado.
- No cubre instalaciones que hagas vos manualmente por fuera de Claude
  Code (en tu propia terminal, sin pasar por Claude).
- No cubre plugins/marketplaces de Claude Code (mecanismo distinto al de
  skills en `.claude/skills`).
- El escáner de skills (`scan-lib.sh`) es una lista corta de patrones
  (pipe a shell, reverse shells, lectura de credenciales, `eval` de
  contenido decodificado, etc.), no un motor con reglas de un antivirus
  comercial. Sirve para lo obvio, no para todo.
- mcpsec escanea la configuración; si el servidor MCP cambia su
  comportamiento después de que ya confiaste en él (ataque de "rug pull"),
  esto no lo detecta automáticamente. Para eso mcpsec tiene un modo
  --save-baseline / --baseline que compara contra un estado guardado,
  por si más adelante querés ese nivel extra de control.

Con estas tres capas cubrís los vectores de entrada más comunes de
Claude Code. Es un salto grande en seguridad respecto a no tener nada,
pero "100% a prueba de balas" no existe en este rubro.
