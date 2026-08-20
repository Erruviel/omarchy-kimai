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
- **Entries** — the last dozen timesheets, each with **restart** (one click,
  `PATCH /timesheets/{id}/restart`), **edit** (project, activity, date,
  begin/end, description — the form at the top switches to "Edit entry") and
  **delete** (behind a confirm dialog).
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

Then open the panel: with no credentials it shows the **Connection** form —
enter your Kimai address and an API token (Kimai → profile → API Access),
hit **Test**, then **Save**. The gear button in the panel header brings the
form back any time (e.g. to rotate the token or point at another server).

Credentials are written to `~/.config/omarchy/kimai.conf` (chmod 600) —
deliberately *not* into `shell.json`. You can also create that file by hand
from `config/kimai.conf.example`.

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
kimai-panel update 495 9 15 "New description" "2026-08-19 08:00" "2026-08-19 10:30"
kimai-panel delete 495
kimai-panel open
kimai-panel config                                   # current URL (token never echoed)
kimai-panel config test https://kimai.example.com <token>
kimai-panel config set  https://kimai.example.com <token>
```

## Requirements

- Kimai 2.x with API access enabled for your user
- `curl`, `jq` (both ship with Omarchy)

## License

MIT
