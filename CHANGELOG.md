# Changelog

Notable changes to FloatingTodo. Versions match `VERSION` in `build.sh`.

## 2.1.1

- Fixed: a task shows its strikethrough as soon as you complete it, without switching tabs
- The Focus button still finds Floating Timer if its bundle ID was changed (it also looks for `FloatingTimer.app` by name)
- App icon
- `bash build.sh build` builds without opening the app; GitHub Actions builds every push

## 2.1

- Calendar: a week strip and the selected day as an hour timeline; click an empty hour to add a task at that time
- Focus sessions: start one on any task in Floating Timer; finished sessions are logged on the task (database version 3)
- New look: rounded type, an orange-to-pink accent, task cards with chips, a progress bar on Today, a rounded tab bar
- The note screen has Focus, complete and delete at the top, and chips for the date, list and focus time
- Focus time is included in the Markdown export

## 2.0

- Every task is a markdown note, with a live editor
- Dates, times and reminders, typed naturally when you add a task; notifications have Complete and Snooze buttons
- Today, Upcoming, Calendar, Inbox, Lists and #tags, and Done views
- Search, a global quick-add shortcut, daily backups, export to Markdown, Launch at Login
- Database version 2; tasks from 1.0 are kept

## 1.0

- A floating to-do list in the menu bar, stored in a local SQLite database
