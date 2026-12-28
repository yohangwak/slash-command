# Slash Command

**Cambia el modelo y el esfuerzo (effort) de tu agente de programación con un solo atajo, sin salir de la conversación.**

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md)

**[Descargar para macOS](https://github.com/yohangwak/slash-command/releases/latest/download/Slash-Command.dmg)** · macOS 13 o posterior · Apple silicon e Intel  
**[Descargar para Windows](https://github.com/yohangwak/slash-command/releases/latest/download/Slash-Command-Windows-x64.zip)** · Windows 11 · x64

![Cada atajo cambia Claude Code entre Sonnet, Fable y Opus y sube el effort, con un aviso en cada cambio](docs/assets/demo.gif)

Slash Command es una app de la barra de menús de macOS y una app de la bandeja de Windows. Pulsa **⌥⌘1 … ⌥⌘9** (**Shift+Alt+1 … 9** en Windows) en tu terminal y el agente de la sesión en primer plano cambia al **modelo + effort** de ese preajuste. **⌥⌘=** y **⌥⌘-** suben o bajan el effort un nivel.

Funciona con **Claude Code, Codex, Grok, Antigravity y OpenCode**, en **Ghostty, Orca, iTerm2, WezTerm y kitty** en macOS y en **Windows Terminal, WezTerm y Orca (1.4.254 y anteriores)** en Windows.
En macOS también es compatible con los cinco agentes (Claude Code, Codex, Grok, Antigravity y OpenCode) en la interfaz de chat de **Orca** y **T3 Code**.

- **Una sola pulsación** en lugar de escribir `/model`, buscar la fila y fijar el effort.
- **En plena conversación.** Lo que estabas escribiendo se queda en el cuadro de entrada.
- **Solo en esta sesión.** Los valores predeterminados de tus sesiones nuevas no cambian. (OpenCode 2.4 guarda un esfuerzo por modelo y lo aplica a las sesiones abiertas, así que allí el esfuerzo que eliges queda guardado para ese modelo. Consulta [Agents](docs/agents.md#notes-per-agent).)
- **Un número, todos los agentes.** El preajuste 1 puede significar Opus en Claude Code y un modelo GPT en Codex. La app mira qué agente está en primer plano.
- **Cuidadosa por diseño.** Solo envía teclas cuando ve el cuadro de entrada del agente, y se detiene cuando no está segura.

## Instalación

### macOS

Requiere macOS 13 o posterior.

1. Descarga [**Slash-Command.dmg**](https://github.com/yohangwak/slash-command/releases/latest/download/Slash-Command.dmg).
2. Ábrelo y arrastra **Slash Command** a **Applications** (Aplicaciones).
3. Abre Slash Command desde la carpeta Aplicaciones. Aparecerá un icono con la tecla `/` en la barra de menús.
4. Abre **Ajustes…** desde ese icono y usa el cuadro **Permisos** de la parte superior. Sus botones abren por ti el panel correcto de Ajustes del Sistema.

**Con Homebrew**, sustituye los pasos 1 y 2 por:

```sh
brew install --cask yohangwak/tap/slash-command
```

Así también se enlaza la herramienta de línea de comandos como `slashcommand`.

Los permisos del paso 4:

| Permiso | Para qué sirve |
|---|---|
| **Accesibilidad** (macOS 27 lo muestra como *Device Control and Data Access*) | Leer la pantalla de Ghostty, saber qué pestaña de Orca está en pantalla, cambiar chats de T3 Code y comprobar que Broadcast Input de iTerm2 está desactivado |
| **Automatización** (Slash Command → Ghostty, Slash Command → iTerm2) | Escribir en la terminal. macOS lo pregunta la primera vez que pulsas un atajo allí |

WezTerm y kitty no necesitan ninguno de los dos, y Orca y T3 Code solo necesitan Accesibilidad. kitty necesita tener activado el control remoto. Consulta [Terminals](docs/terminals.md).

Para que se inicie al iniciar sesión, activa **Abrir al iniciar sesión** en **General** dentro de Ajustes.

<details>
<summary>Compilar desde el código fuente</summary>

```sh
git clone https://github.com/yohangwak/slash-command.git
cd slash-command
./scripts/build-app.sh --install   # builds, copies to ~/Applications, links ~/.local/bin/slashcommand if that folder exists
```

Necesitas la cadena de herramientas de Swift (Xcode o las Command Line Tools). Sin un certificado de firma, la compilación se firma ad hoc y macOS vuelve a pedir los permisos después de cada recompilación.

</details>

### Windows

Requiere Windows 11 en x64.

1. Descarga [**Slash-Command-Windows-x64.zip**](https://github.com/yohangwak/slash-command/releases/latest/download/Slash-Command-Windows-x64.zip).
2. Haz clic derecho, elige **Extraer todo…** y extráelo en una carpeta que vayas a conservar, por ejemplo `%LOCALAPPDATA%\Programs`.
3. Abre **Slash Command.exe** en la carpeta **Slash Command** extraída. Aparece un icono de tecla `/` en el área de notificación. Puede estar oculto bajo la flecha **^**.
4. Para que se abra al iniciar sesión, haz clic en el icono y elige **Abrir al iniciar sesión**.

La app de Windows aún no tiene firma de código, así que SmartScreen puede mostrar «Windows protegió tu PC» la primera vez. Elige **Más información** y luego **Ejecutar de todas formas**. Cada versión indica el SHA-256 del zip en `Slash-Command-Windows-x64.zip.sha256`.

No necesita permisos. La herramienta de línea de comandos `slashcommand.exe` está en la misma carpeta.

## Uso

| Teclas | Qué ocurre |
|---|---|
| `⌥⌘1` … `⌥⌘9` | Cambia el agente en primer plano al modelo y al effort de ese preajuste |
| `⌥⌘=` / `⌥⌘-` | Mantiene el modelo y sube o baja el effort un nivel |

El agente muestra el nuevo modelo en su propia pantalla. Un pequeño aviso en la parte inferior de la pantalla aparece cuando un cambio se rechaza, falla, espera tu respuesta o trae una advertencia; para verlo también después de cada cambio (lo que respondió el agente, por ejemplo `Opus 5.6 · high`), activa **Mostrar un aviso después de cada cambio** en Ajustes (en Windows, escribe `"successNotice": true` en el archivo que abre **Abrir archivo de preajustes** en el menú de la bandeja). Los atajos solo están activos mientras hay una terminal compatible en primer plano, así que las mismas teclas conservan su significado habitual en otras apps. Puedes cambiar las teclas modificadoras predeterminadas o hacer clic en cualquier insignia de atajo de preajuste o effort en Ajustes para grabar un atajo personalizado.

El icono de la barra de menús muestra el agente de la sesión en primer plano y lo que haría cada preajuste con él.

**En Windows** las teclas son **Shift+Alt+1 … 9**, **Shift+Alt+=** y **Shift+Alt+-**, y el menú del icono de la bandeja muestra lo mismo. En Windows Terminal, Shift+Alt+= y Shift+Alt+- también son sus teclas de «Duplicar panel»; mientras Windows Terminal está en primer plano, Slash Command las usa. Para dejárselas a Windows Terminal, pon `"effortKeys": false` u otros `modifiers` en el archivo de preajustes.

## Preajustes

Edita los preajustes en **Ajustes… → Preajustes**, o edita directamente `~/.config/slashcommand/presets.json`. En Windows el archivo es `%USERPROFILE%\.config\slashcommand\presets.json`; elige **Abrir archivo de preajustes** en el menú de la bandeja. Windows aún no tiene ventana de ajustes.

```json
{
  "version": 1,
  "slots": [
    { "claude": { "model": "opus",   "effort": "high" }, "codex": { "model": "gpt-6.3-astra", "effort": "high" } },
    { "claude": { "model": "sonnet", "effort": "high" }, "codex": { "model": "gpt-6.2-sol", "effort": "high" } },
    { "name": "Nocturno", "claude": { "model": "fable", "effort": "max" } }
  ]
}
```

El número de un preajuste es una intención. Cada preajuste tiene una entrada por agente, y un atajo usa la entrada del agente que está en primer plano. Un preajuste sin entrada para ese agente no hace nada allí. Consulta [Presets](docs/presets.md) para ver todas las claves.

## Línea de comandos

La app incluye una herramienta de línea de comandos con la misma lógica de cambio. Si instalaste con Homebrew, ya puedes llamarla como `slashcommand`. Si instalaste desde la imagen de disco, está dentro del paquete de la app, así que crea el enlace una vez:

```sh
sudo mkdir -p /usr/local/bin
sudo ln -sf "/Applications/Slash Command.app/Contents/MacOS/slashcommand-cli" /usr/local/bin/slashcommand
```

En Windows, `slashcommand.exe` está junto a `Slash Command.exe`. Añade esa carpeta a tu `PATH` para llamarlo como `slashcommand`.

Después:

```sh
slashcommand list              # the presets
slashcommand where             # the frontmost terminal and its agent
slashcommand doctor --screen   # check the target, screen reading and input box; sends nothing
slashcommand apply 2 --trace   # apply preset 2 and print the time per step
slashcommand run 2 claude      # open a new session with preset 2
```

## Qué es compatible

| Terminal | Notas |
|---|---|
| Ghostty | Necesita Accesibilidad y Automatización. tmux dentro de Ghostty requiere Ghostty 1.4 |
| Orca | Accesibilidad, para saber qué pestaña está en pantalla. Mantén visible la barra lateral |
| T3 Code | Solo interfaz de chat. Necesita Accesibilidad (sin pulsaciones de teclas). El panel de terminal integrado no es compatible |
| iTerm2 | Necesita Automatización, y Accesibilidad para comprobar Broadcast Input |
| WezTerm | Sin configuración |
| kitty | Activa primero el control remoto |
| tmux | Dentro de Orca, iTerm2, WezTerm, kitty y Ghostty 1.4 |

Terminal.app y la terminal de VS Code no son compatibles.

En Windows:

| Terminal | Notas |
|---|---|
| Windows Terminal | Sin configuración. No es compatible un panel abierto fuera de Windows Terminal y entregado a él (por ejemplo, un shell abierto desde el menú Inicio que Windows pasa a Windows Terminal) |
| Orca | Sin configuración. Solo Orca 1.4.254 y anteriores (en 1.4.255 y posteriores se rechaza en Windows porque Orca dejó de actualizar la fila de estado anterior) |
| WezTerm | Sin configuración. No son compatibles los paneles que ejecutan WSL, tmux o SSH. Grok, Antigravity y OpenCode solo cambian allí con `keepDefaults` desactivado |

En Windows no son compatibles las ventanas ejecutadas como administrador, WSL, tmux, Warp ni la terminal de VS Code. En Windows, OpenCode solo cambia con `keepDefaults` desactivado.

Slash Command maneja el selector de modelos de cada agente leyendo la pantalla, por lo que depende del texto que muestran esos selectores. Cuando un agente cambia ese texto, el cambio se detiene y no se envía nada más. `slashcommand doctor` te avisa cuando la versión que usas no se ha comprobado. Las versiones comprobadas hasta ahora figuran en [Agentes](docs/agents.md#versions).

## Privacidad

Slash Command no abre conexiones de red al iniciarse ni en segundo plano. Lee la pantalla de la terminal solo para decidir qué enviar. Su registro (`~/Library/Logs/SlashCommand/slashcommand.log` en macOS, `%LOCALAPPDATA%\SlashCommand\Logs\slashcommand.log` en Windows) anota las teclas que pulsaste, el resultado y los tiempos. Nunca anota lo que había en la pantalla. Informar de un problema… (en Ajustes o en el menú) abre en tu navegador un formulario de incidencia de GitHub con los números de versión ya rellenados (Slash Command, el sistema y tus agentes). GitHub recibe esos números en la dirección de la página al abrirla; la incidencia solo se publica cuando envías el formulario. Solo dos acciones usan la red cuando las pulsas: **Actualizar modelos de Antigravity** en Ajustes ejecuta `agy models` en tu Mac (con la sesión que ya tienes; no se envía ningún prompt) y **Buscar actualizaciones…** hace una única petición GET simple al punto público de última versión de GitHub (`api.github.com/repos/yohangwak/slash-command/releases/latest`) sin cookies ni datos de usuario, y solo abre la página de versiones si tú lo eliges.

## Documentación

Estos documentos solo están en inglés.

- [Presets](docs/presets.md): el archivo de preajustes y cómo abrir sesiones nuevas con `run`
- [Terminals](docs/terminals.md): configuración y límites de cada terminal, y tmux
- [Agents](docs/agents.md): cómo se cambia cada agente y qué pasa con sus valores predeterminados
- [How it works](docs/how-it-works.md): detección, el selector, diálogos de confirmación, tiempos
- [Safety and limits](docs/safety.md): las reglas que sigue la app antes de enviar una tecla
- [Development](docs/development.md): compilar, probar, añadir un idioma

## Idiomas

La app sigue el idioma de tu sistema. Está disponible en inglés, coreano, japonés, chino simplificado, español, francés, alemán, portugués y árabe. Todos los idiomas excepto el inglés y el coreano son traducciones automáticas, y se agradecen las correcciones.

## Contribuir

Se agradecen los informes de errores, las correcciones para nuevas versiones de los agentes y las correcciones de traducción. Consulta [CONTRIBUTING.md](CONTRIBUTING.md).

## Licencia

[MIT](LICENSE)

Slash Command es un proyecto independiente. No está afiliado a Anthropic, OpenAI, xAI, Google, OpenCode ni a los creadores de las terminales que admite. Sus nombres de producto se usan solo para describir la compatibilidad.
