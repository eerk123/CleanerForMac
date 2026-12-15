# CleanerDuplicateAnalyzer

CleanerDuplicateAnalyzer is a macOS 13+ SwiftUI storage cleaner built as a SwiftPM executable. It scans for duplicate files, large files/folders, curated system junk, and common project build/cache artifacts, then moves selected items to Trash (not permanent delete). It also records cleanup operations and supports undo by restoring trashed items to their original paths. The main window uses a native macOS sidebar + toolbar layout for navigating result categories and running scan actions.

## Requirements

- macOS 13 or newer
- Swift 5.9 toolchain (Xcode with Swift 5.9 is fine)
- Swift Package Manager

## Run and Test

This project is a SwiftPM executable target, not a signed `.app` bundle.

```bash
swift run
```

```bash
swift test
```

Notes:
- When scanning broad locations (especially your Home directory), macOS privacy controls may require granting Full Disk Access to the terminal/Xcode process running the executable.
- The app skips unreadable items and reports how many were skipped. The count covers files and folders that could not be read while listing the scan root, plus files that failed during hashing.
- This remains an unsigned SwiftPM executable (not a signed `.app` bundle with `Info.plist`/entitlements), so Full Disk Access may still be required for wider scans.

## Features

- **Duplicates**
  - Only files of at least 64 KB are indexed for duplicates and the large-file list. Smaller files still count toward scan totals and folder sizes, but are not kept in memory, so scans of millions of files stay bounded.
  - Two-stage duplicate detection:
    - Quick grouping by file size + SHA256 of the first 4 KB.
    - Full-file SHA256 hashing for remaining candidates.
  - Full hashing runs in parallel (up to active CPU core count).
  - The Duplicates tab uses a native AppKit outline view (group/file tree) for smoother scrolling on larger result sets.
  - The Duplicates list renders the top 200 groups (sorted by reclaimable size) at a time for responsiveness on very large scans.
  - Search supports case-insensitive matching by file name or full path.
  - Use `Show more` to load the next batch of duplicate groups.
  - Each group lists the suggested original first. That is the copy whose path does not look like a backup or copy (for example `Backups/`, `Downloads/`, `report copy.pdf`, `photo (1).jpg`), then the oldest modification date, then the shallowest path.
  - `Auto-select recommended duplicates` selects every other copy and always leaves the suggested original unselected, even if it was selected manually before.
  - Files modified within the recent window (7 days) are not auto-selected and show a `Recent` badge.
  - Selected files are moved to Trash via `FileManager.trashItem`.

- **Large Files / Large Folders**
  - `Large Files` tab lists the largest files found in the scan root.
  - `Large Folders` tab aggregates folder usage by total bytes and file count. The scan root is not listed. A folder is also hidden when one of its subfolders holds 90% or more of its bytes, so the subfolder that actually takes the space appears instead of a chain of parents.
  - Item rows support `Quick Look` and `Show in Finder` via compact icon actions and context menus.

- **System Junk**
  - `Scan System Junk` checks curated locations:
    - `~/Library/Caches`
    - `~/Library/Logs`
    - `~/Library/Developer/Xcode/DerivedData`
    - `~/Library/Developer/Xcode/iOS DeviceSupport`
    - `~/Library/Developer/CoreSimulator/Caches`
    - `~/.gradle/caches`
    - `~/.pub-cache`
    - `~/Library/Caches/CocoaPods`
    - `~/.npm/_cacache` (only the cache, not the rest of `~/.npm`)
  - `~/.Trash` is not offered: moving the Trash into the Trash does not empty it. Use Finder's Empty Trash instead.
  - If a folder and something inside it are both selected (e.g. `~/Library/Caches` and its `CocoaPods` subfolder), only the outer folder is moved and its size is counted once.

- **Project Purge**
  - `Scan Project Purge` finds common artifact directories, but only when a project file proves they are generated:
    - `node_modules` next to `package.json`
    - `build` next to a Gradle, Flutter, npm, CMake, Python or Xcode project file
    - `target` next to `Cargo.toml`, `pom.xml` or `build.sbt`
    - `.build` next to `Package.swift`
    - `dist` next to `package.json`, `setup.py` or `pyproject.toml`
    - `.dart_tool` next to `pubspec.yaml`
    - `Pods` next to `Podfile`
    - `venv` / `.venv` containing `pyvenv.cfg`
    - `__pycache__` (matched by name)
  - Default scan roots:
    - `~/Projects`, `~/GitHub`, `~/dev`, `~/Development`, `~/Development/workspace`, `~/Desktop`
  - Nothing is selected after a scan. `Select all (except recent)` selects non-recent artifact directories (`Recent` threshold: 7 days).

- **History and Undo**
  - Cleanup operations are stored at:
    - `~/Library/Application Support/CleanerDuplicateAnalyzer/operations.json`
  - Each entry records original path, trashed path, and size.
  - `Undo` restores items from Trash back to original locations.

## Safety Model

- Prefix-protected paths cannot be trashed:
  - `/System`, `/Library`, `/private`, `/usr`, `/bin`, `/sbin`, `/Applications`
  - `~/Library`, `~/.ssh`, `~/.config`, `~/.gnupg`, `~/.Trash`
- The Home directory itself (`~`) is exact-match protected (its children are not blocked by this exact-match rule).
- Known junk roots are allowlisted so curated junk locations can still be moved to Trash.
- Unreadable files are skipped during scans and counted in the UI.
- Recent items are intentionally not auto-selected by recommendation actions.
- User-protected whitelist paths persist at `~/Library/Application Support/CleanerDuplicateAnalyzer/whitelist.json`.
- Use `Protect selected` to add extra protected paths and manage them in the `Protected` tab. If the whitelist cannot be saved, the UI shows an error instead of reporting the paths as protected.
- If `whitelist.json` exists but cannot be read (for example it is corrupted), nothing is moved to Trash until it is fixed, and the file is never overwritten with an empty list.
- If `operations.json` cannot be read or written, the error is shown, and a corrupted history file is never overwritten.
- `Move Selected to Trash` now opens a preview/confirmation sheet before any files are moved.
- Moving to Trash and Undo run off the main thread, so large selections do not freeze the UI.
- After successful trash operations, duplicate groups and large-file lists remove moved items immediately (without waiting for a rescan).

## Project Layout

```text
.
├─ Package.swift
├─ Sources/CleanerDuplicateAnalyzer/
│  ├─ CleanerDuplicateAnalyzerApp.swift
│  ├─ ContentView.swift
│  ├─ ScanViewModel.swift
│  ├─ StorageAnalyzer.swift
│  ├─ JunkScanner.swift
│  ├─ ProjectArtifactScanner.swift
│  ├─ TrashService.swift
│  ├─ OperationLog.swift
│  ├─ WhitelistStore.swift
│  ├─ Protocols.swift
│  ├─ ScanModels.swift
│  ├─ JunkModels.swift
│  ├─ ProjectArtifactModels.swift
│  ├─ ScanProgress.swift
│  └─ ScanErrors.swift
└─ Tests/CleanerDuplicateAnalyzerTests/
   └─ CleanerDuplicateAnalyzerTests.swift
```

## Architecture

- Uses **MVVM** with `ContentView` (UI) + `ScanViewModel` (state and actions).
- Core capabilities are protocol-driven for injection/testing:
  - `StorageAnalyzing`, `JunkScanning`, `PurgeScanning`, `Trashing`, `OperationLogging`.
- `StorageAnalyzer` performs async scan + duplicate detection + large-file/folder summaries.
- Duplicate detection uses size bucketing, quick-prefix hash, then full hash to reduce expensive hashing work.
- `TrashService` centralizes move/restore behavior and enforces protected-path checks plus junk allowlist exceptions.
- `OperationLogStore` persists operation history in JSON and supports undo state updates.
- View-model actions coordinate scans, selections, trash moves, and undo while publishing UI status/error feedback.
