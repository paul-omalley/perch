# Reversible Scenes

Scenes let you bundle presenting tools, audio device choices, microphone mute state, and an optional Workspace into a single reversible switch. Turning a scene on records the live state of every setting that scene manages; exiting the scene restores those settings cleanly.

## What a scene can control

Each presenting tool uses a tri-state setting (`Leave as is`, `On`, or `Off`):

- Keep Awake (with optional duration in minutes, or the default duration)
- Hide Desktop
- Focus Dim
- Mirror
- Cursor ring
- Keystrokes
- Cursor Wrap
- Auto Hide Cursor
- Find my pointer
- Teleprompter

A scene can also control:

- Audio output device (stored by device name so scenes work across Mac and PC)
- Audio input device (stored by device name)
- Microphone mute (`Leave as is`, `Mute`, or `Unmute`)
- An optional Workspace to launch and arrange windows

Apps opened by a Workspace are never closed when you exit a scene.

## Starter presets

The Scenes page includes three starter presets you can add with one click and customise:

- **Live Demo**: Keep Awake (2 hours), Hide Desktop, Cursor ring, Keystrokes, Auto Hide Cursor off
- **Recording**: Keep Awake (2 hours), Hide Desktop, Mirror, Teleprompter, unmute microphone
- **Focus**: Keep Awake (90 minutes), Focus Dim, Auto Hide Cursor

## Switching and restoring

- If you switch directly from Scene A to Scene B, Perch keeps the original baseline captured before Scene A started. Any setting that Scene A changed but Scene B leaves as is is restored immediately, and exiting Scene B restores the remaining baseline settings.
- Perch only changes tools whose current state differs from what the scene requests.
- Audio devices are matched by UID first, then exact name (case-insensitive), then unique substring. If a saved audio device is disconnected, Perch shows a warning and continues applying the rest of the scene.
- Exiting a scene by hand keeps it off while its trigger apps stay open, however it was turned on.
- A microphone the scene muted or unmuted goes back to how it was, even when the scene had switched to it, or the default was changed by hand since.
- Keep Awake goes back to the session that was running (until turned off, until a time, while an app is open, or a schedule).
- Exiting Perch automatically restores any active scene.
- No scene starts automatically on launch unless you turn on app auto-triggers for that scene.

## Opt-in app auto-triggers

Each scene has **Activate automatically for apps** turned off by default. When enabled and given one or more comma-separated app names (for example, `Zoom, Teams, OBS`):

- Perch checks running apps every 3 seconds and activates the first matching scene when no scene is active.
- Auto-triggers never override a scene you started manually.
- If you exit an auto-started scene by hand, Perch suppresses re-activating that scene until its trigger apps close.
- When all trigger apps for an auto-started scene close, Perch exits the scene and restores your previous settings.

## Where Scenes appear

- **Presenting > Scenes**: Create, edit, duplicate, reorder, activate, exit, and delete scenes (deletion offers Undo).
- **Menu bar / tray panel**: Open **Scenes** right above **Workspaces** to toggle any saved scene or choose **Exit <name> & restore**.
- **Home quick actions**: Add any scene as a quick action tile on Home (`scene:<id>`).
- **Search**: Find the Scenes page, toggle any saved scene, or jump directly to a scene card.
- **Sync & Backup**: Stored under `global/scenes` in `config.json`. Unknown fields added by newer versions survive saves and sync.

## Automation and CLI

Scenes add three commands to the automation API and `perch` CLI:

```sh
perch scene on --name "Live Demo"
perch scene toggle --name "Live Demo"
perch scene off
```

You can also pass `--id <scene-id>` or a positional name (`perch scene on Live Demo`). `scene.on` and `scene.toggle` are guarded commands; `scene.off` is safe. Automation state snapshots include an optional `scene` object (`active`, `id`, `name`, `activatedBy`) whenever a scene is active or queried.
