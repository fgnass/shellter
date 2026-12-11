# Changelog

## [0.8.0](https://github.com/fgnass/shellter/compare/v0.7.0...v0.8.0) (2026-12-11)


### Features

* without Full Disk Access, a shield in the sidebar explains why macOS keeps asking to access data from other apps and opens System Settings; Settings → Privacy shows the access ([c50c4bf](https://github.com/fgnass/shellter/commit/c50c4bff9e3e89b8eca679b8395ac09829ce96af))


### Bug Fixes

* a development build does not check for updates automatically, so its version does not offer a release that it cannot install ([9ee455d](https://github.com/fgnass/shellter/commit/9ee455de5d4bcaa60fc7c216a668a2390b4ca039))

## [0.7.0](https://github.com/fgnass/shellter/compare/v0.6.0...v0.7.0) (2026-12-10)


### Features

* a collapsed project header shows no tab count; it shows its chevron at all times, so you see that tabs are hidden, and the Git status of all its worktrees; the tab count moves to the tooltip ([e720b6e](https://github.com/fgnass/shellter/commit/e720b6ef5dde6e298d2e5d87b4f0bb6d9a1c76bd))

## [0.6.0](https://github.com/fgnass/shellter/compare/v0.5.0...v0.6.0) (2026-12-09)


### Features

* ⌘D marks a tab to read later: a blue bookmark in the sidebar (also on a collapsed project) that stays when you look at the tab, until you press ⌘D again or use the tab menu; the activity list (⇧⌘J) shows the marked tabs in a Read Later section, where ⌫ or Done removes the mark; the mark persists across restarts ([84313b4](https://github.com/fgnass/shellter/commit/84313b473ebcce9e4e6d1ed46a1884b94aff442a))
* every project shows its Git status again, not only the project of the selected tab; git status runs for all working trees with tabs ([33634d9](https://github.com/fgnass/shellter/commit/33634d933e97517fbfed4afc7cb81074ec4f099f))
* Return in a tab removes its read-later mark: the user answered the agent or ran a command; Shift or Option with Return (a new line in agents) and Return in an input method keep it ([50b6505](https://github.com/fgnass/shellter/commit/50b650570b4b47c865c284ea34be489ae8e76eba))

## [0.5.0](https://github.com/fgnass/shellter/compare/v0.4.0...v0.5.0) (2026-12-08)


### Features

* ⇧⌘↓/⇧⌘↑ go to the next or previous tab with a coding agent, skipping collapsed projects like ⌘⌥↓/⌘⌥↑ ([426398e](https://github.com/fgnass/shellter/commit/426398e41a5b2e9c763ebdf538169d98e46bd7bd))
* ⌃Tab switches tabs like ⌘Tab switches apps: a short press goes back to the last used tab, holding ⌃ steps further back with a list of the recent tabs; ⌘⌥↓/⌘⌥↑ keep the sidebar order ([2b29047](https://github.com/fgnass/shellter/commit/2b29047fd9f7eb93aff865ebda4e8a755fca47b2))
* ⌘-click opens a file path with spaces (e.g. "plans/Garden Plan.key"), which Ghostty's link pattern does not find; Shellter tries the words around the click and takes the longest path that exists, shows the pointing hand over it and offers the link menu ([931a2a2](https://github.com/fgnass/shellter/commit/931a2a255ba3d9dc38f4c2c238ab68496647f536))
* Glass setting for a transparent terminal: Clear shows the windows behind blurred, Dark uses the HUD material of macOS, which also darkens them, so a light window behind does not make a dark theme light ([7e87c60](https://github.com/fgnass/shellter/commit/7e87c601bcf8881db4cef1abb63ebc9e9663518a))
* macOS notifications when a tab waits, fails or is done while Shellter is in the background (a click opens the tab); ⇧⌘J lists all tabs that wait, failed or work, the most urgent first; ⌘↑/⌘↓ jump between prompts, also in the View menu ([1bbd1c3](https://github.com/fgnass/shellter/commit/1bbd1c3579aca732f86963879112b585d4dbb9a0))
* only the project of the selected tab shows its Git status, and git status runs only for its working trees ([db1b42e](https://github.com/fgnass/shellter/commit/db1b42eb76751051947ab699a55005b0a570924d))
* project headers and worktree stations show uncommitted changes (±n) and unpushed commits (↑n), per working tree; git status runs without locks after commands and agent turns, on tab selection and every 30 seconds ([eb4eb40](https://github.com/fgnass/shellter/commit/eb4eb407ec32bab7ee4719b3fe348f3f4ea14604))
* the activity list and the tab switcher are Liquid Glass panels on macOS 26, like the app switcher; older systems keep the theme background ([6f8ee7c](https://github.com/fgnass/shellter/commit/6f8ee7c1a9238ea3b4688edc57a98809cae1afb9))


### Bug Fixes

* a collapsed project header shows no Git status, and the Git status never wraps onto more lines ([5d6e6e4](https://github.com/fgnass/shellter/commit/5d6e6e47e687c43386cee1c90eb2d9a588e21fbd))
* a transparent terminal shows the desktop through the theme color, blurred with background-blur as in Ghostty, instead of the gray macOS sidebar material, which made dark themes light; the Window settings get a Blur slider ([1b2e8ef](https://github.com/fgnass/shellter/commit/1b2e8efafa6d3f4fc54cd1159603c41dd97c3bda))
* done and error reports outlive the program, as the program status protocol says: after the shell prompt returns, only working and blocked records go; a failed build keeps its symbol until you select the tab or type in it ([8b158ba](https://github.com/fgnass/shellter/commit/8b158ba21c5f631e2f6006d66b3b036b3239cae7))
* the activity list and the tab switcher show the project icon of each tab and have the background color of the terminal theme, like the sidebar ([b182ae5](https://github.com/fgnass/shellter/commit/b182ae59f8c0b5a1ea3df48b773659a68ac9ee1d))
* the Git status sits right after the project name and the worktree label ([6cc561f](https://github.com/fgnass/shellter/commit/6cc561fb703fb1568d896b71f30c4a1e5fdd06a4))
* the sidebar lines and icons keep the hue and saturation of the project icon: a color that is too dark for the sidebar gets lighter in OKLCH instead of mixed with white, so red stays red and does not turn pink ([d9aa68f](https://github.com/fgnass/shellter/commit/d9aa68f5c1d383279f4cc37a511c261de4fa62c9))
* the spinner of a tab stops when the program ends its progress report (OSC 9;4), also when it did not send OSC 7501 done; Claude Code reports both since Shellter answers its OSC 7501 query ([a135fab](https://github.com/fgnass/shellter/commit/a135fab69c074e040f3f7dbe4b0b6c9d90062d5c))
* the tab count of a collapsed project sits right after its name, and the Git status is red (changes) and green (commits to push), so the two do not look alike ([efb22b8](https://github.com/fgnass/shellter/commit/efb22b88fb41c2d03a2ce6eff6d40e69b3253c1a))

## [0.4.0](https://github.com/fgnass/shellter/compare/v0.3.0...v0.4.0) (2026-12-08)


### Features

* a click on a file path shows it in Quick Look; the context menu on a link has Quick Look, Open, Reveal in Finder and Copy Path (Open Link and Copy Link for a URL) ([c89171c](https://github.com/fgnass/shellter/commit/c89171c7ef04905332eedda29866f528cc4339dc))
* a click on a project header collapses the project; the header shows the agents and the most urgent status of its tabs, ⌘J and the edge hints still find them, ⌃Tab and ⌘1…9 skip them ([1d86d62](https://github.com/fgnass/shellter/commit/1d86d6210e855a047be8ad817a10ea1ae0ba6c21))
* a dark icon on a transparent background gets a light plate in dark mode, a white one a dark plate in light mode ([75cf071](https://github.com/fgnass/shellter/commit/75cf0714eda52b6563ee5b66c745730c6617ffa4))
* a folder icon set in the Finder (symbol, emoji or image) is the project icon; the icon search skips nested repositories and finds logos in brand folders, square ones first ([7048361](https://github.com/fgnass/shellter/commit/7048361f3dd97823e198479b2f5e56874129fcc9))
* custom agents in Settings → Agents: Shellter finds them by the name of their program, shows them with a letter icon in their color, offers New Session and starts them again with their resume command after a reboot; they can report their status with OSC 7501 ([f8f72b2](https://github.com/fgnass/shellter/commit/f8f72b2c235f65ce81e65c454617e20e142b43e1))
* git worktrees of a repository are one project in the sidebar; each worktree is a station on the project line with its branch (or its folder and commit when the branch does not tell it apart), with a menu to open, reveal or close it ([4f2506d](https://github.com/fgnass/shellter/commit/4f2506d8c42859cd279f29689c1474706eecf32a))
* icons in the sidebar context menus; agent logos and the editor entry are monochrome like the other icons ([8227fb1](https://github.com/fgnass/shellter/commit/8227fb1414211c418fc87326adb15cbe1d7f2506))
* programs can report their status with OSC 7501: blocked (approval, question, login) and error show in the sidebar until the program goes on; a Ghostty patch in patches/ passes the reports to the app ([d26870b](https://github.com/fgnass/shellter/commit/d26870be4a147520d734d147107baacc9e0456ef))
* Shellter checks GitHub once a day for a new release and offers to install it from the sidebar; install.sh replaces the running app and keeps the tabs running ([a8e8c77](https://github.com/fgnass/shellter/commit/a8e8c77e12b7a635e8ce05cdf256b5cfeeee4a50))


### Bug Fixes

* a click on a path that the program broke onto several lines opens the whole path; the word under the mouse comes before the terminal's link, a variable name or punctuation around the path is left out ([564ed1f](https://github.com/fgnass/shellter/commit/564ed1facaf3d4303563d2336b8c6d11506a9ebb))
* a collapsed project header shows the number of its tabs instead of a row of agent icons, which looked like a rating; a status symbol still shows next to it when a tab needs you ([9d6226f](https://github.com/fgnass/shellter/commit/9d6226f53e9564666b23e8d55a903d6697373660))
* clicked paths with ~ or relative to the tab's directory open again; a path with line and column opens the file ([bc0d588](https://github.com/fgnass/shellter/commit/bc0d588b172dd071ea9d0e78cc485d73e22cbe00))
* the tab count badge of a collapsed project has the project color, so it stands out from the sidebar ([10685e7](https://github.com/fgnass/shellter/commit/10685e7c1342ed6af87ee48cf1c9fa071beff0f9))
* the tab count badge of a collapsed project is neutral gray again, with enough contrast to read it ([e672660](https://github.com/fgnass/shellter/commit/e672660e05b166bc1548ec536ebca85185a04f7e))
* the tab count of a collapsed project sits on a capsule badge ([0158dc9](https://github.com/fgnass/shellter/commit/0158dc9741334d38d67c6e536b649709da7aa715))

## [0.3.0](https://github.com/fgnass/shellter/compare/v0.2.0...v0.3.0) (2026-11-24)


### Features

* drag an agent tab into a terminal to insert the path of its conversation (a shell tab or project inserts its folder); folders from the Finder can be dropped anywhere on the sidebar again and highlight it; find Codex sessions that the Codex daemon writes ([4427f18](https://github.com/fgnass/shellter/commit/4427f180ae925a3ba97b21723908b4b573d7a992))
* open a project in the editor of choice from the context menu; editor windows of the VS Code family belong to the project of their folder, also with an unsaved file ([c52ca61](https://github.com/fgnass/shellter/commit/c52ca61bceab3d29f2796fefe71f6c2ad588213d))
* reopen recently closed projects from the sidebar or with ⇧⌘T, with their tabs and agent sessions; Close Project (⌥⌘W) closes all tabs of a project ([82e22d6](https://github.com/fgnass/shellter/commit/82e22d661c63af91f1aae89127b93a601eadf53b))


### Bug Fixes

* ⌘C without a terminal selection goes to the program, so Codex copies its own mouse selection ([d0788fe](https://github.com/fgnass/shellter/commit/d0788fe028a51c39d358c3041c6d2bbdd94ce832))
* text in the top rows under the title bar can be selected; the padding above the first row moves the window and shows the arrow cursor ([9397039](https://github.com/fgnass/shellter/commit/9397039cb3d5fa60501831fcaa84379c3a7c5e47))

## [0.2.0](https://github.com/fgnass/shellter/compare/v0.1.0...v0.2.0) (2026-11-23)


### Features

* a bell hint at the edge of the sidebar shows tabs that need input but are scrolled out of view; the selected tab scrolls into view; a line shows where a dragged project lands ([f4fcf6b](https://github.com/fgnass/shellter/commit/f4fcf6becedce4437be7690c31ac8c48a39f0b03))
* choose a project color by hand from the project header's context menu ([39d4d37](https://github.com/fgnass/shellter/commit/39d4d37480045d05761c45598da4ef776142274e))
* Compact Mode (⇧⌘K) shows the bottom rows of the selected tab in a small panel above all apps ([e280f87](https://github.com/fgnass/shellter/commit/e280f87bbbfeb4823887fa4696fedcfe0408ebb0))
* copy cleanup also handles Codex and Antigravity output ([59f3c7a](https://github.com/fgnass/shellter/commit/59f3c7a69fdb6146627e2818dfd8d71ba64fd47c))
* Copy in agent tabs removes markers, quote bars and the line breaks of the agent UI; Copy Raw Text and a context menu ([2c8a33e](https://github.com/fgnass/shellter/commit/2c8a33e6aa5b107290f12f24cf08325fba67136c))
* floating glass sidebar style for macOS 26; sidebar rows fade out under the title bar and the New Tab button ([dc1c529](https://github.com/fgnass/shellter/commit/dc1c52906e0b5512b1dfa28c42a3369b373847ba))
* list the windows of other apps as rows below the project's tabs, not as icons in the tab row ([f146188](https://github.com/fgnass/shellter/commit/f146188b0da90260748f91dab4d5e7ab4ca2261b))
* name branched sessions, so the fork is easy to tell from the original ([5c3b051](https://github.com/fgnass/shellter/commit/5c3b051ecb97e1a554bd31d8254968f037baa89b))
* show the windows of other apps that belong to a tab, a click brings them to the front ([fc7f6d6](https://github.com/fgnass/shellter/commit/fc7f6d696b001e25540737daae89e32964466f9b))
* start a fresh agent session next to a tab or in a project (⌥⌘T, context menus) ([fd81ac2](https://github.com/fgnass/shellter/commit/fd81ac2956062f77624d0fa1bf7ec35c2ccab3ef))
* support the Antigravity CLI (agy): icon, new sessions and resume by conversation ID ([eeaf4d4](https://github.com/fgnass/shellter/commit/eeaf4d42dc8ea2dbd91e025baf2e967aa0bbb592))
* the Dock icon shows the number of tabs that need input ([d0ff3e1](https://github.com/fgnass/shellter/commit/d0ff3e18e7d5dd26c05dad1f01a289a010a7c0a5))


### Bug Fixes

* create hidden terminals in their real size, so programs in background tabs do not draw narrow after a restart ([79778fc](https://github.com/fgnass/shellter/commit/79778fc748609d5d8af11d0fc4c91bd88106d3e5))
* in the lines layout, app icons of window rows are tinted in the project color ([9fdca9b](https://github.com/fgnass/shellter/commit/9fdca9bdc7a8b9b46dbf38bfc53aa301eaa38f71))
* in the lines layout, the project line ends at the last entry of a project ([856ed0b](https://github.com/fgnass/shellter/commit/856ed0bfb445589e53196295277e6ce90a5dea8e))
* lines use exactly the color of a letter icon or a chosen color, and the icon updates at once ([4d82afe](https://github.com/fgnass/shellter/commit/4d82afe192b46f6cc2cf88b2f32e81085b532552))
* project icons update when the icon file changes ([5dda956](https://github.com/fgnass/shellter/commit/5dda956e6dde32f2ae95c88ecb4cf231ec216a84))
* same terminal brightness in all sidebar styles; selected text keeps its color in editor themes ([49a5a4c](https://github.com/fgnass/shellter/commit/49a5a4ca26f8d87501fe4dad918104402c3eada8))
* the project color menu stays open while an agent works; the sidebar refreshes only for changes it shows ([6cf7079](https://github.com/fgnass/shellter/commit/6cf7079c98cbdb30aee2fa6fe57edebb7780f086))
* when several tabs of a project share an app window, its row opens the session of the tab that was active last ([615a381](https://github.com/fgnass/shellter/commit/615a381f00ed80c9a6f8da85d5a36db65e982172))
* window rows in the sidebar have one line, and in the lines layout the app icon sits on the project line like the agent icon of a tab ([f6b48c9](https://github.com/fgnass/shellter/commit/f6b48c9367e718860591638bf4e311e7ff075d6d))
