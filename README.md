# clawd-buddy

> 100% vibe-coded. ✨

A small Clawd that sits on your terminal, or any other window, and shows what your
Claude Code sessions are doing. Hover it for your usage limits and sessions.

<p align="center">
  <img src="screenshot.png" width="500" alt="Clawd standing on a terminal window with the popover open: usage limits, one session that needs input, 10 napping">
</p>

> Unofficial fan project, not affiliated with or endorsed by Anthropic. Claude and
> Clawd belong to Anthropic.

## Install

Needs macOS 14 or later and the Xcode command line tools (`xcode-select --install`).

    ./install.sh

This builds the app, puts it in `/Applications` and asks whether to start it at login.
You can change that later by right-clicking Clawd. Run it again after a `git pull` to
update, or `./uninstall.sh` to remove it.

### Usage limits and cost

These need one more step: Claude Code only passes them to a status line command. Add
this to `~/.claude/settings.json`. It takes the place of any status line you already
have, and prints nothing:

    "statusLine": {
      "type": "command",
      "command": "/Applications/ClawdBuddy.app/Contents/MacOS/clawd-buddy --capture"
    }

## What it does

| | State | Looks like |
| --- | --- | --- |
| <img src="sprites/sprite.png" width="48" alt=""> | Idle | Lantern off |
| <img src="sprites/sprite-busy.png" width="48" alt=""> | A session is working | Lantern lit |
| <img src="sprites/sprite-waiting.png" width="48" alt=""> | A session needs you | Shiny eyes and an orange `!` |
| <img src="sprites/sprite-asleep.png" width="48" alt=""> | Nothing for 10 minutes | Asleep |

- **Drag** it along the window's top edge.
- **Hover a session** for its model, context and cost. "Napping" sessions unfold on click.
- **Click a session** to bring its terminal to the front. In tmux it also switches to
  the session's pane; without tmux you pick the tab yourself.
- **Right-click > Sit on** to choose where it sits: any terminal (the default), any app,
  or one app of your choice.
- **Right-click** to reset the position, preview the `!` for 15 seconds, turn launch at
  login on or off, or quit.

It holds still if "Reduce motion" is on in System Settings.

## Good to know

- It needs about 37 points above the window. With less room, such as under a standard
  menu bar, it stands a little lower, in front of the window's title bar.
- "Any terminal" knows Ghostty, Terminal, iTerm2, WezTerm, kitty, Alacritty, Warp, Hyper,
  Tabby and Rio. For another one, pick it under "Sit on".
- It starts right of the notch, or at the middle of the screen without one, and steps
  aside for sketchybar items. AeroSpace and JankyBorders work too. None are required.
- It uses Hack Nerd Font if installed, else the system's monospaced font.

## Your own sprites

Put a `sprite.png` in `~/.clawd-buddy/` and restart. Optional `sprite-blink.png`,
`sprite-asleep.png`, `sprite-busy.png`, `sprite-busy-blink.png` and
`sprite-waiting.png` next to it are used for those states. To change the built-in
ones, edit `make_sprites.py`, run it and install again.

## Where the data comes from

Local files only; it makes no network requests.

- Sessions: `~/.claude/sessions/*.json`
- Model and context: the status line report, or else the end of the session's transcript
- Limits and cost: the status line report. The few fields it needs are saved to `~/.clawd-buddy/status/`

The session files are internal to Claude Code, so an update could change them.

## License

The code is under the [MIT License](LICENSE). That does not cover the Clawd character
or its artwork: `sprites/`, `icon.png`, Clawd in `screenshot.png`, and the pixel maps
in `make_sprites.py`.
