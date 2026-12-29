# Chat Archive for Windows: design

The Windows version of [Chat Archive](2026-12-29-chat-archive-design.md). Same purpose, same five steps, same search. The person makes an iPhone backup with Apple's own program, and the app reads the WhatsApp chats out of it. Everything stays on the PC.

Status: approved on 2026-12-29. The installer package in the draft was replaced by one `.exe` file. The bare-bones version below is built and has not run on a Windows PC yet. Items marked **(call)** were settled while writing and are open to correction. Items marked **(to prove)** are not tested on Windows yet.

This document only says what differs. For everything else the Mac design counts: rules for the data, search, WhatsApp's files, the encrypted backup format, the problems the app names, colours and type.

## Bare-bones scope, 2026-12-29

The first version is small and is handed out through GitHub. **Where this section and the rest differ, this section counts.**

- **In:** find the backup, encrypted or not; choose chats; import; search with phone, chat and date; the conversation with the phone number; photos small and full size on a click; Save a copy for every other file, voice messages included; Delete history.
- **Out:** Windows Hello, signing, playing sound in the app, the separate gate program, the shared test-case file, the five separate step screens (one import page with the same instructions instead).
- **Unsigned**, so Windows warns on first opening. The README says what people will see.
- **Internet block: open, the owner decides.** The app contains no code that uses the internet either way. Having Windows enforce it needs the app container described below, which is unproven and needs a Windows PC to test. Until the owner decides, the app must not claim that Windows blocks it.
- Two projects, not three: `ChatArchive.Core` and `ChatArchive.App`, plus the tests.
- The core and screens start now, without waiting for the Mac test. Anything that test finds is fixed in both.

## Who it is for

People who want one file they can double-click, and steps to follow. No installer, no certificate, no administrator, no settings to understand.

Still needed from the owner: a Windows 11 PC and an iPhone cable to test with. Without them nobody can confirm the internet block, the unlock or a real import.

## Goals

- One `.exe`. A person with a Windows PC goes from phone in hand to chats searchable, without help.
- Windows itself blocks the app from the internet, and the build proves it.
- The same backup gives the same chats, messages and search hits as on the Mac.

## Not in the first version

Windows 10, moving an archive between a Mac and a PC, noticing the iPhone on the cable, playing videos inside the app, automatic updates, the Microsoft Store, and everything the Mac version leaves out.

## What would make it a failure even if it works

- Chat data leaves the PC.
- It finds fewer messages than the Mac version and does not say so.
- It changes or deletes something in the iPhone backup.
- Starting it is so awkward that people give up, or turn off Windows' protection to get it running.

## Approaches considered

| | Trade-off | |
|---|---|---|
| **C# with Avalonia** | Also runs on the Mac, so most screens and all reading and searching can be tested here. Outside components are needed. Not known to work inside Windows' app container | **Recommended**, if the first task proves it |
| C# with WinUI 3 | Microsoft's own toolkit, and the one its app container guide describes. Can only be seen and tested on Windows | Fallback. The core stays the same, only the screens change |
| Swift on Windows | Reuses some code, but the screens, encryption and unlock are Mac-only and must be rewritten anyway | Rejected |
| A web page or Electron | Brings a whole browser, built to use the internet | Rejected |

## Privacy rules that differ

| | Mac | Windows |
|---|---|---|
| Internet | Blocked by the sandbox | Blocked by the app container, started with no capabilities at all. See One file, two parts. **(to prove)** |
| Reading the backup | macOS allows reading only | The app container gets permission to read the backup folder and nothing more **(to prove)**. This adds one entry to the folder's permission list, the files are not touched |
| Unlock | Touch ID or password | Windows Hello: face, fingerprint or PIN. Without one the app says it must be set up first |
| Archive | The app's container, not in Time Machine | The app container's own folder under `%LOCALAPPDATA%\Packages` |
| Outside components | None | Only those listed below, with fixed versions |

- **Deleting the `.exe` does not delete the archive.** Delete history in the app does. The README says so.
- The archive is not encrypted by the app, as on the Mac. It relies on BitLocker or Device Encryption, which is not on for every PC. The README tells how to check. **(call)**
- The backup password is used for one import and stored nowhere, as on the Mac. The keys of single files are kept in the archive, so that photos can be shown.
- Development uses invented data only. No real backup or chat goes into the repo, a build service or a Claude chat.

## The guided steps

| Step | What differs |
|---|---|
| 1. Get ready | Replaces Connect. The person installs **Apple Devices** from the Microsoft Store if it is missing, connects the iPhone and taps Trust. The app does not look for the phone. **(call)** |
| 2. Prepare | The same WhatsApp settings, in the same order |
| 3. Back up | In Apple Devices: selects the iPhone, General, "Back up all of the data on your iPhone to this computer", Back Up Now. The exact words are checked against the program before release |
| 4. Choose chats | The same, with the password field when the backup is encrypted. The phone's name and the backup's time are shown first, because the app has not seen the phone itself |
| 5. Put settings back | The same, with Apple Devices instead of Finder |

The backup folder depends on Apple's program:

| Made with | Folder |
|---|---|
| Apple Devices, and iTunes from the Microsoft Store | `%USERPROFILE%\Apple\MobileSync\Backup` ([Apple](https://support.apple.com/108809)) |
| iTunes from Apple's website | `%APPDATA%\Apple Computer\MobileSync\Backup` (from third-party guides) |

The person never picks a folder. The app looks in both places and waits when neither exists yet, which is normal before the first backup.

## Photos and other files

They are shown from the backup and not copied, as on the Mac. Windows has no Quick Look, so:

| Kind | In the app |
|---|---|
| Photo, sticker | Small in the conversation, full size in the app on a click |
| Voice message | Plays in the app **(to prove)** |
| Video, document | **Save a copy**: the person chooses where. The app does not hand it to another program by itself, because that program can use the internet **(call)** |

## How it looks

The Mac design's direction, colours, sizes and wording, with these changes:

- Segoe UI Variable for text and Cascadia Mono for stamps and counts. Both come with Windows 11.
- Windows' own window buttons, scroll bars and focus frames. Light and dark follow Windows.
- Keyboard: Ctrl+F searches, F3 and Shift+F3 go through the hits, Escape clears.
- Works with Narrator, high contrast and 100 to 200 % scaling.

## One file, two parts

The `.exe` starts itself twice:

1. **The door**, a normal program. It asks for Windows Hello, creates the app container, lets it read the backup folder, and starts the second part. It never opens a backup, a chat or the archive.
2. **The app**, inside the container, with everything the person sees. Before it opens the archive it tries to connect to the PC itself. If Windows does not refuse, it stops and says so.

Microsoft states that [programs without a package can run in an app container too](https://learn.microsoft.com/en-us/windows/msix/msix-container).

## How it is built

- C# on .NET 10, Windows 11, x64. The app brings .NET with it, so nothing else is installed.
- It lives in this repo under `windows/`. The Mac app is not moved or changed.
- `ChatArchive.Core` has no screens and no Windows code, and is tested on the Mac. `ChatArchive.App` has the screens. `ChatArchive.Windows` has the app container, unlock, folder permission and sound.

| Component | For |
|---|---|
| Avalonia | Screens |
| Microsoft.Data.Sqlite, with its bundled SQLite | Reading WhatsApp's databases, the archive, search (FTS5) |
| plist-cil | Apple's property lists |

- PBKDF2, SHA and AES come with .NET. The key unwrapping (RFC 3394) is a few lines on top of AES, tested with the standard's own examples.
- No other component without the owner's yes. Build telemetry of the tools is turned off.
- **Same answers on both.** The invented cases for folding, search, names and message types are moved to a shared file that both test suites read. A fix on one side then fails on the other until it is made there too. **(call)**
- What the Mac version learned on real phones is built in from the start: databases without their side files, encrypted backups, message types 10, 19 and 28.

## Handing it over

- The `.exe` is made on the Mac, so no Windows build machine or build service is needed.
- **Unsigned, Windows warns** the first time a downloaded program is opened ("Windows protected your PC"), and some company PCs refuse it. People should not have to learn to click past that.
- So it is signed with [Microsoft Artifact Signing](https://learn.microsoft.com/en-us/azure/artifact-signing/quickstart) before it is handed out. It is paid, checks the company, and is open to organisations in the EU. Windows can still warn in the first weeks. The test version for the owner is unsigned. **(call)**

## Order of work

1. **Gate: a small app that only proves the hard parts.** One `.exe`, double-clicked on the Windows PC. It must unlock with Windows Hello, open a window inside the app container, be refused by the network, read a folder but not write to it, and play a sound. If Avalonia fails inside the app container, try WinUI 3. If that fails too, stop and ask the owner. The internet block is not dropped without their decision.
2. Core: backups, encrypted backups, WhatsApp, archive, search. Tested on the Mac.
3. Screens, checked with invented data on the Mac and then on Windows.
4. First real phone, done by the owner or a colleague: the same list as Task 10 for the Mac, plus one backup imported on both, where the counts must be the same.

Steps 2 to 4 start when the owner's test of the Mac version is done, so that anything found there is only fixed once.

## Left to the builder

File layout inside a project, view structure, icons, and wording not fixed here or in the Mac design.
