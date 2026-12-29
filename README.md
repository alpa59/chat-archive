# Chat Archive

**Find anything ever written in your WhatsApp chats, on your own computer.** For iPhone, with WhatsApp and WhatsApp Business.

### [Guide for Mac](#guide-for-mac) · [Guide for Windows](#guide-for-windows) · [Download for Windows](../../releases/latest)

> **Runs fully offline.** Chat Archive needs no internet connection and no account, and it sends nothing anywhere. Your chats stay on your computer. You only need the internet to download the app and, on Windows, to get Apple Devices from the Microsoft Store.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/mac-search-dark.png">
  <img alt="Searching chats on a Mac, with the hits marked and a photo in the conversation" src="docs/images/mac-search-light.png">
</picture>

*The Mac app. All names, messages and photos in these pictures are invented.*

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

**iPhone** → **iPhone backup**, made by Apple's own program → **Chat Archive**, which only reads it → **search on your computer**

### Mac and Windows

| | Mac | Windows |
|---|---|---|
| Needs | macOS 15, Apple silicon | Windows 11 |
| Get it | [Build it yourself](#1-build-the-app) | [Download](../../releases/latest) one file, nothing to install |
| Backup made with | Finder | Apple Devices |
| Internet | Not used, and blocked by macOS | Not used by the app |
| Opens with | Touch ID or the Mac's password | No lock of its own |
| Search words marked in the text | Yes | No |
| Voice, video, documents | Open from the chat | Save a copy |

### Good to know first

- **Version 1.0.0 is new.** The Windows program has been tested automatically with invented chats, but not yet with a real iPhone on a real PC. If something fails, please [report it](../../issues/new).
- It does not work with Android.
- WhatsApp can change how it stores chats. The app then says so and imports nothing, until it is updated.

## Contents

- [Guide for Mac](#guide-for-mac): [build](#1-build-the-app), [prepare](#2-connect-and-prepare), [back up](#3-back-up-in-finder), [import](#4-choose-chats), [search](#6-search-on-the-mac)
- [Guide for Windows](#guide-for-windows): [download](#1-download-and-open-the-app), [prepare](#2-prepare-whatsapp-on-the-iphone), [back up](#3-back-up-the-iphone-to-the-pc), [import](#4-import-the-chats), [search](#6-search)
- [If something goes wrong](#if-something-goes-wrong)
- [Privacy](#privacy)
- [For IT](#for-it)
- [For developers](#for-developers)

## Guide for Mac

You need:

- a Mac with Apple silicon, macOS 15 or later and Xcode from the App Store
- your iPhone, its cable and its passcode
- free space on the Mac for a full iPhone backup, which can be many gigabytes

The first backup can take an hour or more. The rest takes a few minutes.

### 1. Build the app

There is no download for the Mac. You build the app once:

1. On this page, click **Code**, then **Download ZIP**, and open the ZIP file.
2. Open Terminal, type `cd ` with a space after it, drag the unzipped folder into the window and press Return.
3. Paste this and press Return:

```
scripts/build-app.sh
open "dist/Chat Archive.app"
```

You can then move `Chat Archive.app` from the folder `dist` to Applications. To look around first with invented chats, run this:

```
"dist/Chat Archive.app/Contents/MacOS/ChatArchive" --demo search
```

### 2. Connect and prepare

1. Open Chat Archive. Connect the iPhone with the cable, unlock it and tap **Trust** if it asks.
2. On the iPhone, note how the backup settings in WhatsApp are now. Then change them in the order the app shows, and click **Done**.

![Preparing WhatsApp](docs/images/mac-1-prepare.png)

### 3. Back up in Finder

1. Select the iPhone in Finder.
2. Choose **Back up all of the data on your iPhone to this Mac**.
3. **Encrypt local backup** can be on or off. On is safer, because the backup holds nearly everything on the phone. Write the password down: Apple cannot recover it.
4. Click **Back Up Now**.
5. The first time, click **Choose backup folder** in Chat Archive and confirm the folder it opens. The app goes on by itself when the backup is done.

![Backing up](docs/images/mac-2-backup.png)

### 4. Choose chats

If the backup is encrypted, type the password from **Encrypt local backup**. It is not saved. Then tick the chats you want and click **Import**. If the phone has both WhatsApp and WhatsApp Business, each has its own **Select all** and **Select none**.

![Choosing chats](docs/images/mac-3-chats.png)

### 5. Put the settings back

The app shows what was imported and what to put back.

![The result and the settings to put back](docs/images/mac-4-result.png)

### 6. Search on the Mac

- Type one or more words. You get the chats that have a message with all of them, and the words are marked in the text.
- **Previous** and **Next** go through the hits, or use ⌘G and ⇧⌘G.
- Narrow the search by chat and date, and by phone when there is more than one.
- Click a photo to see it large. Voice messages, videos and documents open from the chat.
- A reply shows the message it answers, and a message shows who answered it. Click either line to go to the other. Forwarded, edited and starred messages are marked.
- Reactions, poll votes, shared contacts, places and calls are shown as text in the chat.
- **Status updates** and **Messages without a chat** are at the end of the list when you choose chats. Tick them to include them.
- In a group, click **Members** to see names and phone numbers.
- Chats imported with an earlier version get all of this when you import them again.
- For newer messages, choose **Phones > Import again**.

### Where the chats are, and how to delete them

Imported chats are in `~/Library/Containers/local.chat-archive/`. They are not in Time Machine. Photos and other files are shown from the iPhone backup and are not copied.

- One phone: **Phones > Delete history** in the app.
- Everything: quit the app and delete that folder in Finder.
- The iPhone backup: in Finder, select the iPhone and click **Manage Backups**. The messages stay in the app, but photos and other files can no longer be shown.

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

4. Tick the chats you want, or click **Select all**. If the phone has both WhatsApp and WhatsApp Business, each has its own **Select all** and **Select none**. Only the chats you tick are imported.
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
- A reply shows the message it answers, and a message shows who answered it. Click either line to go to the other. Forwarded, edited and starred messages are marked.
- Reactions, poll votes, shared contacts, places and calls are shown as text in the chat.
- **Status updates** and **Messages without a chat** are at the end of the list when you choose chats. Tick them to include them.
- In a group, click **Members** to see names and phone numbers.
- Chats imported with an earlier version get all of this when you import them again.

![Searching on Windows](docs/images/windows-4-search.png)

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

The names are from Windows. On the Mac, Finder takes the place of Apple Devices.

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

- Everything stays on your computer. The app has no code that uses the internet. On the Mac, macOS also blocks it. Windows does not enforce this.
- The iPhone backup is only read, never changed.
- The app does not encrypt the imported chats itself. On the Mac it asks for Touch ID or your password when it opens. **On Windows it has no lock:** the chats are in `%LOCALAPPDATA%\Chat Archive`, and anyone who can use your Windows account can read them.
- A backup that is not encrypted can be read by anyone who gets hold of the computer's files. Delete it when you no longer need the photos.
- Import only phones you are allowed to. The chats also hold other people's messages.

## For IT

About the Windows program.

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

## For developers

- `scripts/build-windows.sh` runs on a Mac with the .NET 10 SDK, tests the Windows version and makes `dist/Chat Archive.exe`.
- `windows/ChatArchive.Core` is a port of `Sources/ArchiveCore`. Fix a fault in both.
- Tests use invented data only. Never add a real backup, chat or phone number to this project.
- The rules for changing the code are in [CLAUDE.md](CLAUDE.md), the designs and plans in [docs/superpowers](docs/superpowers).
- The code is under the [MIT licence](LICENSE).
- The licences of the components inside the Windows program are in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

This project is not connected to WhatsApp, Meta or Apple.
