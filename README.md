<p align="center">
  <img src="AppIcon.png" width="128" height="128" alt="FloatingTodo app icon">
</p>

<h1 align="center">FloatingTodo</h1>

<p align="center">
  A to-do list that floats above your windows and lives in the macOS menu bar.<br>
  Every task is a markdown note, with dates, reminders, a week calendar and focus sessions.
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-111111?logo=apple">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-F05138?logo=swift&logoColor=white">
  <img alt="SQLite" src="https://img.shields.io/badge/storage-SQLite-003B57?logo=sqlite&logoColor=white">
  <img alt="MIT license" src="https://img.shields.io/badge/license-MIT-2ea44f">
</p>

<!-- Screenshot: save one as docs/screenshot.png and replace this comment with
<p align="center"><img src="docs/screenshot.png" width="380" alt="FloatingTodo"></p>
-->

## Features

- **Floating panel**: stays above your windows on every Space, hides to the menu bar
- **Markdown notes**: every task is a note, styled as you type (checklists, links, code, headings)
- **Natural dates**: type `Call Sam fri 3pm` and the task is scheduled with a reminder
- **Views**: Today (with overdue), Upcoming, a week and day **calendar**, Inbox, Lists, #tags, and a Done log
- **Reminders** with Complete and Snooze buttons in the notification
- **Focus sessions**: start a Pomodoro on a task in [Floating Timer](#focus-with-floating-timer); finished sessions are logged on the task
- **Quick add from any app** with a global shortcut (⌃⌥Space)
- **Search** across titles, notes and tags
- **Local data**: one SQLite file, daily backups, export to Markdown
- **No dependencies**: Swift, SwiftUI and AppKit, built by one script without an Xcode project

## Install

Needs macOS 14 Sonoma or later and Apple's command line tools (`xcode-select --install`).
Clone or download this repository, then in its folder:

```sh
bash build.sh install
```

| Command | What it does |
| --- | --- |
| `bash build.sh` | Builds for this Mac and opens it (quits a running copy first) |
| `bash build.sh install` | Builds for Apple silicon and Intel, copies to `/Applications` and opens it |
| `bash build.sh build` | Builds for Apple silicon and Intel and stops there (what CI runs) |

Use the `/Applications` copy if you turn on **Launch at Login** in the menu bar menu.

## Using it

### Views

| Tab | Shows |
| --- | --- |
| Today | Overdue tasks, today's tasks and what you finished today, with a progress bar |
| Upcoming | Everything scheduled after today, grouped by day |
| Calendar | A week strip (dots on busy days) and the selected day as an hour timeline. Click an empty hour to add a task at that time |
| Inbox | Tasks with no date and no list |
| Lists | Your lists and #tags; click one to see its tasks |
| Done | Finished tasks, by the day you finished them |

### Adding tasks

Type in the field at the top and press Return. Dates and times are read from the text, and the line under the field shows what was understood before you add the task:

- `Call Sam tomorrow 3pm`: tomorrow at 3:00 PM, with a reminder
- `Pay rent fri`: Friday, no time and no reminder
- `Draft the plan #work`: tagged #work

Without a date, a task goes where you are: Today, the selected calendar day (at the hour you clicked, if any), the open list, or the Inbox.

**⌃⌥Space** opens the panel ready to add a task from any app. If it clashes with another shortcut (macOS uses it to switch input sources when you have several), pick ⌃⌥N or ⌃⌥T under **Quick Add Shortcut** in the menu bar menu.

### Notes

Click a task to open its note. The first line is the title. Markdown is styled as you type, and its symbols are hidden except on the line you're editing. Above the note: **Focus**, complete and delete, then chips for the date and reminder, the list, and the focus time so far.

| Keys | Action |
| --- | --- |
| ⌘B, ⌘I, ⌘E, ⇧⌘X | Bold, italic, code, strikethrough |
| ⌘K | Link (⌘-click a link to open it) |
| ⇧⌘L | Make the line a checklist item; click a checkbox to tick it |
| Return, Tab, ⇧Tab | Continue a list, indent, outdent |
| ⌘F | Find in the note |
| Esc | Back to the list |

### Everywhere

| Keys | Action |
| --- | --- |
| ⌘1 to ⌘6 | Switch tabs |
| ⌘N | New task |
| ⌘F | Search titles, notes and #tags |
| ⌘W, or the red or yellow button | Hide the panel |
| Right-click a task | Focus, complete, schedule, move to a list, delete (a delete can be undone for a few seconds) |
| Click the menu bar icon | Show or hide the panel; the number is how many tasks are due today |
| Right-click the menu bar icon | Quick Add Shortcut, export, backups, Launch at Login, Quit |

Drag the panel by its top strip and resize it from any edge.

### Reminders

Tasks with a time get a macOS notification with **Complete** and **Snooze 10 Minutes** buttons. Allow notifications when macOS asks, or later in System Settings → Notifications → FloatingTodo.

### Focus with Floating Timer

Floating Timer is a separate app: a floating Pomodoro timer, in its own repository. With it installed:

- Hover a task and click ⏱, click **Focus** in its note, or right-click it → **Focus in Floating Timer**
- Floating Timer names a timer after the task and starts a focus session; it's opened for you if it isn't running
- Each finished focus session is logged on the task, and its ⏱ chip shows the total focus time

The two apps talk through macOS distributed notifications (see `TimerLink.swift`). FloatingTodo finds Floating Timer by its bundle ID, or by the name `FloatingTimer.app` in `/Applications` or `~/Applications`.

## Your data

- Database: `~/Library/Application Support/FloatingTodo/todos.sqlite`
- Backups: a copy every day in `Backups/` next to it (the newest 14 are kept), plus **Back Up Now** in the menu
- Restore: quit the app, delete `todos.sqlite`, `todos.sqlite-wal` and `todos.sqlite-shm`, copy a backup in as `todos.sqlite`, and open the app
- **Export to Markdown…** in the menu writes every task and note to one `.md` file

Tables: `todos` (title, notes, done, dates, reminder, list), `lists`, `todo_tags`, `focus_sessions` (one row per finished focus session). To look inside from Terminal:

```sh
sqlite3 ~/Library/Application\ Support/FloatingTodo/todos.sqlite \
  "SELECT id, title, datetime(due_at, 'unixepoch', 'localtime') FROM todos WHERE done = 0;"
```

Nothing leaves your Mac: there is no account, sync or network access.

## How it's built

A menu-bar-only app (`LSUIElement`). The window is a non-activating `NSPanel` that hosts SwiftUI views, so it floats without taking focus from the app you're working in. `swiftc` compiles every `.swift` file in the folder, and SQLite is the copy that ships with macOS.

| File | What's in it |
| --- | --- |
| `FloatingTodo.swift` | Entry point, menu bar item and menu, reminders, backups |
| `Panel.swift` | The floating panel, keyboard shortcuts, the global hotkey, dialogs |
| `Views.swift` | Header, quick add, search, task cards, lists and tags, tab bar |
| `Calendar.swift` | Week strip and day timeline |
| `EditorScreen.swift` | A task's note screen and the schedule popover |
| `MarkdownEditor.swift` | The live markdown editor (TextKit 1; hides syntax away from the cursor) |
| `Theme.swift` | Colors, chips, buttons and the progress bar |
| `Store.swift` | App state: the queries behind each view, saving, backups, export |
| `Database.swift` | SQLite wrapper and schema migrations |
| `Model.swift` | Task and list types, date helpers, quick-add date parsing, tags |
| `Reminders.swift` | Notifications with Complete and Snooze actions |
| `TimerLink.swift` | The link to Floating Timer |
| `build.sh` | Compiles the app, writes `Info.plist`, adds the icon, signs ad hoc |

Schema changes go in `migrate()` in `Database.swift`, one `if version < N` step each (tracked with `PRAGMA user_version`). Version 2 added notes, dates, lists and tags; version 3 added focus sessions.

## Contributing

Issues and pull requests are welcome. Build with `bash build.sh` before you open a pull request; GitHub Actions builds every push and pull request for Apple silicon and Intel. Release notes are in [CHANGELOG.md](CHANGELOG.md).

## License

MIT. See [LICENSE](LICENSE).
