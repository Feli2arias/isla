# Isla

**Un notch para quien trabaja con agentes de IA.** Isla convierte el notch de la MacBook en una vista en vivo de tus sesiones de Claude Code y Codex: quién está trabajando, qué está haciendo ahora y el momento en que alguno te necesita. Además, música con letra sincronizada, fondo animado y pantalla bloqueada que combinan. Nativa y gratis.

[English](README.md)

![Isla abierta](docs/images/es/open.png)

<p align="center"><img src="docs/images/mascots.gif" width="340" alt="Chispa y Bit, las mascotas de Isla"></p>

## Para gente con agentes

- **Quién trabaja.** Al lado del notch camina una mascota mientras un agente trabaja: **Chispa** para Claude Code, **Bit** para Codex.
- **"Te necesita".** Cuando un agente frena para pedir permiso o hacerte una pregunta, el notch se pone amarillo y la mascota te hace señas. Se acabó volver y descubrir que estuvo esperando 20 minutos.
- **Qué está haciendo.** Cada sesión muestra su paso actual: *Editando AppState.swift*, *Corriendo npm test*, *Buscando en la web*…
- **Ir directo.** Tocás una sesión (o el aviso) e Isla trae su ventana al frente: Terminal, Ghostty, iTerm, VS Code, Cursor, T3 Code…
- **Avisos al celular.** Opcional, con [ntfy](https://ntfy.sh) (gratis, sin cuenta) cuando un agente termina o te necesita; por defecto solo si no estás en la Mac.
- **No se duerme mientras trabajan.** Con agentes corriendo la Mac no entra en reposo. El modo tapa cerrada la deja trabajando con la tapa baja (pide tu clave cada vez y se apaga solo con batería baja).
- **Uso del plan.** Límites de 5 h y semanales de Claude y Codex, con aviso al 80 % y 95 % y cuando se renuevan.

## Y se ve lindo

- **Música** de cualquier app, con controles y **letra sincronizada**; tocá la portada para verla en grande.
- **Temas** que pintan todo a la vez (el tema Música toma los colores de la portada).
- **Liquid Glass de verdad** (`NSGlassEffectView`) en el notch abierto y los ajustes.
- **Fondo animado**: un degradado lento en todas las pantallas, que se pausa cuando no se ve o en bajo consumo.
- **Pantalla bloqueada**: los mismos colores, reloj y un mini reproductor; tocá la portada para la letra en grande.
- **Estante**: soltá archivos en el notch y sacalos después o mandalos por AirDrop.
- Batería de la Mac y los AirPods, bloqueo automático cuando te alejás con el iPhone o el Watch, y bordes de color en la ventana activa.

| | |
|---|---|
| ![Te necesita](docs/images/es/needs-you.png) | ![Agente terminó](docs/images/es/finished.png) |
| ![Letra](docs/images/es/lyrics.png) | ![Pantalla bloqueada](docs/images/es/lock.png) |

## Instalar

**Requisitos:** macOS 26 (Tahoe) en una Mac con notch. Sin notch, Isla igual aparece arriba de la pantalla.

1. Bajá `Isla-vX.Y.Z.zip` de [Releases](../../releases/latest) y descomprimilo.
2. Mové **Isla.app** a Aplicaciones.
3. La primera vez, **clic derecho → Abrir** (Isla es gratis y no está notarizada: eso requiere la cuenta paga de desarrollador de Apple). Si macOS igual no la deja abrir:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Isla.app
   ```

Desde ahí se abre sola con la Mac (se puede apagar en Ajustes).

### Compilar

```bash
brew install xcodegen
./scripts/install.sh   # compila en Release, instala en /Applications y la abre
```

Tests de la lógica: `swift test --package-path Packages/IslaCore`.

## Privacidad

Isla lee las transcripciones **locales** de tus agentes (`~/.claude`, `~/.codex`) para saber qué hacen. Nada de tu código ni de tus prompts sale de la Mac. Las únicas consultas a internet son:

| Qué | Adónde | Qué se envía |
|---|---|---|
| Letras | [lrclib.net](https://lrclib.net) | tema, artista y álbum |
| Uso de Claude | `api.anthropic.com` | tu sesión de Claude Code (del Llavero), igual que Claude Code |
| Uso de Codex | el `codex` de tu Mac | nada más |
| Avisos al celular (apagados por defecto) | [ntfy.sh](https://ntfy.sh) | "Claude terminó", y el nombre del proyecto solo si lo activás |

`Isla --diagnose` muestra lo que Isla ve, con los nombres ocultos salvo que agregues `--verbose`.

## Para saber

- **APIs privadas.** La capa de la pantalla bloqueada y un ajuste del vidrio usan APIs no documentadas de macOS. Se verifican al abrir y se apagan solas si Apple las cambia; también podés apagar la pantalla bloqueada en Ajustes. Por eso Isla no puede estar en la App Store.
- **La detección de agentes** lee las transcripciones de Claude Code y Codex. "Te necesita" es una estimación para los pedidos de permiso (las transcripciones no los registran), calibrada para no dar falsas alarmas.
- Isla no tiene relación con Anthropic ni OpenAI. Claude y Codex son marcas de sus dueños; Chispa y Bit son personajes propios de Isla.

## Licencia

[MIT](LICENSE)
