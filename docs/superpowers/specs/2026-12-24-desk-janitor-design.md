# DeskJanitor — Design Document

**Date:** 2026-12-24
**Status:** Draft (pending user approval)
**Location:** `/Users/ganesh/.gemini/antigravity/scratch/desk-janitor`

---

## 1. Intent & Why

Built for personal daily use across two Macs (a personal laptop and a work laptop). The core daily annoyance is clutter accumulating in `~/Desktop` and `~/Downloads`—especially screenshots, which pile up quickly during work and personal tasks—alongside PDFs and installer packages (`.dmg`, `.pkg`).

Existing automation tools either require complex rule builders or feel risky because moving/deleting files automatically can lose track of something important. **DeskJanitor** solves this by staying lean, letting you write rules in plain English with a live parsed preview and Dry Run, and logging every action with a one-click Undo so nothing ever feels risky.

---

## 2. Goals, Non-Goals, and Anti-Goals

### Goals
- **Quiet menu-bar utility:** Lives in the macOS menu bar (`LSUIElement = true`, no Dock icon), quietly watching `~/Desktop` and `~/Downloads` (plus any user-added folders).
- **Plain-English metadata rules (Option 1 — lean v1):** Parse readable English rules based on file kind, folder, age, and filename patterns, showing a live parsed summary under each rule so there is zero ambiguity.
- **Zero-risk workflow:** Provide a **Dry Run** preview before running and a persistent **Undo Log** with one-click per-item Undo and "Undo Last Run" batch undo.
- **Work-laptop safe & portable:** 100% offline, zero network calls, zero telemetry. Human-readable JSON config (`config.json`) that can be easily copied between personal and work Macs.
- **Future-ready architecture:** Structure rule conditions so on-device OCR/content matching (Apple `Vision` / `PDFKit`) can be plugged in later without rewriting the watcher, executor, or undo log.

### Non-Goals (v1)
- On-device OCR or PDF text inspection (explicitly deferred until real usage data shows whether content-based categorization is needed).
- LLM/cloud API integration.
- Mac App Store sandboxing, notarization, or public distribution onboarding.
- Built-in iCloud or remote sync.
- Recursive watching of nested subdirectories (only top-level items inside watched folders are evaluated).

### Anti-Goals (Failure Modes to Prevent)
- **Never overwrite an existing file** at a destination path (on either forward move or undo).
- **Never permanently delete files** (`unlink` / `removeItem`); destructive rules always move to macOS Trash via `FileManager.trashItem`.
- **Never touch in-progress files** (hidden dotfiles, partial downloads like `.download`/`.crdownload`/`.part`/`.tmp`, or files modified within the last 10 seconds).
- **Never guess on an unparseable rule**—invalid rules must show an inline parse error and be skipped rather than silently doing the wrong thing.
- **Never require full Xcode** to build or run.

---

## 3. Constraints

- **Platform & Toolchain:** Apple Silicon macOS (running macOS 27.2, Swift 6.4.4 via Command Line Tools; full Xcode is not installed). Must build cleanly with `swift build` and `swift test` via Swift Package Manager, targeting macOS 14+ for modern SwiftUI (`MenuBarExtra`, `@Observable`).
- **Packaging:** A small build script produces a standalone `DeskJanitor.app` bundle (`Info.plist` with `LSUIElement = true`) that can be launched directly or added to Login Items.
- **Permissions:** Runs unsandboxed as a personal Mac app; macOS will prompt once via standard TCC dialogs when accessing `~/Desktop` and `~/Downloads`. One-click Undo for items moved to `~/.Trash` requires **Full Disk Access (FDA)** in System Settings → Privacy & Security → Full Disk Access (chosen by user); the app detects FDA status and degrades gracefully to "Reveal in Trash" if FDA is not yet granted.
- **Privacy:** Strictly local; no network access.

---

## 4. Approaches Considered

1. **Native SwiftUI Menu-Bar App via SwiftPM (Chosen)**
   - *Summary:* Pure Swift + SwiftUI app built with `swift build` and bundled into a lightweight `.app`. Uses `MenuBarExtra` for the undo/activity popover and a standard SwiftUI window for editing rules and settings.
   - *Tradeoffs:* True native Mac feel, minimal memory footprint, direct access to `FileManager.trashItem` and native file watching, and clean path to add Apple `Vision` OCR later. Moving to the work laptop requires copying the `.app` or running the build script there.
   - *Why chosen:* Best fit for an always-there one-click undo popover and lean native Mac experience without needing Xcode.

2. **Background Watcher (`launchd`) + CLI (+ Optional Local Web UI)**
   - *Summary:* Headless daemon watching folders and logging to JSON/SQLite, controlled via terminal commands or a `localhost` page.
   - *Tradeoffs:* Scriptable and trivial to sync, but loses the immediate menu-bar status and one-click undo popover.

3. **Electron / Tauri Desktop App**
   - *Summary:* Web frontend wrapped in a desktop shell.
   - *Tradeoffs:* Unnecessary runtime/toolchain weight for a lean local file utility, and adds friction if native Apple `Vision` APIs are added later.

---

## 5. Product Design & Behavior

### 5.1 Menu-Bar Popover
Clicking the menu-bar icon opens a compact popover (`.menuBarExtraStyle(.window)`):
- **Status Header:** Watching / Paused toggle (starts **Paused** on first launch so the user can review starter rules and run a Dry Run before any files move—*builder's call, noted for user confirmation*).
- **Quick Actions:**
  - **Dry Run** — Evaluates all enabled rules against watched folders without moving anything, displaying a list of exact planned actions (`source → destination`) with a "Run These N Actions" button and "Dismiss".
  - **Run Now** — Immediately runs a sweep of all enabled rules.
  - **Rules & Settings…** — Opens the Rules & Settings window.
  - **Quit** — Exits the app cleanly.
- **Recent Activity & Undo Log:**
  - Reverse-chronological list of executed file operations, showing original filename, destination (or Trash), rule name/summary, and relative timestamp.
  - **Undo** button on each applied item; **Undo Last Run** button at the top when the most recent run moved multiple files.
  - Undone items remain visible in a dimmed "Undone" state so the user has a clear audit trail.
  - Inline error banner if a move or undo fails (e.g., file already removed from Trash, or destination/source conflict).

### 5.2 Rules & Settings Window
- **Watched Folders:** Defaults to `~/Desktop` and `~/Downloads`. Users can add or remove folders via standard `NSOpenPanel`.
- **Plain-English Rules List:**
  - Evaluated top-to-bottom; **first matching rule wins** for each file.
  - Each row has: enable/disable toggle, plain-English text field, reorder controls (up/down or drag), delete button, and a **live parsed summary** directly beneath (e.g., `Screenshots • older than 1 day → ~/Pictures/Screenshots/{YYYY-MM}`) or a clear inline error if the sentence can't be parsed.
  - **Starter rules** (pre-loaded on first launch, all editable):
    1. `Move screenshots older than 1 day to ~/Pictures/Screenshots/{YYYY-MM}`
    2. `Move PDFs older than 3 days to ~/Documents/PDFs/{YYYY-MM}`
    3. `Move installers older than 7 days to Trash`
- **Watcher & Sweep Settings:**
  - Event-driven folder watching (with a 2-second debounce) for immediate rules, plus a periodic timer sweep (default: every 15 minutes) so age-based rules (`older than 1 day`) trigger reliably without needing a new file event.
- **Config Portability & Permissions:**
  - Settings and rules stored in `~/Library/Application Support/DeskJanitor/config.json`.
  - Undo history stored in `~/Library/Application Support/DeskJanitor/history.json` (capped/pruned only on very old entries, e.g. keep last 500 records).
  - Includes a **"Reveal Config in Finder"** button so copying rules to the work laptop is a one-file copy.
  - Displays current **Full Disk Access** status (needed for one-click Undo from Trash) with a direct button to open System Settings → Privacy & Security → Full Disk Access.

### 5.3 Plain-English Rule Grammar (v1)
Deterministic, case-insensitive parser producing a typed `RuleSpec`:

- **Actions:**
  - `Move <target> [filters] to <destination>`
  - `Archive <target> [filters] to <destination>` (alias for Move)
  - `Move <target> [filters] to Trash` / `Trash <target> [filters]`
  - `Rename <target> [filters] to <filename-pattern>`
  - Combined: `Move <target> [filters] to <destination> and rename to <filename-pattern>`
- **Targets (File Kinds):**
  - `screenshots` — Matches macOS screenshot files (either extended attribute `com.apple.metadata:kMDItemIsScreenCapture` when present, or macOS default screenshot filename patterns such as `Screenshot YYYY-MM-DD at ...` / `Screen Shot YYYY-MM-DD at ...` with image extensions `.png`/`.jpg`/`.heic`).
  - `PDFs` (`.pdf`)
  - `installers` (`.dmg`, `.pkg`)
  - `images` (`.png`, `.jpg`, `.jpeg`, `.webp`, `.heic`, `.gif`, `.tiff`)
  - `archives` (`.zip`, `.tar`, `.gz`, `.tgz`, `.7z`, `.rar`)
  - `videos` (`.mov`, `.mp4`, `.mkv`)
  - `files` (any regular file) or explicit extension list (e.g. `.csv`, `.log`)
- **Optional Filters (combinable in any order):**
  - Folder scope: `in Desktop`, `in Downloads`, or `in "<folder name>"` (defaults to all watched folders).
  - Age: `older than <N> <minute|minutes|hour|hours|day|days|week|weeks>` (evaluated against the file's creation date or modification date—specifically `min` or `max`? Use **modification date** so recently edited files aren't moved prematurely, with a minimum 10-second settle guard on all files).
  - Filename match: `named "<glob>"` (supports `*` wildcards) or `containing "<substring>"`.
- **Path & Rename Tokens:**
  - Date tokens (from the file's creation date, falling back to modification date): `{YYYY}`, `{MM}`, `{DD}`, `{YYYY-MM}`, `{YYYY-MM-DD}`.
  - File tokens: `{name}` (original stem without extension), `{ext}` (original extension without dot).
  - Leading `~/` expands to the user's home directory.
- **Extensibility Seam:**
  - `RuleCondition` is modeled as a sum type (`enum`) so a future `.contentContains([String])` case (backed by Vision OCR / PDFKit) can be added cleanly without changing the watcher, executor, or undo store.

### 5.4 Safety, Conflict Handling, and Undo Mechanics
- **Settle & Ignore Guard:** Skip hidden files (`.` prefix), directories (except app bundles? Skip all directories in v1—only act on regular files), partial downloads (`.download`, `.crdownload`, `.part`, `.tmp`), and files modified within the last 10 seconds.
- **Conflict Resolution:** Before moving or renaming, if the target path already exists, append `-2`, `-3`, etc. before the extension (`file-2.png`). Always record the *actual* resolved destination path in the undo log.
- **Directory Creation:** Automatically create missing destination folders (e.g., `~/Pictures/Screenshots/2026-12/`) via `createDirectory(withIntermediateDirectories: true)`.
- **Trash & Undo from Trash:** Always call `FileManager.default.trashItem(at:resultingItemURL:)`. Store the returned `resultingItemURL` in `history.json`.
  - When **Full Disk Access (FDA)** is granted, one-click Undo moves the file directly back from `resultingItemURL` (`~/.Trash/...`) to `sourcePath`.
  - If FDA is not granted (or moving out of `~/.Trash` returns `EPERM`), surface a clear inline notice with a button to open **System Settings → Privacy & Security → Full Disk Access** and a **"Reveal in Trash"** fallback button so the user can still Put Back manually.
  - If the item is no longer in Trash (e.g. user emptied Trash), surface a clear error without modifying anything.
- **Loop Prevention for In-Place Renames & Watched-Folder Moves *(builder's call)*:**
  - Always check `source == destination` *before* conflict resolution and treat it as a no-op.
  - After a rule successfully acts on a file, stamp the rule's UUID into a file extended attribute (`com.deskjanitor.applied-rules`, comma-separated). The matcher skips any rule whose UUID is already stamped on that file, preventing infinite rename loops (e.g. `prefix-{name}.{ext}` re-matching on every sweep).
  - When Undo runs on an action, remove that rule's UUID from `com.deskjanitor.applied-rules` (removing the xattr if empty) so an undone file can be re-evaluated later if desired.
- **Undo Pre-Checks:** Before undoing any record, verify `destinationPath` still exists and `sourcePath` is not already occupied. If `sourcePath` is occupied, refuse to overwrite and display an explanatory error.
- **Persistence:** Write `history.json` atomically (`Data.write(to:options: .atomic)`) after each batch/action so crashes never corrupt the undo log.

---

## 6. What's Left to the Builder

- SwiftPM module layout (e.g. `DeskJanitorCore` library target for parser, matcher, executor, undo store + `DeskJanitorApp` executable target for SwiftUI UI, with full `swift test` coverage on `DeskJanitorCore`).
- Choice of folder-watching mechanism (`DispatchSourceFileSystemObject` vs `FSEvents`) for top-level watched directories.
- Exact SwiftUI visual styling, window dimensions, and SF Symbols icons.
- Build/bundle script (`scripts/build-app.sh`) to assemble `DeskJanitor.app` and optionally install to `/Applications`.
