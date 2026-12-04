<div align="center">

<img src="docs/images/icon.png" width="128" alt="Ícono de Isla">

# Isla

**Tus agentes de IA, viviendo en el notch de tu MacBook.**

Mirá quién está trabajando, enterate al toque cuando alguno te necesita y volvé a él con un clic.<br>
Gratis, open source, y todo queda en tu Mac.

[![Release](https://img.shields.io/github/v/release/Feli2arias/isla?style=flat-square&color=ff7a59)](https://github.com/Feli2arias/isla/releases/latest)
[![Descargas](https://img.shields.io/github/downloads/Feli2arias/isla/total?style=flat-square&color=7c6cff)](https://github.com/Feli2arias/isla/releases)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-111?style=flat-square&logo=apple)](#instalar)
[![Licencia: MIT](https://img.shields.io/badge/licencia-MIT-5ed6a8?style=flat-square)](LICENSE)

```bash
brew tap feli2arias/tap && brew trust feli2arias/tap && brew install --cask feli2arias/tap/isla
```

<img src="docs/images/es/demo.gif" width="760" alt="Isla en el notch: agentes trabajando, uno te necesita y después termina">

<sub>Funciona con Claude Code · Codex · Gemini CLI · OpenCode · Cursor CLI · Aider · Amp · Copilot CLI · Goose · Crush · Qwen Code · Droid</sub>

[English](README.md) · [Español](README.es.md)

</div>

## Por qué

- Tenés Claude Code en una pestaña, Codex en otra y Gemini en una tercera. Uno está esperando un permiso hace 20 minutos.
- Fijarte "¿ya terminó?" es cambiar de ventana y perder la concentración.
- Tu notch no hace nada.

Isla convierte el notch en una vista en vivo de todos los agentes de tu Mac. Una mascota pixelada camina al lado mientras trabajan, te hace señas cuando uno te necesita y festeja cuando terminan.

## Las mascotas

<p align="center"><img src="docs/images/es/mascots.png" width="720" alt="Chispa, Bit y Mochi en todos sus estados: trabajando, te necesita, terminó y durmiendo"></p>

**Chispa** acompaña a Claude Code, **Bit** a Codex y **Mochi** a todos los demás agentes. Cada una tiene cuatro estados: trabajando, te necesita, terminó y durmiendo.

## Qué hace

| | |
|---|---|
| ![Te necesita](docs/images/es/needs-you.png) | ![Terminó](docs/images/es/finished.png) |
| **Te necesita.** Cuando un agente frena para pedir permiso o hacerte una pregunta, el notch se pone amarillo y la mascota te hace señas. | **Terminó.** Un aviso cuando un turno termina, con el nombre del proyecto. |
| ![Agentes](docs/images/es/open.png) | ![Letra](docs/images/es/lyrics.png) |
| **Qué está haciendo cada uno.** *Editando AuthView.swift*, *Corriendo npm test*, *Buscando en la web*… Tocá una sesión y trae su ventana al frente. | **Música con letra sincronizada**, de cualquier app. Tocá la portada para verla en grande. |

Y además:

- **Avisos al celular** con [ntfy](https://ntfy.sh) (gratis, sin cuenta) cuando un agente termina o te necesita; por defecto solo si no estás en la Mac.
- **No se duerme mientras trabajan.** Sin reposo con agentes corriendo, y un modo opcional con la tapa cerrada.
- **Uso del plan** de Claude y Codex (5 h y semanal), con aviso al 80 % y 95 % y cuando se renuevan.
- **Liquid Glass de verdad**, fondo animado y **pantalla bloqueada** a juego con mini reproductor.
- **Estante** para archivos, batería de la Mac y los AirPods, y bloqueo automático cuando te alejás con el iPhone.

## Agentes compatibles

| Agente | Trabajando / libre | Paso actual | Te necesita | Uso del plan |
|---|:---:|:---:|:---:|:---:|
| Claude Code | ✓ | ✓ | ✓ | ✓ |
| Codex | ✓ | ✓ | ✓ | ✓ |
| Gemini CLI, OpenCode, Cursor CLI, Aider, Amp, Copilot CLI, Goose, Crush, Qwen Code, Droid | ✓ | | | |

Claude Code y Codex dejan transcripciones locales, así que Isla sabe exactamente qué hacen. A los demás los sigue por su uso de CPU. ¿Falta el tuyo? [Pedilo acá](https://github.com/Feli2arias/isla/issues/new?title=Agent%20request%3A%20).

## Instalar

**Requisitos:** macOS 26 (Tahoe). El notch suma pero no es obligatorio: sin notch, Isla aparece arriba de la pantalla.

**Homebrew** (recomendado, abre sin el aviso de seguridad):

```bash
brew tap feli2arias/tap
brew trust feli2arias/tap
brew install --cask feli2arias/tap/isla
```

`brew trust` solo hace falta desde Homebrew 7, que pide confirmar los taps de terceros.

**O bajá** `Isla-vX.Y.Z.zip` de [Releases](https://github.com/Feli2arias/isla/releases/latest), descomprimilo y mové **Isla.app** a Aplicaciones.

> [!IMPORTANT]
> Isla es gratis y no está notarizada (eso requiere la cuenta paga de desarrollador de Apple). Si bajaste el zip, la primera vez macOS la va a bloquear: abrí **Ajustes del Sistema → Privacidad y seguridad** y tocá **Abrir igual**, o corré:
> ```bash
> xattr -dr com.apple.quarantine /Applications/Isla.app
> ```

Isla habla español e inglés (Ajustes › General) y desde ahí se abre sola con la Mac.

## Privacidad

Isla lee los archivos **locales** de tus agentes y la lista de procesos. Sin cuenta, sin analíticas, y nada de tu código ni tus prompts sale de la Mac. Las únicas consultas a internet son:

| Qué | Adónde | Qué se envía |
|---|---|---|
| Letras | [lrclib.net](https://lrclib.net) | tema, artista y álbum |
| Uso de Claude | `api.anthropic.com` | tu sesión de Claude Code (del Llavero), igual que Claude Code |
| Uso de Codex | el `codex` de tu Mac | nada más |
| Avisos al celular (apagados por defecto) | [ntfy.sh](https://ntfy.sh) | "Claude terminó", y el nombre del proyecto solo si lo activás |

`Isla --diagnose` muestra lo que Isla ve, con los nombres ocultos salvo que agregues `--verbose`.

## Preguntas

**¿Pone lenta la Mac?** Mira la lista de procesos cada 2 a 5 segundos y lee solo el final de las transcripciones. El fondo se pausa cuando no se ve o en bajo consumo.

**¿Cómo sabe que un agente me necesita?** El registro de sesiones de Claude Code lo dice directamente. En Codex, Isla detecta una herramienta esperando sin actividad de CPU. Está calibrado para no dar falsas alarmas.

**¿Por qué solo macOS 26?** Liquid Glass y algunas APIs nuevas de SwiftUI.

**¿Está en la App Store?** No. La capa de la pantalla bloqueada y un ajuste del vidrio usan APIs no documentadas de macOS. Se verifican al abrir y se apagan solas si Apple las cambia.

## Compilar

```bash
brew install xcodegen
./scripts/install.sh   # compila en Release, instala en /Applications y la abre
swift test --package-path Packages/IslaCore
```

Para sumar un agente, arrancá por `Packages/IslaCore/Sources/IslaCore/AgentClassifier.swift`. Los aportes son bienvenidos; para algo grande, abrí un issue primero.

## Créditos

Música con [mediaremote-adapter](https://github.com/ejbills/mediaremote-adapter) (BSD-3). Inspirada en Boring Notch, Alcove, Atoll y CodexBar.

Isla no tiene relación con Anthropic, OpenAI, Google ni los creadores de ningún agente. Los nombres de productos son marcas de sus dueños; Chispa, Bit y Mochi son personajes propios de Isla.

## Licencia

[MIT](LICENSE)
