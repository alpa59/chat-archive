# Chat Archive: design

A Mac app that copies the WhatsApp history from an iPhone and lets its owner search it. Everything stays on the Mac.

Status: the approach was approved by the owner on 2026-12-29 (guided Mac app, Finder makes the backup, fully local). Items marked **(call)** were settled while writing this document and are open to correction.

## Why

The owner's chats sit on a phone, where one search covers little and nothing can be kept safely. They want to connect a phone, follow the steps, and then find anything that was ever written.

## Goals

- Guide a non-technical person from "phone in hand" to "chats searchable", and tell them what to fix when a setting is in the way.
- Search all imported chats at once, filtered by person and date, and read a hit in its conversation.
- Never let chat data reach the internet.

## Not in the first version

Sending messages, Android, Windows (see [its own design](2026-12-29-chat-archive-windows-design.md)) and a Danish interface.

## What would make it a failure even if it works

- Chat data leaves the Mac.
- Messages are missing and the app does not say so.
- It changes or deletes something on the phone or in the iPhone backup.

## Approaches considered

| | Trade-off | |
|---|---|---|
| **Finder makes the backup, the app reads it** | One step outside the app. Apple's own backup is the least likely to break. | **Chosen** |
| The app makes the backup with libimobiledevice | One window, but a third-party component not confirmed on the newest iOS | Rejected |
| Linked device by QR code (Baileys) | Goes over the internet, unofficial, the number can be banned | Rejected |

## Privacy rules

1. The app is sandboxed and has **no network entitlement**, so macOS refuses its connections. Tested on this Mac (macOS 27.0.1, ad-hoc signed): the same program got "Connection refused" outside the sandbox and "Operation not permitted" inside it.
2. No third-party packages. No analytics, crash reporting, update check or AI.
3. The history is stored in the app's own container, excluded from Time Machine.
4. Access to the iPhone backups is **read-only**. The app cannot change or delete a backup.
5. Temporary copies are deleted after every import, failed ones included, and swept at launch.
6. Nothing from a chat is logged. The error report the owner can copy holds only error codes, table and column names, counts and version numbers.
7. Links in messages are plain text. Nothing in a message can open a browser.
8. Touch ID or the Mac password is needed each time the app opens.
9. The backup password is used for one import and stored nowhere. It is never logged or put in an error report.
10. Tests and development use invented messages only. No real backup, database or chat text goes into the repo or a Claude chat.

FileVault protects the file when the Mac is off. Another program running as the same user is outside what this app can guard against.

## The guided steps

| Step | The app checks | The person does |
|---|---|---|
| 1. Connect | An iPhone is on USB | Connects the cable, taps Trust |
| 2. Prepare | Nothing, WhatsApp's settings cannot be read. The app says so | In WhatsApp > Settings > Chats > Chat backup: sets Auto Backup to Off **first**, then turns off End-to-end encrypted backup |
| 3. Back up | A finished backup newer than the start of this step, and whether it is encrypted | In Finder: selects the iPhone, "Back up all of the data on your iPhone to this Mac", Back Up Now. "Encrypt local backup" can be on or off |
| 4. Choose chats | The WhatsApp database is there and its layout is known | Ticks chats, or Select all. With both WhatsApp and WhatsApp Business on the phone, each also has its own Select all and Select none |
| 5. Put settings back | Nothing | Turns End-to-end encrypted backup on, then Auto Backup. Sets the phone's backup back to iCloud if it was. Deletes the Mac backup in Finder > Manage Backups if it is not needed |

The order in step 2 matters: with Auto Backup on and encryption off, WhatsApp could upload a backup to iCloud without its own protection.

The app sees by itself whether a backup is encrypted, and asks for the backup password in step 4 only then (added by the owner on 2026-12-29). This is the password set for Encrypt local backup in Finder. It is asked for at each import.

**(call)** A finished backup that is already there can be used without making a new one. The app shows its date.

**(call)** Deleting the Mac backup is guided in Finder, not done by the app, so the app never needs write access to backups.

## Problems the app names

| Found | It says |
|---|---|
| Backup is encrypted | "This backup is encrypted. Type the password set for Encrypt local backup in Finder" |
| Wrong backup password | "The password is not right. Type the one set for Encrypt local backup in Finder" |
| WhatsApp is there, its chats are not | "WhatsApp is on this phone, but its chats are not in the backup. End-to-end encrypted backup is probably still on" |
| No WhatsApp at all | "WhatsApp was not found in this backup" |
| Unknown database layout | "WhatsApp has changed how it stores chats. Nothing was imported" with Copy error report |
| Not enough disk space for the working copy | "Free up {size} on this Mac and try again" |

## Rules for the data

- WhatsApp and WhatsApp Business are both read, and kept as separate sources of the same phone.
- Import is all or nothing: a failure leaves the archive as it was.
- Importing a phone again adds what is new and updates what changed, with no duplicates.
- **(call)** A message edited or deleted for everyone follows the phone's current version. A message that is only gone from the phone stays in the archive.
- Every message row read is accounted for. The result says how many were imported and how many were left out and why. The only reasons are: poll votes (they are shown with their poll), and status updates and rows that belong to no chat when these were not chosen.
- "Status updates" and "Messages without a chat" are the last two in the list of chats, and are chosen like any other chat.
- A message type the app does not know is imported, never skipped. It says "Unsupported message" with its type number and its text or file.
- Photos, videos, voice messages, documents, GIFs and stickers are shown from the iPhone backup and not copied to the archive (decided by the owner on 2026-12-29). The archive keeps where a file is and, when the backup is encrypted, the key of that one file. When the backup is deleted, they can no longer be shown.
- A photo is small in the conversation and opens full size on a click. One temporary copy exists while a file is open.
- The result says how many files were not in the backup.
- A reply shows the start of the message it answers in one line above it, and a message shows who answered it and when below it. A click goes to the other end. Only the link is stored, so the line follows an edited or deleted original. When the original is not in the same chat in the archive: "Answers a message that is not here". These lines are not search hits. (Approved by the owner on 2026-12-29.)
- A forwarded message says "Forwarded". Who wrote it first is not shown.
- A group has a list of its members with name and phone number (asked for by the owner on 2026-12-29). It is the phone's list at the latest import, and can include people who have left. A hidden ID gets its number from the phone's contacts, or says "Number hidden".
- As much of the data as possible is shown (asked for by the owner on 2026-12-29), always as text that can be searched, except the marks and reactions:
  - Reactions are below the message: "❤️ Pedro, 👍 You". **(call)** A reaction stored without a person is taken to be the owner's.
  - A poll has its options and who chose each. A contact has its name, numbers and email addresses. A location has its name and coordinates, and no map, because a map needs the internet. An automatic message from a company has its text, buttons and links.
  - "Edited" and "Starred" are next to "Forwarded".
  - Calls are in their chat: "Missed voice call", "Video call, 12:04". They come from the phone's call list. A call that is no longer in the list says only "Call". Calls with someone who has no chat are only counted. A call list the app cannot read only leaves the calls out.
- The result says how many of each were found, because their columns are not all confirmed on a real phone. When the columns are missing, the chats are imported without them. Replies, forwarded messages and group members were found on the owner's phone on 2026-12-29.
- A document that could load something from the internet, such as a web page, is not opened.
- Names come from, in order: the phone's contacts, the chat's name, the person's own WhatsApp name, the number with +. A group member with only a hidden ID is "Unknown member".
- Times are shown in the Mac's time zone.
- Several phones can be imported. One phone's history can be deleted completely, after a confirmation.

## Search

- Every word must be found, in any order. The last word also matches as the start of a word, so "light" finds "lighthouse".
- Case and accents do not matter, in either direction: "rodkal" finds "rødkål". æ equals ae, ø equals o, å equals a.
- Text in scripts without spaces between words (Chinese, Japanese, Thai) is found anywhere in the message.
- Results are grouped by chat with a count, newest hit first. A hit opens the conversation at that message.
- Filters: phone, chat, from date, to date.
- Target: a search in 500,000 messages answers within 300 ms on an Apple silicon Mac.

## WhatsApp's files (undocumented)

Taken from the MIT-licensed [WhatsApp Chat Exporter](https://github.com/KnugiHK/WhatsApp-Chat-Exporter), read 2026-12-29.

Backups are in `~/Library/Application Support/MobileSync/Backup/<device id>/`. `Manifest.db` has `Files(fileID, domain, relativePath, flags, file)`; the file is at `<first two characters of fileID>/<fileID>`.

| | Domain |
|---|---|
| WhatsApp | `AppDomainGroup-group.net.whatsapp.WhatsApp.shared` |
| WhatsApp Business | `AppDomainGroup-group.net.whatsapp.WhatsAppSMB.shared` |

An encrypted backup, checked against [iphone_backup_decrypt](https://github.com/jsharkey13/iphone_backup_decrypt) on 2026-12-29:

- `Manifest.plist` has `BackupKeyBag` (tag, length, value) and `ManifestKey` (4 bytes class, then the wrapped key).
- The password goes through PBKDF2-SHA256 (`DPSL`, `DPIC`) and PBKDF2-SHA1 (`SALT`, `ITER`), and unwraps the class keys (`WPKY`, RFC 3394).
- `Manifest.db` and each file are AES-256-CBC with a zero IV. A file's class and wrapped key are in its `file` column, a keyed archive of `MBFile` (`ProtectionClass`, `EncryptionKey`). Files are padded, `Manifest.db` is not.

`ChatStorage.sqlite`:

| Table | Columns used |
|---|---|
| `ZWACHATSESSION` | `Z_PK`, `ZCONTACTJID`, `ZPARTNERNAME`, `ZGROUPINFO` (not null = group) |
| `ZWAMESSAGE` | `Z_PK`, `ZCHATSESSION`, `ZGROUPMEMBER`, `ZISFROMME`, `ZMESSAGEDATE`, `ZTEXT`, `ZMESSAGETYPE`, `ZSTANZAID`; optional: `ZFROMJID`, `ZSTARRED`, `ZPUSHNAME` (see below), `ZMESSAGEINFO` |
| `ZWAMESSAGEINFO` (optional) | `Z_PK`, `ZRECEIPTINFO` (see below) |
| `ZWAGROUPMEMBER` | `Z_PK`, `ZMEMBERJID`, `ZCHATSESSION` (optional, from general knowledge) |
| `ZWAMEDIAITEM` | `ZMESSAGE`, `ZTITLE` (caption), `ZMEDIALOCALPATH` (in the backup under `Message/`), optional: `ZMETADATA` (see below), `ZVCARDNAME`, `ZVCARDSTRING`, `ZLATITUDE`, `ZLONGITUDE` |
| `ZWAPROFILEPUSHNAME` | `ZJID`, `ZPUSHNAME` |

`ContactsV2.sqlite` (optional): `ZWAADDRESSBOOKCONTACT` with `ZWHATSAPPID`, `ZFULLNAME` and, in newer versions, `ZLID`. `ZWHATSAPPID` may lack the `@s.whatsapp.net` ending.

`ZMETADATA` is protobuf, read 2026-12-29 from the exporter and [iLEAPP](https://github.com/abrignoni/iLEAPP). Field 5 is the `ZSTANZAID` of the message answered (both agree). Field 17 is how many times it was forwarded (iLEAPP only, seen on 2 messages). Field 24, then 1, is a business message: 6 is the text and 8 the buttons.

`ZRECEIPTINFO` is protobuf too, from the same two sources. Field 7 has the reactions: 1 with a person, 2 without one, 3 the counts in a channel. Field 8 has the poll: 2 the question, 3 the options, 5 the votes, 6 the owner's vote. `ZPUSHNAME` of a message is protobuf in base64, and field 7 is there when the message was edited.

`CallHistory.sqlite` (optional, from iLEAPP): `ZWACDCALLEVENT` with `ZCALLIDSTRING` (the `ZSTANZAID` of the message in the chat), `ZDATE`, `ZDURATION`, `ZOUTCOME` (1 missed, 4 declined), `ZGROUPJIDSTRING` and `ZGROUPCALLCREATORUSERJIDSTRING`; `ZWAAGGREGATECALLEVENT` with `ZVIDEO` and `ZINCOMING`; `ZWACDCALLEVENTPARTICIPANT` with `ZJIDSTRING`.

`ZMESSAGEDATE` is seconds since 2001-01-01 UTC.

| `ZMESSAGETYPE` | Meaning | Confirmed in the exporter |
|---|---|---|
| 0 | Text | yes |
| 1, 2, 3 | Photo, Video, Voice message | no |
| 4, 5 | Contact, Location | no |
| 6 | Group event | yes |
| 7, 8 | Link, Document | no |
| 10, 28 | System message | no, from [iLEAPP](https://github.com/abrignoni/iLEAPP) |
| 11 | GIF | no |
| 14 | Deleted | yes |
| 15 | Sticker | yes |
| 19 | Text from a business template | no, from iLEAPP |
| 46, 66 | Poll, poll vote | yes |
| 59 | Call | no, but 209 of 520 matched the call list on the owner's phone on 2026-12-29 |

The "no" rows are from general knowledge and must be checked on the first real import.

## How it looks

Direction, in the terms of the unslop skill:

- **Product.** Keeps a copy of a phone's WhatsApp chats on this Mac and finds any message in it.
- **Character.** Exact, discreet, unhurried.
- **World.** An archive reading room: ink, index cards, date stamps, a marked passage.
- **Moment.** The found passage. The conversation is quiet, and the words you searched for are marked as with a highlighter pen. It is the only strong colour on the screen.
- **Signature.** The date stamp: each message has its time in a fixed left margin in a monospaced face, `14 Mar 2025  09:41`, so a conversation reads as a dated record.

It must not look like WhatsApp: no green, no chat bubbles, no doodle background. Messages are lines in a record: stamp, name, text.

| Token | Light | Dark |
|---|---|---|
| Background | `#FFFFFF` | `#1A1B1D` |
| Sidebar, raised | `#F5F5F4` | `#222326` |
| Hairline | text at 10% | text at 10% |
| Text, primary | `#1C1D1F` | `#ECECEA` |
| Text, secondary | `#5A5C61` | `#A9ABB0` |
| Text, muted | `#6B6D72` | `#8E9096` |
| Accent (ink) | `#2B4C7E` | `#8FB2E3` |
| Highlighter | `#FFE58A` | `#6B5410` |
| Problem | `#A3332B` | `#E58A82` |

- Type: the system font, 13 pt body, 12 pt meta, 17 pt titles, regular and medium weight only. Monospaced system font with tabular figures for stamps and counts.
- Spacing on a 4 pt grid. List rows 32 pt, chat rows 44 pt, page edges 24 pt, the stamp column 136 pt.
- SF Symbols at one size and weight, in the colour of their text. No emoji in the interface.
- Standard Mac controls, light and dark. Corners 8 pt on controls, 12 pt on panels.
- Sentence case. No exclamation marks, no full stop after a short label.
- One short fade between steps. No looping motion except the system progress bar. Reduce Motion is respected.

First run:

```
 Import from an iPhone

 1  Connect          Sam's iPhone
 2  Prepare          Done
 3  Back up          In Finder, click Back Up Now
                     ┌────────────────────────────────────┐
                     │ 1  Select Sam's iPhone in Finder   │
                     │ 2  Choose "Back up all of the data  │
                     │    on your iPhone to this Mac"      │
                     │ 3  Click Back Up Now                │
                     └────────────────────────────────────┘
                     Waiting for the backup    [Open Finder]
 4  Choose chats
 5  Put settings back
```

Search:

```
 [ lighthouse                 ]   Any chat ▾   Any date ▾
 ───────────────────────────────────────────────────────────────
 12 in 2 chats      │  Pedro Almeida
                    │
 Pedro Almeida   9  │  14 Mar 2025  09:41  Pedro   Can we get 2 tickets
 Book club       3  │                              [lighthouse] in April
                    │  14 Mar 2025  09:44  You     Yes, I will book tomorrow
```

## Left to the builder

File layout inside a module, view structure, exact SF Symbols, and wording not fixed above.
