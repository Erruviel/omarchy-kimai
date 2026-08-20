# OmiKimai

[Kimai](https://www.kimai.org) time tracking on the [Omarchy](https://omarchy.org) bar.

A stopwatch glyph in the status bar with the elapsed time of the running
timesheet, and a panel one click away:

- **Start a timer** — pick a project and an activity (filtered to that
  project plus global activities), add an optional description, hit Start.
- **Manual times** — switch the form to pick a date from an inline calendar
  and type begin and end times: begin only starts a timer from that moment, begin + end
  books a finished entry (forgot to start the timer? fix it here).
- **Stop** — from the hero button, or right-click the bar icon to start/stop
  without opening the panel.
- **Recent** — the last distinct project/activity/description combinations,
  each restartable with one click (`PATCH /timesheets/{id}/restart`).
- **Today** — total tracked time for the day, live while a timer runs.
- **Idle reminder** (optional) — a desktop notification when nothing has
  been tracked for N minutes.
- Bar icon badge and a clear message in the panel when Kimai is unreachable
  or the token is rejected.

Everything talks to the Kimai REST API (Kimai 2, Bearer token) through
`bin/kimai-panel` — bash, `curl`, `jq`. Nothing runs privileged.

## Install

```bash
omarchy plugin add https://github.com/Erruviel/omarchy-kimai.git --enable
```

Then create the credentials file — it is deliberately *not* in `shell.json`:

```bash
cp ~/.config/omarchy/plugins/erruviel.kimai/config/kimai.conf.example ~/.config/omarchy/kimai.conf
chmod 600 ~/.config/omarchy/kimai.conf
# edit URL= and TOKEN= (Kimai → profile → API Access)
```

The widget picks the file up on its next refresh.

## Settings

Per-widget settings live in `~/.config/omarchy/shell.json` under the
`erruviel.kimai` bar entry:

| key          | default | meaning                                              |
|--------------|---------|------------------------------------------------------|
| `showTimer`  | `On`    | Show elapsed time next to the bar icon               |
| `interval`   | `60`    | Background refresh interval in seconds (min 15)      |
| `remindIdle` | `0`     | Notify when no timer ran for N minutes (0 = off)     |

## Keys and clicks

- Left click: open/close the panel · Right click: start/stop · Middle: refresh
- In the panel: `o` opens Kimai in the browser, `r` refreshes, `Esc` closes

## CLI

`bin/kimai-panel` is usable on its own:

```bash
kimai-panel                 # JSON status (active entry, projects, today)
kimai-panel start 9 15 "Fixing the website"
kimai-panel start 9 15 "Yesterday's meeting" "2026-08-19 14:00" "2026-08-19 15:30"
kimai-panel stop
kimai-panel restart 495
kimai-panel open
```

## Requirements

- Kimai 2.x with API access enabled for your user
- `curl`, `jq` (both ship with Omarchy)

## License

MIT
