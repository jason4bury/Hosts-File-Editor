<p align="center">
  <img src="assets/Hosts-File-Editor.png" alt="Hosts File Editor icon" width="128">
</p>

# Hosts File Editor

View and edit the Windows hosts file safely: switch entries on and off, block sites, backups.

![Version](https://img.shields.io/badge/version-v1.05-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Hosts-File-Editor)

## ✨ Features

Hosts File Editor is a PowerShell/WPF tool that shows the Windows hosts file as a list you can work with, instead of a text file you have to open in Notepad as administrator.

- **Entries list**: each address with its site names and note. A tick box switches an entry on or off (off keeps it in the file with a `#` in front). Find (with a Clear button) shows only the entries with the words you type.
- **Add, edit and remove** entries, with quick buttons for *Block (0.0.0.0)* and *This PC (127.0.0.1)*.
- **Block sites...**: paste a list of sites or whole web addresses; each is sent to `0.0.0.0`, with the `www.` version too if you like. Sites already blocked aren't added twice.
- **Problems marked**: addresses that aren't IP addresses and names that can't be site names in red; a name that an earlier entry already sends somewhere (so the later one does nothing) in amber.
- **Entries that shouldn't be there**: a well-known site (Google, Microsoft, PayPal ...) sent somewhere other than its own address, or Windows Update or a security company's site blocked, is marked: that's how harmful programs use the hosts file.
- **Check entries**: pings each device on your network (is it still there?) asks the internet where each site really lives (is the entry out of date?) and matches entries left by programs (Docker, Adobe ...) with the programs still installed.
- **As text**: the whole file, notes and all, for editing by hand. Edits there show in the list and the other way round.
- **Safe saving**: nothing changes until you press **Save**. Windows asks for permission once, a backup of the file as it was is kept first, and the DNS cache is cleared so the change is used straight away. It warns if something else changed the file in the meantime.
- **Backups**: the last 50 versions, each viewable, and **Use this backup** to put one back. **Windows' original** puts back the file a new Windows starts with.
- Notes and blank lines in the file are kept exactly as they are. Light and dark looks, Help and an About box.

## 🖼️ Screenshots

![Hosts File Editor: the entries list](docs/screenshots/main-window.png)

Blocking several sites at once:

![Block sites](docs/screenshots/block-sites.png)

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- Administrator rights to save (Windows asks each time you save). Looking and editing don't need them.

## 📦 Installation

1. Download `Hosts-File-Editor-v1.05.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Hosts File Editor.cmd** in the unzipped folder. It makes a **Hosts File Editor** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Hosts File Editor.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry, runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Hosts File Editor v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\Hosts File Editor.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

## 🚀 Usage

1. Start Hosts File Editor (the shortcut, the Start menu, or **Hosts File Editor.cmd**).
2. Tick or untick entries, **Add entry**, **Block sites...**, or change the file on **As text**.
3. Press **Save** and say yes to Windows' prompt. A browser that's already open may need closing and opening again to notice.

**Made a mistake?** Open **Backups**, pick the one from before, press **Use this backup**, then **Save**.

Some security programs (Windows Security among them) won't let the hosts file send Microsoft's own sites elsewhere and put those lines back; Hosts File Editor tells you if the file changes straight after saving.

## ⚙️ Configuration

**Where settings live:** everything Hosts File Editor stores is in `%APPDATA%\Hosts File Editor\`. It stays on your PC and is never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch it.

- `Backups\`: the hosts file as it was before each save (the newest 50), unless you choose another folder with **Change...** on the Backups tab. Another drive, a NAS or a USB stick is best, so the backups survive a fresh Windows.
- `settings.json`: the look and the backups folder.
- `Hosts File Editor.log`: what was saved, and anything that went wrong.

To try it out on a copy instead of the real file, set the environment variable `HOSTS_FILE_EDITOR_PATH` to another file before starting it.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic).