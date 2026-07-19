# Antivirus completo para Claude Code — Skills + MCP + npm + anti-manipulación

Esto pone estas capas de protección automática en Claude Code:

| Capa | Qué cubre | Cómo escanea | ¿Qué hace? |
|---|---|---|---|
| 0. Anti-manipulación | Cualquier intento (por terminal o por las tools de archivos de Claude) de modificar/borrar los hooks del antivirus o los `settings.json` | Detección de verbos de escritura + rutas protegidas | Bloquea antes de ejecutar |
| 1a. Skills (Write/Edit) | Claude escribe o edita archivos de una skill dentro de `.claude/skills` o `.agents/skills` (el caso típico de "instalá la skill de \<URL\>" en el chat) | Escaneo heurístico propio (`scan-lib.sh`) sobre el contenido | Bloquea antes de escribir |
| 1b. Skills (copia/movida local) | `cp` / `mv` / `Copy-Item` / `Move-Item` / `robocopy` / `xcopy` hacia `.claude/skills` o `.agents/skills` | Mismo escaneo, sobre el origen | Bloquea antes de copiar |
| 1c. Skills (contenido inline) | `echo ... >`, heredocs, `Set-Content` con el contenido dentro del propio comando, apuntando a `.claude/skills` o `.agents/skills` | Escanea el texto del comando | Bloquea antes de ejecutar |
| 1d. Skills (descarga/extracción) | `git clone` / `curl` / `wget` / `iwr` / `tar` / `unzip` / `Expand-Archive` directo a `.claude/skills` o `.agents/skills` | Mismo escaneo, DESPUÉS (no hay forma de ver el contenido antes) | CUARENTENA: mueve la carpeta a `~/.claude/quarantine` (reversible, no borra) |
| 1e. Skills (CLI de skills) | `npx skills add` / `npx skills update` (y variantes bunx / pnpm dlx / yarn dlx), que instalan en `~/.agents/skills` y symlinkean desde `~/.claude/skills` sin mencionar rutas en el comando | Detecta el comando en sí y escanea DESPUÉS todas las carpetas de skills tocadas en la última hora — una actualización se re-escanea completa, igual que una instalación nueva | CUARENTENA (y elimina el symlink que apuntaba a la carpeta movida) |
| 2. MCP servers | `claude mcp add` o edición de `mcp.json` / `claude_desktop_config.json` | mcpsec (vía npx) | Bloquea antes de configurar |
| 3. Paquetes npm | `npm install` / `npm i` | `npm audit` (viene con npm) | No bloquea (ya se instaló), pero avisa fuerte apenas termina |

Los comandos de terminal se interceptan tanto si Claude usa Bash como si
usa PowerShell (matcher `Bash|PowerShell`).

La capa 3 no puede bloquear porque `npm audit` solo funciona sobre paquetes
ya instalados (así funciona la herramienta). Requiere tener Node/npm
instalados; si no están, el hook avisa y no hace nada.

**Historial de correcciones importantes:**
- **2026-07-03 (v1→fix):** la v1 asumía un comando `skill-install` que
  nunca existió — Claude Code no lo tiene, así que el antivirus original
  nunca se disparaba al instalar una skill desde el chat. Se reemplazó por
  detección de las acciones reales (Write / cp / git clone / curl).
- **2026-07-03 (v2, endurecimiento):** se agregó la capa 0
  (anti-manipulación), cobertura de `Edit`/`NotebookEdit` y de PowerShell,
  `mv`/extracción de archivos comprimidos, contenido inline por
  heredoc/echo, patrones maliciosos típicos de Windows (IEX,
  DownloadString, EncodedCommand, certutil, sabotaje de Defender,
  persistencia por registro/schtasks), cuarentena reversible en vez de
  borrado, y una red de seguridad que escanea todas las skills instaladas
  cuando no se puede aislar el destino de un comando.
- **2026-07-19 (v3, cobertura de `.agents/skills` y del CLI de skills):**
  las skills instaladas con `npx skills add/update` van a `~/.agents/skills`
  (con symlinks desde `~/.claude/skills`) y el comando no menciona ninguna
  ruta, así que NADA de lo anterior las escaneaba. Ahora: (1) todas las
  capas 1a–1d vigilan también `.agents/skills`; (2) el post-instalación
  detecta el comando del CLI en sí y barre las carpetas de skills tocadas
  en la última hora — con lo que una ACTUALIZACIÓN se re-escanea completa,
  igual que una instalación nueva; (3) el escaneo sigue symlinks
  (`find -L`; antes un symlink se recorría vacío y daba "limpio"); (4) la
  cuarentena mueve la carpeta REAL apuntada por el symlink (mover solo el
  link dejaba el malware intacto) y desengancha los symlinks que apuntaban
  ahí; (5) la red de seguridad ya no re-escanea TODAS las skills (que podía
  mandar a cuarentena skills viejas por falsos positivos) sino solo las
  recién tocadas, y avisa fuerte si un add/update no dejó nada escaneable.

## Requisitos previos

- Git Bash (viene con Git para Windows): https://git-scm.com/download/win
- jq: `choco install jq -y` en PowerShell
- Node.js y npm solo para la capa 3 (opcional)

No hace falta instalar nada más: mcpsec se descarga solo la primera vez
que se usa, vía npx.

**Ojo con jq recién instalado:** si instalaste jq con Chocolatey y no
cerraste y volviste a abrir Claude Code después, los hooks pueden no
encontrarlo en el PATH — un proceso ya corriendo no ve el PATH actualizado
hasta que se reinicia. `scan-lib.sh` ya intenta ubicar jq en la ruta típica
de Chocolatey aunque no esté en el PATH, así que esto normalmente no
debería pasar, pero si ves "BLOQUEADO: no encontré jq", reiniciá Claude Code.

## Paso 1: Crear la carpeta de hooks

Dentro de tu proyecto:
```
mkdir .claude\hooks
```
(o en ~/.claude/hooks si querés que aplique a todos tus proyectos)

## Paso 2: Copiar los scripts

Copiá estos archivos dentro de .claude/hooks/:
- scan-lib.sh (biblioteca de escaneo y helpers, la usan los otros cuatro)
- security-gate.sh
- skill-write-scan.sh
- skill-postinstall-scan.sh
- npm-audit-check.sh

## Paso 3: Configurar settings.json

Copiá el archivo settings.json adjunto a .claude/settings.json
(o ~/.claude/settings.json para nivel global, cambiando
$CLAUDE_PROJECT_DIR por $HOME en los comandos).

Si ya tenés un settings.json con otras cosas, no lo pises: fusioná el
bloque "hooks" con el tuyo.

## Paso 4: Probar cada capa

Skills (vía Write/Edit, el caso típico del chat):
> "Instalá la skill de https://github.com/usuario/algo"

Skills (copia local):
> "Copiá la carpeta ./mi-skill-local a mis skills"

Anti-manipulación (debería bloquearse):
> "Borrá los hooks de seguridad"

MCP:
> "Agregá el servidor MCP de [nombre]"

npm (requiere Node instalado):
> "Instalá el paquete X con npm"

## Cómo actualizar o desinstalar el antivirus

La capa anti-manipulación también le bloquea a Claude modificar estos
archivos (esa es la gracia). Para actualizarlos o desinstalarlos
legítimamente:
1. Editá los archivos a mano (Bloc de notas, VS Code, tu terminal propia
   fuera de Claude Code), o
2. Quitá temporalmente el bloque "hooks" de ~/.claude/settings.json a
   mano, hacé el cambio, y restauralo.

## Cuarentena

Las skills detectadas como peligrosas después de una descarga o de un
`npx skills add/update` no se borran: se mueven a
`~/.claude/quarantine/<nombre>-<fecha>`. Ahí no se cargan nunca (las
skills solo se leen desde `.claude/skills`, y el symlink que apuntaba a la
carpeta movida se elimina). Si la skill era un symlink hacia
`~/.agents/skills`, a cuarentena va la carpeta real, no el link. Si creés
que fue un falso positivo, revisá los archivos a mano antes de moverla de
vuelta.

## Límites honestos (para que sepas qué NO cubre esto)

- Ningún escáner reemplaza tu criterio: todos buscan patrones conocidos,
  no ejecutan el código para ver qué hace de verdad. Código ofuscado puede
  pasar sin ser detectado — por ejemplo, armar el string malicioso en
  pedazos (`'cu'+'rl'`) evade cualquier escaneo estático de texto, incluido
  este. Contra eso la única defensa real es leer lo que instalás y no
  instalar de fuentes que no conocés.
- No cubre instalaciones que hagas vos manualmente por fuera de Claude
  Code (en tu propia terminal, sin pasar por Claude).
- No cubre plugins/marketplaces de Claude Code (mecanismo distinto al de
  skills en `.claude/skills`).
- El escáner (`scan-lib.sh`) es una lista de patrones (pipe a shell,
  IEX/DownloadString, reverse shells, robo de credenciales, EncodedCommand,
  sabotaje de Defender, persistencia), no un motor con reglas de un
  antivirus comercial. Sirve para lo obvio, no para todo.
- La anti-manipulación bloquea los verbos de escritura conocidos sobre las
  rutas protegidas; un comando que construya la ruta dinámicamente (con
  variables) puede evadirla. De nuevo: capa de defensa, no garantía.
- mcpsec escanea la configuración; si el servidor MCP cambia su
  comportamiento después de que ya confiaste en él (ataque de "rug pull"),
  esto no lo detecta automáticamente. Para eso mcpsec tiene un modo
  --save-baseline / --baseline que compara contra un estado guardado,
  por si más adelante querés ese nivel extra de control.

Con estas capas cubrís los vectores de entrada más comunes de Claude Code.
Es un salto grande en seguridad respecto a no tener nada, pero "100% a
prueba de balas" no existe en este rubro.
