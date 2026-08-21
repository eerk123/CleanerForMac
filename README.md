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
- The app can skip unreadable files and reports how many were skipped.
- This remains an unsigned SwiftPM executable (not a signed `.app` bundle with `Info.plist`/entitlements), so Full Disk Access may still be required for wider scans.

## Features

- **Duplicates**
  - Two-stage duplicate detection:
    - Quick grouping by file size + SHA256 of the first 4 KB.
    - Full-file SHA256 hashing for remaining candidates.
  - Full hashing runs in parallel (up to active CPU core count).
  - The Duplicates list renders the top 200 groups (sorted by reclaimable size) at a time for responsiveness on very large scans.
  - Search supports case-insensitive matching by file name or full path.
  - Use `Show more` to load the next batch of duplicate groups.
  - `Auto-select recommended duplicates` selects duplicate copies while leaving one copy per group unselected.
  - Files modified within the recent window (7 days) are not auto-selected and show a `Recent` badge.
  - Selected files are moved to Trash via `FileManager.trashItem`.

- **Large Files / Large Folders**
  - `Large Files` tab lists the largest files found in the scan root.
  - `Large Folders` tab aggregates folder usage by total bytes and file count.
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
    - `~/.npm`
    - `~/.Trash`

- **Project Purge**
  - `Scan Project Purge` finds common artifact directories:
    - `node_modules`, `build`, `target`, `.build`, `dist`, `.dart_tool`, `Pods`, `venv`, `.venv`, `__pycache__`
  - Default scan roots:
    - `~/Projects`, `~/GitHub`, `~/dev`, `~/Development`, `~/Development/workspace`, `~/Desktop`
  - `Select all (except recent)` auto-selects non-recent artifact directories (`Recent` threshold: 7 days).

- **History and Undo**
  - Cleanup operations are stored at:
    - `~/Library/Application Support/CleanerDuplicateAnalyzer/operations.json`
  - Each entry records original path, trashed path, and size.
  - `Undo` restores items from Trash back to original locations.

## Safety Model

- Prefix-protected paths cannot be trashed:
  - `/System`, `/Library`, `/private`, `/usr`, `/bin`, `/sbin`, `/Applications`
  - `~/Library`, `~/.ssh`, `~/.config`, `~/.gnupg`
- The Home directory itself (`~`) is exact-match protected (its children are not blocked by this exact-match rule).
- Known junk roots are allowlisted so curated junk locations can still be moved to Trash.
- Unreadable files are skipped during scans and counted in the UI.
- Recent items are intentionally not auto-selected by recommendation actions.
- User-protected whitelist paths persist at `~/Library/Application Support/CleanerDuplicateAnalyzer/whitelist.json`.
- Use `Protect selected` to add extra protected paths and manage them in the `Protected` tab.
- `Move Selected to Trash` now opens a preview/confirmation sheet before any files are moved.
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
