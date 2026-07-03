# Antivirus completo para Claude Code — Skills + MCP + npm

Esto pone tres capas de protección automática en Claude Code:

| Capa | Qué cubre | Herramienta | ¿Bloquea? |
|---|---|---|---|
| 1. Skills | `skill-install` de repos/SkillsMP | claude-skill-antivirus | Sí, antes de instalar |
| 2. MCP servers | `claude mcp add` o edición de `mcp.json` / `claude_desktop_config.json` | mcpsec (vía npx, no requiere instalación aparte) | Sí, antes de configurar |
| 3. Paquetes npm | `npm install` / `npm i` | `npm audit` (ya lo tenés, viene con npm) | No bloquea (el paquete ya se instaló), pero avisa fuerte apenas termina |

La capa 3 no puede bloquear porque `npm audit` solo funciona sobre paquetes
ya instalados (así funciona la herramienta). Pero te avisa inmediatamente si
encuentra vulnerabilidades conocidas, así podés desinstalar antes de usarlo.

## Requisitos previos

- Git Bash (viene con Git para Windows): https://git-scm.com/download/win
- jq: `choco install jq -y` en PowerShell (ya tenés Chocolatey)
- Node.js y npm (ya los tenés instalados)

No hace falta instalar nada más: mcpsec se descarga solo la primera vez
que se usa, vía npx.

## Paso 1: Crear la carpeta de hooks

Dentro de tu proyecto:
```
mkdir .claude\hooks
```
(o en ~/.claude/hooks si querés que aplique a todos tus proyectos)

## Paso 2: Copiar los scripts

Copiá estos dos archivos adjuntos dentro de .claude/hooks/:
- security-gate.sh
- npm-audit-check.sh

## Paso 3: Configurar settings.json

Copiá el archivo settings.json adjunto a .claude/settings.json
(o ~/.claude/settings.json para nivel global).

Si ya tenés un settings.json con otras cosas, no lo pises: fusioná el
bloque "hooks" con el tuyo.

## Paso 4: Probar cada capa

Skills:
> "Instalá la skill de https://github.com/usuario/algo"

MCP:
> "Agregá el servidor MCP de [nombre]"

npm:
> "Instalá el paquete X con npm"

En los tres casos deberías ver el escaneo correspondiente correr solo,
antes (o después, en el caso de npm) de que la acción se complete.

## Límites honestos (para que sepas qué NO cubre esto)

- Ningún escáner reemplaza tu criterio: todos buscan patrones conocidos,
  no ejecutan el código para ver qué hace de verdad. Código muy bien
  ofuscado puede pasar sin ser detectado.
- No cubre instalaciones que hagas vos manualmente por fuera de Claude
  Code (en tu propia terminal, sin pasar por Claude).
- No cubre plugins/marketplaces de Claude Code que no sean skills en el
  sentido de skill-install.
- mcpsec escanea la configuración; si el servidor MCP cambia su
  comportamiento después de que ya confiaste en él (ataque de "rug pull"),
  esto no lo detecta automáticamente. Para eso mcpsec tiene un modo
  --save-baseline / --baseline que compara contra un estado guardado,
  por si más adelante querés ese nivel extra de control.

Con estas tres capas cubrís los vectores de entrada más comunes de
Claude Code. Es un salto grande en seguridad respecto a no tener nada,
pero "100% a prueba de balas" no existe en este rubro.
