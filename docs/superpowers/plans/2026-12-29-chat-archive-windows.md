# Chat Archive for Windows Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** One `.exe` that imports WhatsApp chats from an iPhone backup on a Windows PC and searches them.

**Architecture:** `ChatArchive.Core` is a port of `Sources/ArchiveCore`, file by file, with the same names, SQL, archive schema and rules. `ChatArchive.App` is an Avalonia window with an import page and a search page. Both run on the Mac for testing.

**Tech Stack:** C#, .NET 10, Avalonia, Microsoft.Data.Sqlite, plist-cil, xUnit (tests only).

**Spec:** docs/superpowers/specs/2026-12-29-chat-archive-windows-design.md, its "Bare-bones scope" section first.

## Global Constraints

- The privacy rules in `CLAUDE.md` count here too: invented data only; never open a file inside a backup with SQLite, copy it first; no message text, names, numbers, JIDs, device names or paths in logs or errors; every SQL value bound.
- Outside components in the app: the three above, versions fixed. `AVALONIA_TELEMETRY_OPTOUT=1` and `DOTNET_CLI_TELEMETRY_OPTOUT=1` in every build.
- No networking code. The app does not claim that Windows blocks the internet.
- Never write to the backup folder.

## Review Focus

- A backup still being made, or without `Manifest.db`: named as not finished, no crash.
- A wrong password: asked for again, nothing imported.
- The backup deleted after the import: chats still open, the photo says its file is missing.
- The same backup imported twice: 0 new messages.
- Danish letters, emoji and right-to-left names: found and shown like on the Mac.

### Task 1: Core

**Files:** Create `windows/ChatArchive.Core/*.cs`, one per file in `Sources/ArchiveCore`; test `windows/ChatArchive.Tests/*.cs`.

**Interfaces:** Produces the public names in `Sources/ArchiveCore`, in C# casing. `BackupLocator.DefaultRoots()` returns the two Windows folders in the spec.

- [x] Port the invented fixtures and the tests for backups, extraction, encryption, reader, archive, search, folding, media and import. Run `dotnet test windows`. Expected: FAIL, types missing.
- [x] Port the code. Run `dotnet test windows`. Expected: PASS, including the first, second, fourth and fifth Review Focus lines.
- [x] Commit.

### Task 2: Screens

**Files:** Create `windows/ChatArchive.App/`.

**Interfaces:** Consumes Task 1. The invented chats are in `WindowTests`, not in the app, so the `.exe` holds no demo code.

- [x] Import page: the instructions, backups found (phone name and time), password field when encrypted, chats with checkboxes, Import, the counts, and errors in the Mac design's words.
- [x] Search page: search field, phone, chat and date filters, chat list, conversation with paging, photo small and full size, Save a copy, Delete history. Test the third Review Focus line.
- [x] Look at both pages on the Mac, light and dark: `SNAPSHOTS=<folder> dotnet test windows/ChatArchive.Tests`. Commit.

### Task 3: The file

**Files:** Create `scripts/build-windows.sh`, `windows/README.md`.

- [x] The script runs the tests and `dotnet publish -r win-x64 --self-contained -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true`, then checks that the output is one `.exe`. Expected: exit 0.
- [x] README for the users: install Apple Devices, make the backup, open the `.exe`, what the Windows warning looks like, how to delete the archive.
- [x] Commit.
- [ ] On a Windows 11 PC, the owner checks: it opens, imports, searches, shows a photo, saves a copy.
