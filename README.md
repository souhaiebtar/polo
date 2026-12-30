# Polo File Manager (fork)

> **This is a fork** of the original
> [Polo File Manager](https://github.com/teejee2008/polo) by Tony George
> ([teejee2008](https://github.com/teejee2008)), maintained by
> [souhaiebtar](https://github.com/souhaiebtar) at
> [souhaiebtar/polo](https://github.com/souhaiebtar/polo).
>
> This fork adds Debian 13 (trixie) packaging and CI, bundled plugins
> (`polo-image`, `polo-pdf`, `polo-iso`, `polo-yt`, `polo-clamav`), drag and
> drop fixes, and performance improvements.
>
> - Fork: https://github.com/souhaiebtar/polo
> - Original project (upstream): https://github.com/teejee2008/polo

## Polo File Manager

Polo is a modern, light-weight file manager for Linux with support for multiple panes and tabs; support for archives, and much more.

## **Features**

- **Multiple Panes** - Single-pane, dual-pane (vertical or horizontal split) and quad-pane layouts. Supports multiple tabs in each pane. Each tab has an embedded terminal which can be toggled with the F4 key.
- **Multiple Views** - List view, Icon view, Tiled view and Media view.
- **Device Manager** - Devices popup displays list of connected devices with options to mount and unmount. Supports locking/unlocking LUKS encrypted devices.
- **Archive Support** - Support for browsing archives as normal folders. Supports creation of archives in multiple formats with advanced compression settings.
- **PDF Actions** - Actions in right-click menu: Split and Merge pages, Add or Remove Password, Rotate, etc.
- **ISO Actions** - Actions in right-click menu: Mount, Boot in VM, Write to USB
- **Image Actions** - Actions in right-click menu: Rotate, Resize, Reduce Quality, Optimize PNG, Convert to other formats, Boot or Reduce Colors, etc.
- **Checksum & Hashing** - Actions in right-click menu to generate MD5, SHA1, SHA2-256 ad SHA2-512 checksums for file and folders. Double-click on files with  **.md5, .sha1, .sha2, .sha256, .sha512** extensions to verify.
- **Video Downloads** - Paste URLs from YouTube and other video websites in a folder to download video files. Integrates with youtube-dl utility.
- **Bulk Rename** - Rename multiple files at once with find/replace (plain or regular expression), case changes, numbering and extension changes, with a live preview and conflict detection.
- **Quick Look** - Press Space to preview the selected file or folder: images, text and code, the first page of PDF files, media thumbnails and folder contents. Arrow keys browse the folder.
- **Find Duplicates** - Find files with identical content among the selected files and folders (size grouping, then MD5 confirmation), with one-click move to trash or delete of the extra copies.
- **Recent & Starred** - Sidebar places listing recently visited folders and files you starred; Star/Remove Star in the context menu.
- **Search & Saved Searches** - Search files under a folder by name (plain text, `*`/`?` wildcards or `/regex/`) or by content, with results in a virtual folder; searches can be saved and reopened from Tools > Saved Searches (Ctrl+F).
- **Undo & Redo** - Undo/redo (Ctrl+Z / Ctrl+Shift+Z) for renames and moves to trash.
- **Custom Actions** - User-defined commands in `~/.local/share/polo/actions/*.action` appear in the context menu "Custom Actions" submenu.
- **Folder Synchronize** - Compare two folders (current and opposite pane) with rsync and sync the chosen direction, optionally mirroring (delete extra files).
- **Git Status** - A Git column shows the working tree status (M, A, D, R, ?, U) of files inside a git repository.
- **Per-folder View** - View mode and sort order are remembered for each folder.
- **Terminal as Root** - Open a root terminal in a folder from its context menu.
- **Patterns** - The select/filter bar accepts `*`/`?` wildcards and `/regex/` patterns.

## Screenshots

*Single-pane layout with Sidebar and IconView*

![](src/share/polo/images/polo_layout_single_icons.png)

*Single-pane layout with Sidebar and ListView*

![](src/share/polo/images/polo_layout_single_list.png)

*Dual-pane layout with IconView*

![](src/share/polo/images/polo_layout_dual_icons.png)

*Dual-pane layout with ListView*

![](src/share/polo/images/polo_layout_dual_list.png)

*Options for creating archives - Supports all encoder options, encryption, and split archives*

![](images/polo_compress.png)![](images/polo_compress_expanded.png)   
![](images/polo_compress_progress.png)

*Support for browsing cloud storage accounts*

![](images/cloud_storage.png)


## Installation

PPA and DEB files are available for Ubuntu and Ubuntu-based distributions. Binary installers are available for all Linux distributions.

**[Installation](https://github.com/teejee2008/polo/wiki/Installation)**

## Plugins

The former donation plugins are bundled with this fork and installed by the package:

- `polo-pdf` — PDF actions (split, merge, password, compress, uncompress, remove colours, rotate, optimize) using qpdf and ghostscript
- `polo-iso` — Write ISO files to USB devices
- `polo-yt` — Video downloads using yt-dlp (or youtube-dl)
- `polo-clamav` — Malware scanning and quarantine using ClamAV
- `polo-image` — Image actions (optimize PNG, reduce JPEG, resize, rotate, convert, colour adjustments)

[**Original Donation Features**](https://github.com/teejee2008/polo/wiki/Donation-Features)

**PayPal** ~ If you find this application useful and wish to say thanks, you can buy me a coffee by making a one-time donation with Paypal. 

[![](https://upload.wikimedia.org/wikipedia/commons/b/b5/PayPal.svg)](https://www.paypal.com/cgi-bin/webscr?business=teejeetech@gmail.com&cmd=_xclick&currency_code=USD&amount=10&item_name=Polo%20Donation)  

**Patreon** ~ You can also sign up as a sponsor on Patreon.com. As a patron you will get access to beta releases of new applications that I'm working on. You will also get news and updates about new features that are not published elsewhere.

[![](https://2.bp.blogspot.com/-DNeWEUF2INM/WINUBAXAKUI/AAAAAAAAFmw/fTckfRrryy88pLyQGk5lJV0F0ESXeKrXwCLcB/s200/patreon.png)](https://www.patreon.com/bePatron?u=3059450)

**Bitcoin** ~ You can send bitcoins at this address or by scanning the QR code below:

```1Js5vfgmwKew4byF9unWacwAjBQVvZ3Fev```

![](https://4.bp.blogspot.com/-9hMyCacf0nc/WQ1p3dcdtwI/AAAAAAAAGgA/WC-4gbGFl7skTjNRZbl99EBsXeYfZDqpgCLcB/s1600/polo.png)