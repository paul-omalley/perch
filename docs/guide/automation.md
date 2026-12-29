# Automation

[All docs](../README.md) · [Home](../../README.md)

You can drive Perch from the terminal, a Stream Deck, Raycast, Apple Shortcuts, Power Automate Desktop, links, or an AI assistant.

## Command line

On the Mac, **Settings > Automation** links `perch` into `~/.local/bin`. On Windows, use **Add to PATH**.

```bash
perch keep-awake on --minutes 30
perch focus-dim toggle
perch doctor
```

The [CLI guide](../cli.md) covers output, exit codes, and safety levels.

![The Automation page on Windows](../images/automation.png)

## Links

```
perch://keep-awake/on?minutes=30
```

Only harmless commands work from links unless you turn on **Let links run any command**. Leave it off, because web pages can open links.

## Integrations

| Guide | For |
|:--|:--|
| [Stream Deck](../../streamdeck/README.md) | Buttons and dials |
| [Raycast](../../raycast/perch/README.md) | Raycast and SuperCmd |
| [MCP](../mcp.md) | AI assistants |
| [Protocol](../perch-automation.md) | Building your own |

Native Apple Shortcuts actions only appear if the app is signed with an Apple team certificate. Otherwise use **Run Shell Script**.

## Security

The local server only listens on `127.0.0.1`, and every call except `/ping` needs a token. You can turn automation off completely in **Settings > Automation**.
