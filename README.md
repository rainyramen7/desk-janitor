<p align="center">
  <img src="Resources/AppIcon.png" width="128" alt="DeskJanitor app icon" />
</p>

<h1 align="center">DeskJanitor</h1>

<p align="center">
  A quiet, undoable macOS menu-bar janitor that organizes <code>~/Desktop</code> and <code>~/Downloads</code> using plain-English rules.
</p>

DeskJanitor runs entirely offline with **zero LLMs, zero network calls, and zero third-party dependencies**. Write readable rules, preview every change with **Dry Run**, and undo individual files or an entire run in one click.

## Features

- **Menu-bar utility** (`LSUIElement`, no Dock icon) that starts **Paused** on first launch so nothing moves until you're ready.
- **Deterministic plain-English rule engine** with a live parsed summary (or inline parse error) beneath every rule—no guessing on ambiguous input.
- **Dry Run preview** showing exact `source → destination` moves before anything touches disk.
- **One-click Undo & Undo Last Run** backed by an atomic history log (`history.json`, capped at the last 500 records).
- **Safety guards built in:**
  - Never overwrites an existing file—collisions get `-2`, `-3`, … suffixes on forward moves, and Undo refuses to overwrite if the original path is occupied.
  - Never permanently deletes files—destructive rules always use macOS Trash (`FileManager.trashItem`).
  - Skips hidden files, directories, partial downloads (`.download`, `.crdownload`, `.part`, `.tmp`), and files modified within the last 10 seconds.
  - Prevents infinite in-place `Rename` loops via a `com.deskjanitor.applied-rules` extended attribute (cleared automatically on Undo) and suppresses watcher re-runs right after Undo.
- **Real macOS Trash undo** with Full Disk Access detection and a **Reveal in Trash** fallback if FDA isn't granted.
- **Portable config:** all rules and settings live in a single JSON file you can copy between Macs.

## Starter Rules

DeskJanitor ships with three editable starter rules (evaluated top-to-bottom; first match wins):

1. `Move screenshots older than 1 day to ~/Pictures/Screenshots/{YYYY-MM}`
2. `Move PDFs older than 3 days to ~/Documents/PDFs/{YYYY-MM}`
3. `Move installers older than 7 days to Trash`

## Rule Grammar

Rules are case-insensitive and follow the pattern **`<Action> <Target> [Filters] [to <Destination/Pattern>]`**:

| Part | Supported syntax |
| --- | --- |
| **Actions** | `Move … to <folder>`, `Archive … to <folder>`, `Move … to Trash`, `Trash …`, `Rename … to <pattern>`, `Move … to <folder> and rename to <pattern>` |
| **Targets** | `screenshots`, `PDFs`, `installers` (`.dmg`, `.pkg`), `images` (`.png`, `.jpg`, `.jpeg`, `.webp`, `.heic`, `.gif`, `.tiff`), `archives` (`.zip`, `.tar`, `.gz`, `.tgz`, `.7z`, `.rar`), `videos` (`.mov`, `.mp4`, `.mkv`), `files`, or explicit extensions (e.g. `.log`, `.csv, .tsv`) |
| **Filters** | `in Desktop` / `in Downloads` / `in "<folder>"`, `older than <N> <minutes\|hours\|days\|weeks>`, `named "<glob>"` (`*`, `?`), `containing "<text>"` |
| **Tokens** | `{YYYY}`, `{MM}`, `{DD}`, `{YYYY-MM}`, `{YYYY-MM-DD}` (file creation date), `{name}` (filename without extension), `{ext}` (extension), leading `~/` (for move destinations) |

### More Examples

```text
Archive archives older than 2 weeks to ~/Downloads/Archive/{YYYY}
Trash .log files in Downloads older than 12 hours
Rename screenshots in Desktop containing "zoom" to {YYYY-MM-DD}_{name}.{ext}
Move PDFs named "*invoice*" to ~/Documents/Finance/{YYYY} and rename to {YYYY-MM-DD}_{name}.{ext}
```

## How It Works

1. **Parse (`RuleParser`)** compiles each rule locally into a typed `RuleSpec` (invalid rules show an inline error and are skipped).
2. **Watch (`FolderWatcher`)** monitors top-level files in each watched folder using `DispatchSource` (`O_EVTONLY`) with a 2-second debounce, plus a periodic sweep timer (5 / 15 / 30 / 60 minutes) so age-based rules trigger reliably.
3. **Match (`FileMatcher`)** applies safety guards, detects macOS screenshots via `com.apple.metadata:kMDItemIsScreenCapture` or default screenshot filename prefixes (`Screenshot …` / `Screen Shot …`), checks conditions (age uses modification date), and expands tokens.
4. **Execute & Undo (`JanitorEngine`)** creates missing destination directories, resolves naming conflicts, moves or trashes files, records the exact before/after paths atomically, and tracks applied rule IDs in file xattrs.

## Requirements

- macOS 14.0+ (Sonoma or later)
- Swift 6.0+ (Command Line Tools is sufficient—**full Xcode is not required**)

## Build & Install

```bash
git clone https://github.com/rainyramen7/desk-janitor.git
cd desk-janitor
./scripts/build-app.sh
cp -R build/DeskJanitor.app /Applications/
open /Applications/DeskJanitor.app
```

`scripts/build-app.sh` builds a release binary with SwiftPM, bundles `Resources/AppIcon.icns` and `Info.plist` into `build/DeskJanitor.app`, and ad-hoc signs the app bundle.

### First Launch & Permissions

- Click the tray icon in the menu bar and run **Dry Run** to preview your rules before clicking **Resume**.
- macOS will prompt once for access to `~/Desktop` and `~/Downloads`.
- **Full Disk Access (optional):** moving files *to* Trash works out of the box, but one-click Undo *out of* `~/.Trash` requires Full Disk Access (**System Settings → Privacy & Security → Full Disk Access**). Without it, DeskJanitor offers a **Reveal in Trash** fallback button.
- To launch at login, add **DeskJanitor** under **System Settings → General → Login Items**.

## Configuration & Data

| File | Purpose |
| --- | --- |
| `~/Library/Application Support/DeskJanitor/config.json` | Watched folders, rules, paused state, and sweep interval (copy this between Macs to share rules) |
| `~/Library/Application Support/DeskJanitor/history.json` | Persistent Undo log (last 500 records) |

Use **Reveal Config in Finder** inside **Rules & Settings…** to jump straight to `config.json`.

## Development & Tests

```bash
swift test
```

The project is split into two SwiftPM targets:

- `DeskJanitorCore` — pure-Swift library containing models, `PersistenceStore`, `RuleParser`, `ExtendedAttributes`, `ConflictResolver`, `FileMatcher`, `JanitorEngine`, and `FolderWatcher` (covered by unit tests in `Tests/DeskJanitorCoreTests/`).
- `DeskJanitorApp` — thin SwiftUI menu-bar UI (`MenuBarExtra`, Rules & Settings window, and permission helpers).

See [docs/superpowers/specs/2026-12-24-desk-janitor-design.md](docs/superpowers/specs/2026-12-24-desk-janitor-design.md) for the full design document.
