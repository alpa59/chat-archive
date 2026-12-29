# Chat Archive

**Find anything ever written in your WhatsApp chats, on your own computer.** For iPhone, with WhatsApp and WhatsApp Business.

### [Download for Windows](../../releases/latest) · [Guide](#guide-for-windows) · [Mac version](#mac-version)

> **Runs fully offline.** Chat Archive needs no internet connection and no account, and it sends nothing anywhere. Your chats stay on your computer. You only need the internet to download the app and, on Windows, to get Apple Devices from the Microsoft Store.

![Searching chats. All names and messages in these pictures are invented](docs/images/windows-4-search.png)

## About

Searching years of chats on a phone is slow, and the history is easily lost with the phone. Chat Archive puts the chats you choose on your computer, where you can search all of them at once and read them without the phone.

- **Search everything at once**, across chats and phones. Capitals and accents do not matter.
- **Choose what comes along.** Only the chats you tick are imported.
- **See photos** in the conversation, and get voice messages, videos and documents.
- **Import again whenever you like.** Only new and changed messages are added, and messages later deleted from the phone stay.
- **Works with encrypted iPhone backups.** The password is used once and not saved.
- **Delete it all** with one button.

It only reads. It cannot send messages, and it changes nothing on the iPhone or in the backup.

### How it works

```mermaid
flowchart LR
    A[iPhone] -->|cable| B[iPhone backup<br>made by Apple's program]
    B -->|only read| C[Chat Archive]
    C --> D[Search on<br>your computer]
```

### Windows and Mac

| | Windows | Mac |
|---|---|---|
| Needs | Windows 11 | macOS 15, Apple silicon |
| Get it | [Download](../../releases/latest) one file, nothing to install | [Build it yourself](#mac-version) |
| Backup made with | Apple Devices | Finder |
| Internet | Not used by the app | Not used, and blocked by macOS |
| Opens with | No lock of its own | Touch ID or the Mac's password |
| Voice, video, documents | Save a copy | Open from the chat |

### Good to know first

- **Version 1.0.0 is new.** The Windows program has been tested automatically with invented chats, but not yet with a real iPhone on a real PC. If something fails, please [report it](../../issues/new).
- It does not work with Android, and it does not include calls or reactions.
- WhatsApp can change how it stores chats. The app then says so and imports nothing, until it is updated.

## Contents

- [Guide for Windows](#guide-for-windows): [download](#1-download-and-open-the-app), [prepare](#2-prepare-whatsapp-on-the-iphone), [back up](#3-back-up-the-iphone-to-the-pc), [import](#4-import-the-chats), [put back](#5-put-the-settings-back), [search](#6-search)
- [If something goes wrong](#if-something-goes-wrong)
- [Privacy](#privacy)
- [For IT](#for-it)
- [Mac version](#mac-version)
- [For developers](#for-developers)

## Guide for Windows

You need:

- a PC with Windows 11
- your iPhone, its cable and its passcode
- free space on the PC for a full iPhone backup, which can be many gigabytes

The first backup can take an hour or more. The rest takes a few minutes.

### 1. Download and open the app

1. Open the [latest release](../../releases/latest) and download `Chat.Archive.exe`. Save it anywhere, for example on the desktop. There is nothing to install.
2. Double-click it.
3. Windows says **Windows protected your PC** (*Windows beskyttede din pc*), because the file is not signed. Click **More info** (*Flere oplysninger*), then **Run anyway** (*Kør alligevel*).

No **Run anyway** button? Then your company does not let you approve programs yourself. Ask IT to allow it and send them the section [For IT](#for-it).

### 2. Prepare WhatsApp on the iPhone

Note how these settings are now, so you can put them back afterwards.

1. Open **WhatsApp > Settings > Chats > Chat backup**.
2. Set **Auto Backup** to **Off**.
3. Turn off **End-to-end encrypted backup**. While it is on, the chats are not in the iPhone backup.

Keep this order. Otherwise WhatsApp could upload your chats to iCloud without its own protection.

### 3. Back up the iPhone to the PC

1. Install **Apple Devices** from the Microsoft Store, if it is not on the PC, and open it.
2. Connect the iPhone with the cable. Unlock it and tap **Trust** if it asks.
3. Select the iPhone in Apple Devices, then **General**.
4. Choose **Back up all of the data on your iPhone to this computer**.
5. **Encrypt local backup** can be on or off. On is safer, because the backup holds nearly everything on the phone. Write the password down: Apple cannot recover it.
6. Click **Back Up Now**. Keep the iPhone connected until it is done.

### 4. Import the chats

1. Go back to Chat Archive. The backup appears at the bottom of the page by itself.
2. If the backup is encrypted, type its password. This is the password from **Encrypt local backup**, not the iPhone's passcode. It is not saved.
3. Click **Open backup**.

![The import page with an encrypted backup](docs/images/windows-1-backup.png)

4. Tick the chats you want, or click **Select all**. Only the chats you tick are imported.
5. Click **Import**. Keep the app open until it shows how many messages were imported.

![Choosing chats](docs/images/windows-2-chats.png)

### 5. Put the settings back

The app shows what was imported and what to put back.

![The result and the settings to put back](docs/images/windows-3-result.png)

1. In **WhatsApp > Settings > Chats > Chat backup**, turn **End-to-end encrypted backup** on again, if it was on.
2. Then set **Auto Backup** back to what it was.
3. In Apple Devices, under **General**, choose the iCloud backup again, if that is what you had.

### 6. Search

- Type one or more words. You get the chats that have a message with all of them. Capitals and accents do not matter: `rodkal` finds *Rødkål*.
- Click a chat to see the message in the conversation. **Older** and **Newer** go through the hits.
- Narrow the search with the chat menu and the dates. With more than one phone, there is also a phone menu.
- Without a search word you can read whole chats.
- Click a small photo to see it large. Voice messages, videos and documents have **Save a copy**.

![A photo shown large](docs/images/windows-5-photo.png)

| Key | Does |
|---|---|
| Ctrl+F | Go to the search field |
| F3 | Older hit |
| Shift+F3 | Newer hit |
| Esc | Clear the search, or close a photo |

### Getting newer messages

The app does not update by itself. Repeat steps 2 to 5 and start with **Phones > Import again**. Only new and changed messages are added. Messages deleted from the phone since the last import stay in the app.

### Deleting

- **Your chats in the app:** click **Phones**, then **Delete history**. Do this before you delete the app: deleting `Chat.Archive.exe` does not delete the chats.

  ![Deleting a phone's history](docs/images/windows-6-delete.png)

- **The iPhone backup:** in Apple Devices, connect the iPhone, open **General** and click **Manage Backups**. Right-click the backup and choose **Delete**. The messages stay in the app, but photos and other files can no longer be shown.

## If something goes wrong

| What you see | What to do |
|---|---|
| No **Run anyway** button | The PC is managed by your company. Send IT the section [For IT](#for-it) |
| No backup found yet | Check that Apple Devices is done, and that you chose the backup to this computer and not iCloud |
| Not finished yet | Wait for Apple Devices. If it stopped, click **Back Up Now** again |
| The password is not right | Use the password from **Encrypt local backup**. If it is forgotten, that backup cannot be opened. Apple explains [how to make a new one](https://support.apple.com/108313) |
| WhatsApp's chats are not in the backup | Turn off **End-to-end encrypted backup** in WhatsApp and make a new backup |
| Free up space | Delete something on the PC and try again |
| WhatsApp has changed how it stores chats | The app must be updated. Click **Copy error report** and paste it in a [new issue](../../issues/new) |
| The backup could not be read | Make a new backup. If that does not help, click **Copy error report** and paste it in a [new issue](../../issues/new) |
| A photo is no longer in the backup | The backup was deleted or replaced. Make a new one and import again |
| Chat Archive is already open | Look for its window in the taskbar |

The error report holds only error codes, counts and version numbers. It has no messages, names or phone numbers. Issues are public: never post the backup or screenshots of your chats.

## Privacy

- Everything stays on the PC. The app has no code that uses the internet. On Windows, the system does not enforce this. On the Mac it does.
- The iPhone backup is only read, never changed.
- The chats are stored in `%LOCALAPPDATA%\Chat Archive` and are **not encrypted by the app**. The app has no password, so anyone who can use your Windows account can read them. Lock the PC when you leave it.
- A backup that is not encrypted can be read by anyone who gets hold of the PC's files. Delete it when you no longer need the photos.
- Import only phones you are allowed to. The chats also hold other people's messages.

## For IT

| | |
|---|---|
| File | `Chat.Archive.exe`, one file, 64-bit, not signed |
| Rights | Runs as the user. No installation, no administrator, no service, no autostart |
| Reads | `%USERPROFILE%\Apple\MobileSync\Backup` and `%APPDATA%\Apple Computer\MobileSync\Backup` |
| Writes | `%LOCALAPPDATA%\Chat Archive`, .NET's own unpacked files in `%TEMP%\.net`, and copies the user saves |
| Network | No code that uses it. You can block the program in the firewall without losing anything |
| Allow it by | The SHA-256 on the release page. Every new version has a new one |

To check a downloaded file in PowerShell:

```
Get-FileHash "Chat.Archive.exe" -Algorithm SHA256
```

## Mac version

The Mac app does the same. macOS itself blocks it from using the network, and it opens with Touch ID or your Mac's password. There is no download: you build it yourself.

### Build

You need macOS 15 or later on Apple silicon, and Xcode. In Terminal, in the project's folder:

```
scripts/build-app.sh
open "dist/Chat Archive.app"
```

### Use

1. **Connect** the iPhone with a cable, unlock it and tap **Trust** if it asks.
2. **Prepare** WhatsApp as in [step 2 of the Windows guide](#2-prepare-whatsapp-on-the-iphone).
3. **Back up** in Finder: select the iPhone, choose **Back up all of the data on your iPhone to this Mac** and click **Back Up Now**. The first time, the app asks you to choose the backup folder, so it can read it. Click the button and confirm the folder it opens.

![Backing up on the Mac](docs/images/mac-1-backup.png)

4. **Choose chats**. If the backup is encrypted, type the password from **Encrypt local backup**. It is not saved.

![Choosing chats on the Mac](docs/images/mac-2-chats.png)

5. **Put settings back** as the app shows, then search. Click a photo to see it large. Voice messages, videos and documents open from the chat.

![Searching on the Mac](docs/images/mac-3-search.png)

To try the app with invented chats:

```
"dist/Chat Archive.app/Contents/MacOS/ChatArchive" --demo search
```

### Where the data is, and how to delete it

Imported chats are in `~/Library/Containers/local.chat-archive/`. They are not in Time Machine. Photos and other files are shown from the iPhone backup and are not copied.

- One phone: **Phones > Delete history** in the app.
- Everything: quit the app and delete that folder in Finder.
- The iPhone backup: in Finder, select the iPhone and click **Manage Backups**.

## For developers

- `scripts/build-windows.sh` runs on a Mac with the .NET 10 SDK, tests the Windows version and makes `dist/Chat Archive.exe`.
- `windows/ChatArchive.Core` is a port of `Sources/ArchiveCore`. Fix a fault in both.
- Tests use invented data only. Never add a real backup, chat or phone number to this project.
- The rules for changing the code are in [CLAUDE.md](CLAUDE.md), the designs and plans in [docs/superpowers](docs/superpowers).
- The code is under the [MIT licence](LICENSE).
- The licences of the components inside the Windows program are in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

This project is not connected to WhatsApp, Meta or Apple.
