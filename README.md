# Shellter

A macOS terminal with vertical tabs, grouped by project. Built on libghostty.

- Tabs are grouped by Git root (or the working directory).
- Each tab shows an icon: the favicon of a dev server that the tab started,
  else an icon file from the project directory, else a colored initial.
- Status per tab: a spinner while a program works (OSC 9;4 progress, or an
  animated spinner in the title), a bell when it wants input (BEL, OSC 9/777
  notification, or work finished while the tab was not visible).
- Programs can also report their status with OSC 7501 (the program status
  protocol): `working`, `done`, `blocked` (for permission, a question or a login)
  and `error`. A blocked or failed tab keeps its symbol until the program reports
  something else or ends. The message of the report is the symbol's tooltip.
- Each project shows uncommitted changes (`±3`) and
  commits that are not pushed (`↑2`). The tooltip lists the files.
- A click on a project header collapses the project. The header then shows a
  chevron, the most urgent status of its tabs and the Git status of all its
  worktrees. ⌘J still finds its tabs.
- Settings → Window → Project order: Manual (drag the project headers),
  Alphabetical, or Today first. With Today first, the projects you worked on today
  (since 4:00) are at the top, under "Today"; the others follow under "Other", which
  collapses as a whole. Both parts are in alphabetical order, so a project only moves
  when you start to work on it, and never while the pointer is over the sidebar.
- ⌘D marks a tab to read later, for an answer that you want to read when you
  have time. Unlike the bell, the bookmark stays when you look at the tab. It goes
  when you press Return in the tab (you answered), or ⌘D again. The activity list (⇧⌘J) shows the marked tabs in its own
  section; ⌫ or Done removes the mark there.
- While Shellter is in the background, macOS shows a notification when a tab
  waits for you, fails or is done. A click opens the tab.
- Shellter knows the coding agents Claude Code, Codex, OpenCode, Pi and
  Antigravity: each gets its logo in the sidebar, the menu items New Session
  and Branch Session, and starts again where it was after a reboot. Add other
  agents in Settings → Agents: a name, the name of the program, and the
  commands that start and resume it.
- Inline images: coding agents can show charts and diagrams in their replies, in the
  terminal's font and colors. `Shellter --mcp` is an MCP server with the tool
  `render_inline`: the agent passes HTML, Shellter renders it and answers with a block
  (the marker `shellter://<id>`, blank lines, `shellter:end`). The agent puts the block
  into its reply, and the image shows over it, pinned to the text. Settings → Agents →
  Inline Images registers the server with Claude Code, Codex, OpenCode, Pi and
  Antigravity, and allows the tool where the agent asks before a tool call. Outside a
  Shellter tab the server offers no tool.
- Tabs and their directories persist across restarts.
- Processes survive a restart of Shellter: each tab runs in a
  [zmx](https://github.com/neurosnap/zmx) session. When Shellter starts again,
  the tab attaches and zmx restores screen and scrollback. Closing a tab ends
  its session. (A reboot ends all sessions; the tabs then start new shells.)

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/fgnass/shellter/main/install.sh | sh
```

Installs the latest release into `~/Applications` (Apple silicon). Run it again to
update; the shells in the tabs keep running during the update.

Shellter checks GitHub for a new release once a day (Settings → Window → Updates,
or Shellter → Check for Updates…). A button at the bottom of the sidebar then
installs it: the app runs the bundled `install.sh` with `SHELLTER_APP` (the app to
replace) and `SHELLTER_QUIT_PID` (the app quits with SIGTERM after the download
passed its checks).

Releases: release-please keeps a release pull request up to date from the commit
messages (`fix:` patch, `feat:` minor). Merging it tags the release, and the
workflow attaches `Shellter.zip`. `./scripts/build.sh release` builds the same zip
locally.

## Build

Requirements: Xcode, Zig 0.17+ (`brew install zig`), XcodeGen, and the Metal
toolchain (`xcodebuild -downloadComponent MetalToolchain`).

```sh
git submodule update --init
./scripts/build-ghostty.sh   # builds GhosttyKit.xcframework (slow, once)
./scripts/build-zmx.sh       # builds the bundled zmx (once)
./scripts/build.sh           # builds Shellter.app, prints its path
./scripts/restart.sh         # builds, quits the running Debug build, starts it again
./scripts/test.sh            # logic tests (agent detection, quoting, reordering, colors)
```

### Ghostty

`vendor/ghostty` is a submodule at a commit of upstream Ghostty. Shellter's own
changes to it are in `patches/ghostty-*.patch`: `build-ghostty.sh` applies them
for the build and takes them back afterwards. Today there are two:
`ghostty-program-status.patch` passes OSC 7501 reports to the app (libghostty parses
them, but its app API drops them), and `ghostty-inline-images.patch` adds a C API that
stores images and places them at `shellter://<id>` markers on screen (Kitty graphics
placements, pinned to the marker's cell).

To update Ghostty: check out the new commit in `vendor/ghostty`, run
`./scripts/build-ghostty.sh` (it stops if a patch no longer applies), build, test,
and commit the submodule. To change a patch: apply it in `vendor/ghostty`, edit,
then `git -C vendor/ghostty diff > patches/<name>.patch` and check out the
submodule's files again.

## Fonts and themes

Settings (⌘,) has a font list and a theme list with a live preview.

- 12 bundled font families (OFL-1.1 / MIT), registered for Shellter only:
  JetBrains Mono, Fira Code, Cascadia Code, Iosevka, Monaspace (5 styles),
  Geist Mono, Maple Mono, Victor Mono, Commit Mono, IBM Plex Mono,
  Source Code Pro, Hack. `scripts/fetch-fonts.sh` downloads them.
  Installed monospaced fonts are listed too.
- Nerd Font icons work with every font (libghostty embeds the symbols).
- Themes: the 450+ themes that ship with Ghostty, the themes of installed
  editors (VS Code, Cursor, VSCodium, Windsurf), and imported files
  (`.itermcolors`, VS Code theme `.json`, Ghostty theme files).
- "Same as VS Code" follows the editor's `workbench.colorTheme` (and the
  preferred light/dark themes when `window.autoDetectColorScheme` is on).
- Window: the sidebar uses the terminal background color (or the translucent
  macOS sidebar material). Background opacity and blur make the window
  see-through, like Ghostty (`background-opacity`, `background-blur`). Dark
  glass also darkens what is behind the window.

## Configuration

Config files, in load order (later files win):

1. Shellter defaults (`Resources/defaults.config`)
2. Your Ghostty config (`~/.config/ghostty/config`)
3. Choices from the Settings window
   (`~/Library/Application Support/Shellter/appearance.config`)
4. `~/.config/shellter/config` for manual overrides

## Shortcuts

| Keys | Action |
|---|---|
| ⌘T / ⌘W | New tab (same directory) / close tab |
| ⌘1 … ⌘8, ⌘9 | Select tab n / last tab (tabs of collapsed projects do not count) |
| ⌃Tab | Back to the last used tab. Hold ⌃ and press Tab again to go further back (⇧ goes forward); a list shows the tabs, releasing ⌃ selects one |
| ⌘⌥↓, ⌘⌥↑ | Next / previous tab in the sidebar (skips collapsed projects) |
| ⇧⌘↓, ⇧⌘↑ | Next / previous tab with a coding agent (skips collapsed projects) |
| ⌘J | Next tab that needs input |
| ⇧⌘J | Activity: all tabs that wait, failed or work, the most urgent first, then the tabs to read later |
| ⌘D | Mark the tab to read later, or remove the mark |
| ⌘↑ / ⌘↓ | Jump to the previous / next prompt (shell integration) |
| ⌃⌘S | Toggle sidebar |
| ⌘, | Settings |

## Open a tab from other apps

Only one Shellter runs. A second start hands its launch arguments and files to the running
Shellter and quits, so these commands open a new tab in the running Shellter (or start it):

```sh
# A tab in ~/some/dir that runs a command in its shell
open -n -a Shellter --args -ShellterCwd ~/some/dir -ShellterRun "npm run dev"
# A cd in the command moves the tab to that project at once
open -n -a Shellter --args -ShellterRun "cd ~/some/dir && npm run dev"
# A tab in a folder; an executable .command or .sh script runs in a tab in its folder
open -a Shellter ~/some/dir
```

## License notes

Keyboard, IME, mouse and clipboard handling is adapted from the Ghostty macOS
app (MIT, © Mitchell Hashimoto and Ghostty contributors).
