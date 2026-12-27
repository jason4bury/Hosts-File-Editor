# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.08] - 2026-12-27

### Changed
- **Help** has a new look, like Download Queue Board's: buttons along the top for each topic (Getting started, Checking, Saving and backups and More), a big title for the page, headings in the app's colour, and lists with bullets and numbers so the steps are easier to follow. The wording is the same, just grouped into pages.

## [1.07] - 2026-12-26

### Changed
- Easier-to-see scrollbars in the light look: the scrollbar handle is now a darker shade, so it stands out from the window behind it. The dark look is unchanged.

## [1.06] - 2026-12-26

### Fixed
- If the DNS cache can't be cleared after saving, the app now writes a line about it in its log instead of saying nothing.

## [1.05] - 2026-12-25

### Added
- **Clear** button beside the Find box (Esc does the same).

## [1.04] - 2026-12-25

### Changed
- **Help** now names every button: Block (0.0.0.0) and This PC (127.0.0.1) in the entry window.

## [1.03] - 2026-12-13

### Changed
- Choosing a folder now opens Windows' own Explorer-style folder window (Quick access, search, New folder and a Select Folder button) instead of the old "Browse For Folder" tree. It still opens on the folder already set, or the nearest one above it that still exists.

## [1.02] - 2026-12-07

### Fixed
- The taskbar and title bar icon is sharp and full size: Windows now gets every size of the icon, not just the small one.

## [1.01] - 2026-12-04

### Changed
- Help names Read again, Open folder and Delete backup.

## [1.00] - 2026-11-30
First release.

### Added
- The hosts file as a list of entries: switch each on or off, find, add, edit and remove.
- Block sites: paste sites or web addresses, each sent to 0.0.0.0 (with the www. version too).
- Problems marked: addresses that aren't IP addresses, names that can't be site names, and names an earlier entry already uses.
- Entries that look like a harmful program's work marked; Check entries pings devices on the network and compares sites with their real internet address, and finds entries for programs that are no longer installed.
- As text: the whole file for editing by hand; notes and blank lines kept as they are.
- Save with one Windows permission prompt, a backup kept first and the DNS cache cleared; a warning if something else changed the file.
- Backups of the last 50 versions, in a folder you can choose (another drive or a NAS survives a fresh Windows), Use this backup, and Windows' original file; light and dark looks, Help and an About box.
