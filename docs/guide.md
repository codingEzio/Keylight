# Keylight

[简体中文](../README.zh-CN.md) · [繁體中文](../README.zh-TW.md)

A small native macOS launcher for apps and local commands. Press ⌘ Space, type, and press Return. If the shortcut is unavailable, open Keylight again from Finder to reach search and settings. Change the shortcut, search theme, app folders and exclusions in Settings. The default folders include /Applications, /System/Applications, ~/Applications, and ~/Applications/Chrome Apps.localized. Missing default personal app folders are skipped and will be scanned when they are created. Keylight watches configured app and command folders and refreshes when they change; Press ⌘R in search or use Refresh Apps in Settings to rescan manually. Press ⌘Q in search or use Quit Keylight in Settings to quit. Four search themes follow the system light/dark appearance and change both appearance and typography. Press ⌘, in the search window to open Settings. Use the arrow keys or click once to select a result; press Return or click it again to open it. Press ⌘M to exclude the selected app and move to the next result; ⌘Z undoes the most recent action, including exclusions and text edits. In App aliases, select an app and add or remove alternative search terms. Exclusions are per app; app bundles are not searched internally.

Search shows the **Parallels** source label next to the app name for shared Windows apps from Parallels Desktop.

Search also matches letters in order, so `clc` finds Calculator; `cal` initially prioritizes the macOS Calendar app. When an app opens successfully from a search result, Keylight learns from recent choices for that search and ranks them ahead of ordinary matches. Case, accents and character width are normalized. A short rolling history adapts when your choices change. Learning is local, limited to 100 searches and eight recent app openings per search, and does not include commands. Queries over 128 UTF-8 bytes and app paths over 1,024 bytes are not recorded. Reset it in Settings or with `keylight config learning reset`; this leaves aliases and other settings intact and restores the initial Calendar priority. Learning is stored separately in `~/Library/Application Support/Keylight/config.json.search-history.json` and is not included in settings exports; with `KEYLIGHT_CONFIG`, it sits beside that configuration file.

## Local development requests

Type `add` or `proj` then Space, Tab or Return and choose a project. `ADD`
shows that project's pending requests and a New request action. Select an
existing request to read it and append text; Return saves the addition to the
same file. New request creates another file. Select a request and press
⌘Return, or use Start chat, to consume it with its saved folder and
presets. Any new text is saved before sending. No request runs automatically.
`PROJ` writes and sends a one-off request directly.

The command and project are editable chips in the same launcher. All states
reuse its results area, fixed frame, and Liquid Glass, Cyberpunk 2077, Windows
XP or Nothing shell. Hints use the placeholder. Use arrows and Return, or click
a row. Escape goes back; empty input also supports Backspace. Shift Return
inserts a line break while editing.

Keylight checks configured project directories on this Mac when you enter
`ADD` or `PROJ`. Each existing directory is one project, named after its
folder. The list starts empty. Use Settings → Requests → Projects to add or
remove individual directories. The project list does not use the network.
Pin projects and use the up action to order them. Configure a private queue
folder to save requests. Sending requires a compatible signed-in ChatGPT
desktop app. Model, reasoning effort and permission presets default to
`gpt-6.1-terra`, `high` and `Development`.

Chat launch uses the installed desktop app's bundled app-server to prepare an
empty thread, then its local IPC to apply settings and submit through the
desktop owner. The project name and first line of the request are used as the chat title. The desktop handles the AI run, approvals and further messages.
This IPC is an internal desktop interface and may need updating after an app
upgrade. An unavailable connection keeps the saved request and reports an
error. A lost send acknowledgement is marked unconfirmed; open that chat to
check it before creating another request. Automatic retries never resend it.
Use New request after reviewing an unconfirmed send; its saved files remain.
Verified with ChatGPT desktop 26.1103.60933 and its bundled CLI 0.166.0.

`ADD` stores files at `<queue>/<project-id>/request-YYMMDDatHHMMSS-xxxx.md`;
`xxxx` is four random lowercase letters, with collision checks. Unsafe project
IDs use a stable hashed directory name. A versioned header preserves the ID,
creation timestamp with timezone, project ID/name/path, model, reasoning effort
and permission preset. Appending keeps the original header and text, adding
new text after a blank line. The total text limit is 1 MB. Files use mode 0600
and directories use 0700; saves synchronize and read back before acknowledgment.
Restart retries reuse the request or append once; conflicting content keeps
the original and asks you to reload.

Pending requests are grouped by project and exact checkout. Existing
`<local-date>_<time>-<UUID>/request.md` files remain readable. `PROJ` retains
that one-off layout. New pool files use `<filename>.chat.json` receipts;
legacy files use `chat.json`. A confirmed desktop turn marks a request consumed
and removes it from the pending list, while preserving its file and receipt.
This means accepted for execution, not that the AI finished its work. An
unconfirmed send remains visible for review and cannot be appended or resent.
Continue chatting in the opened ChatGPT chat. Keep the queue in a private,
trusted directory outside public source control. There is no automatic queue
execution, cleanup or synchronization.

The picker also checks directories when explicitly refreshed. Drafts are saved
when leaving the flow and before a submission. Existing queued requests remain
available under their exact checkout path when it is configured. Drafts and
queue contents stay outside settings exports.

```sh
keylight config requests directories "$HOME/Projects/Example"
keylight config requests queue "$HOME/Keylight Requests"
keylight config requests model gpt-6.1-terra
keylight config requests effort high
keylight config requests permissions Development
keylight config requests pins 'PROJECT_ID_FROM_LIST'
keylight projects refresh
keylight projects list
keylight request add 'Investigate the startup error'
keylight request add --project "$HOME/Projects/Example" 'Fix keyboard navigation'
keylight request list
keylight request append /absolute/path/from/receipt.md 'Also check empty input'
```

The CLI's optional `--project` remains available for existing capture scripts;
the native `ADD` flow always chooses a project first.

Recheck with `sh Tests/requests_smoke.sh` and
`python3 Tests/requests_cli_smoke.py`, `sh Tests/request_pool_smoke.sh`,
`sh Tests/chat_launch_smoke.sh` and `sh Tests/request_draft_smoke.sh`;
all use disposable local data.

## Command line

After building, run `dist/Keylight.app/Contents/MacOS/Keylight --help`. To use the shorter `keylight` command below, add a symlink to that executable in a directory on your `PATH`. CLI commands do not show a window:

```sh
keylight --help
keylight search calendar
keylight apps all
keylight apps background
keylight apps installers
keylight run "Toggle Dark Mode"
keylight config show
keylight config theme Nothing
keylight config shortcut '⌘' Space
keylight config folder add "$HOME/Applications"
keylight config exclude add /Applications/Example.app
keylight config alias add /Applications/Ghostty.app term
keylight config alias remove /Applications/Ghostty.app term
keylight config learning reset
keylight config icons Original   # or System
keylight config scripts "$HOME/Commands"
keylight config export "$HOME/Keylight.json"
keylight config import "$HOME/Keylight.json"
```

App icons default to Original: Keylight loads an app’s bundled .icns or declared asset-catalog icon, using available light/dark appearances instead of Clear. If neither original is available, it falls back to the system icon. Choose System to follow the system icon style. Settings provides a searchable per-app visibility list. Background preview uses the app’s `LSBackgroundOnly` metadata, not the agent/menu-bar flag; installer preview is a name-based suggestion and may be incomplete. Selecting a preview never changes exclusions: use an app’s switch to hide or restore it. `keylight apps` offers the same read-only previews. Only executable regular files directly inside the selected commands folder appear. Commands run with your account's access. Import validates the complete JSON before replacing the settings and never executes a command. Settings are local at `~/Library/Application Support/Keylight/config.json`; `KEYLIGHT_CONFIG` overrides that path for isolated CLI use. Do not share an export without checking its local paths. Settings and learning saves use POSIX mode `0600`. Their directory must be owned by the current user, not writable by others, and have no ACL; a temporary file with an ACL is rejected before data is written. Existing files retain their permissions until the next successful save. Keep ancestor directories trusted. Exported files are separate and their permissions depend on the destination.

## Build and permissions

Requires macOS 26+ and Swift 6.2+ and Homebrew webp (install with `brew install webp`, or set `WEBP_PREFIX` to a compatible installation with static libwebp and libsharpyuv archives and COPYING). The app links the encoder statically and includes its license. Run `scripts/build.sh` to stage `dist/Keylight.app` (this does not install the app or CLI); `KEYLIGHT_SIGN_IDENTITY` selects a signing identity (default: ad hoc). `KEYLIGHT_SWIFTPM_NO_SANDBOX=1` is available for environments that cannot create a nested SwiftPM sandbox. Run `python3 Tests/cli_smoke.py`, `Tests/asset_icon_smoke.sh`, `Tests/first_run_smoke.sh`, `Tests/folder_watch_smoke.sh`, `Tests/search_learning_smoke.sh`, and `Tests/search_launch_smoke.sh` after building. The launch test opens a temporary windowless fixture app and requires a macOS GUI session.

Global shortcuts use Carbon and do not need Accessibility access. If ⌘ Space is already in use, change the other shortcut in System Settings or choose another combination in Keylight. Toggle Dark Mode uses System Events and may ask for Automation permission when first run. Other commands may require their own permissions. Configuration stays on this Mac.

Doto font: [Google Fonts source](https://github.com/google/fonts/tree/9710da1eacb3be272583c3224dcb70f9da6eadbb/ofl/doto), bundled in `Resources/Doto.ttf` (SHA-256 `6f4fe7d37853b91df3698daa84cde2dbe1c9695d88c986e6510134910337d426`), SIL Open Font License 1.1 in `Resources/Doto-OFL.txt`. No network is needed at runtime.

Keylight source is licensed under [GPL-3.0-only](../LICENSE). The bundled Doto font remains under SIL OFL 1.1.

App icon: generated with OpenAI image generation and stored as `Assets/Keylight.png`.

## System Settings shortcuts

Search for Displays, Wallpaper, or Login Items & Extensions (also searchable as startup) to open that pane directly. Search for Default Web Browser or Menu Bar App Visibility to open the corresponding control in System Settings; choose the setting yourself.

Search for Accessibility to open the Accessibility page in System Settings. It does not require Accessibility access; choose the setting inside System Settings yourself.

The browser and menu-bar controls require Accessibility access so Keylight can open them. The launcher may prompt once; allow Keylight in System Settings → Privacy & Security → Accessibility, then run the shortcut again. The CLI reports an error when it lacks access. If Keylight cannot locate a control, open it manually in System Settings. Global shortcuts and the other Settings destinations do not require this access. Availability, anchor behavior and control names depend on macOS.

## Clipboard history

Clipboard recording is off on a fresh installation and after upgrading from a version without this setting. Enable it in Settings → General → Record clipboard history (or `keylight config clipboard on`); `off` stops future capture without deleting existing history. Enabling does not capture the clipboard value copied before opt-in. Type `clip` in the launcher to show history.

Type to search full text or image filenames. Space-separated words match in any order. Filter by text or images. Escape clears a query, then returns to the launcher. Click or use ↑↓ to select. Press ⌘C, use the copy icon or right-click and choose Copy to stay in history. A selection inside the search field takes precedence for ⌘C. Double-click or press Return to copy and close. Paste with ⌘V.

Recording includes text and static images, including local image file references and HEIC. Images are converted to sRGB WebP at lossy quality 60. Original metadata and HDR are not preserved. Names use UTC `yyyyMMdd-HHmmss-ffffff-XXXXX.webp` with microseconds and five random uppercase letters or digits. Copying back supplies PNG pixels, not a path. Keep original files separately. GIFs, animated sources, movies and common concealed/transient types are skipped when identifiable. A flattened still supplied by another app can be indistinguishable from a photo. Image inputs are limited to 64 megapixels and 16,383 pixels per side. Referenced files are read asynchronously with a 128 MB input limit.

Storage is private to the current user. Its 2,000,000,000-byte budget counts the history directory and all its files using the larger of allocated and logical sizes; space is reserved for a new item and oldest Keylight records are removed when needed. Filesystem-internal metadata outside those measured objects is not included. Only Keylight's own record filenames are removed. A dismissible launcher notice reports removal. Up to 16 observed copies and 64 MB can wait for disk; overflow and failed saves are reported. Each text item is limited to 16 MB. macOS exposes only the current clipboard, not earlier values overwritten between polls; Keylight checks ten times per second but cannot recover or detect every missed item; a change in pasteboard ownership does not identify how many user copy actions occurred. History files are in `~/Library/Application Support/Keylight/Clipboard/`. Clipboard contents may include sensitive text, including passwords from apps that do not mark them as concealed; they are stored unencrypted in the user account.

## Recent commands

The first results row shows recent commands and searches used to open results. Press Down to select the row, Left or Right to choose, and Return to restore a term. Press Down again to move into results. The most recent 50 distinct terms are saved locally; existing learned app searches appear until newer terms replace them. `clip` opens its history when restored. Unsubmitted input is not saved.

## Empty Trash

Search `emp` or “Empty Trash” to find the command alongside other matches; select it and press Return to open the confirmation. Finder is queried to show whether Trash is empty; if it cannot be checked the confirmation remains available. Only a mouse press and release on “Yes, empty Trash” starts the Finder command; Return and Space do not confirm. “No” returns to search. macOS may request permission for Keylight to control Finder when checking Trash. Errors remain visible; no deletion is performed merely by typing the command.

Run `sh Tests/clipboard_smoke.sh` and `sh Tests/trash_safety_smoke.sh` for isolated clipboard and Trash confirmation checks. They use synthetic data and never empty the real Trash.
