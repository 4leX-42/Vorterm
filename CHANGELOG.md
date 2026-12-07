# Changelog

## 7.7 - 2026-12-06

### Added
- **snow shot** (`-SnowShot` unattended) captures with Win+Shift+S or Print and reads
  text with Ctrl+Print. Vorterm backs up the app configuration, turns off global mouse
  shortcuts and sets the Windows Screenshots folder as the save location. A least-privilege
  logon task starts Snow Shot in the tray at sign-in. Its own Run entry is turned off: the
  Run key depends on Explorer and is skipped when Explorer hangs at sign-in.
- **Apps only** (`-AppsOnly` unattended) installs the selected apps with their Vorterm
  configuration. The installer skips terminal setup, modules, profiles and workspace options.

### Changed
- Selecting both EcoPaste and Snow Shot restarts Explorer once. Snow Shot also frees Print
  Screen from Snipping Tool and disables the Windows Win+S shortcut.
- Reset restores the Windows shortcut settings and keeps the apps, their settings and history.
  Module and oh-my-posh cleanup uses installation markers recorded from 7.7 onward.

## 7.6 - 2026-12-05

### Added
- **ecopaste** (`-EcoPaste` unattended) opens at the cursor with Win+V, keeps up to 200
  items without expiry and pastes with one click. Lightweight mode is on and update checks
  are off. Vorterm backs up EcoPaste's settings, disables Windows clipboard history and
  restarts Explorer to free Win+V. EcoPaste's `winV` setting stays off to avoid a permanent
  low-level keyboard hook while gaming.
- A least-privilege task starts EcoPaste at logon and retries every five minutes. The
  Windows Run key is processed only on the first Explorer start of the session.
- Reset removes the EcoPaste task and restores the original Windows clipboard registry values.
  It keeps EcoPaste, its settings and its history.

## 7.5.1 - 2026-11-21

### Added
- **codex cli** now gets Claude Code's setup (`claude\Set-VortermCodex.ps1`, `-Codex` unattended):
  the plugins enabled in Claude (through the same local marketplaces), the MCP servers of
  `~\.claude.json` and of plugins with no Codex version (in a marked block of
  `~\.codex\config.toml`; `npx` through `cmd /c`), Claude's skills as junctions in `~\.agents\skills`,
  and `CLAUDE.md` read as project instructions. Runs after claude code config, safe to repeat, never
  touches Claude's files, a real skill folder or an existing `~\.codex\AGENTS.md`. Sign-in stays
  manual: `codex login`. Claude hooks (RTK, status line, restore) have no Codex equivalent.

### Changed
- Options react faster: 180 ms to tick, 120 ms to untick (was up to 450 ms).
- Unticked options are easier to read: text at 69 % opacity (was 50 %).
- PATHS labels and missing paths have more contrast on the dark background.
- The LAB details fade in over 160 ms when LAB is ticked.
- The progress bar glides to each new value over 200 ms instead of jumping.
- The header shows VII.5.

## 7.5 - 2026-11-21

### Added
- **RTK** in **claude code config** (`-NoRtk` in `claude\Set-VortermClaude.ps1` to leave it out):
  the engine installs `rtk` and `ripgrep`; Vorterm registers RTK's hook in `~\.claude` and
  `~\.claude2` for **Bash and PowerShell** (rtk alone registers Bash only), keeps one entry however
  many times it runs, and writes `%APPDATA%\rtk\config.toml` (telemetry off; `grep` and `curl` not
  rewritten, because their filters change what the next command in a pipe receives) only if there
  is none. Shell output is trimmed before it reaches the context; `rtk gain` shows the savings.

### Changed
- The essentials stack is leaner, after measuring real use: `superpowers`, `commit-commands`,
  `pr-review-toolkit`, `claude-security`, `claude-code-setup` and `session-report` are no longer
  installed (zero uses, context on every turn; `superpowers` also pushes questions before acting).
  `microsoft-docs` is added. Machines set up with 7.4 keep them; to drop them:
  `claude plugin uninstall <name>`.

### Fixed
- The engine report no longer lists an empty manual step.

## 7.4 - 2026-11-12

### Added
- **claude code config** (one option, `-ClaudeConfig` unattended): `bypassPermissions` as the
  default mode with no start-up warning in `~\.claude` and `~\.claude2`, written before and after
  everything else on every install; deny rules for secrets; plugins, MCP servers and tools from the
  Claude Code Setup Guide `essentials` manifest (commit-commands, security-guidance,
  claude-security, feature-dev, pr-review-toolkit, claude-md-management, claude-code-setup,
  superpowers, frontend-design, session-report, codebase-memory-mcp, context7, agent-browser,
  gitleaks); second profile `claude2`; usage status line; a generic `Documents\claude-lab`
  workspace with a `CLAUDE.md`. The engine runs with a deadline and a stall limit. Ticks
  **claude code** and **node.js lts**. `claude\Set-VortermClaude.ps1` also runs on its own.

### Changed
- Options are drawn in the PastDow manner: a hairline ring that fills with a glowing dot when
  ticked, dim text when not, a line under the option on hover; Reset options in red.
- EXIT, INSTALL and RESET sit in three equal centred cells, INSTALL in the middle.
- BROWSE opens the Windows 11 Explorer folder picker instead of the old folder tree.

## 7.3 - 2026-11-11

### Added
- **Session restore** (on by default, `-NoRestore` to skip): after a reboot, crash or forced
  close, Windows Terminal reopens its panes, each goes back to its folder and resumes the
  Claude Code session it had (`~\.claude` and `~\.claude2`). Scripts in `restore\`, copied to
  `%LOCALAPPDATA%\Vorterm\restore`; Claude Code hooks SessionStart / UserPromptSubmit /
  SessionEnd only in profiles that already exist; Windows Terminal `firstWindowPreference`
  (persistedLayoutAndContent on 1.25+, persistedWindowLayout before) and
  `windowingBehavior: useAnyExisting`, only while at their defaults. A user's own
  `term-restore.ps1` or hooks are detected and left alone.
- **Motion** in the window, in the style of PastDow: sections rise in on open, a light runs
  along the progress hairline while something works, the status breathes, the bar glows once
  on finish, the finish dialog fades in, and the window minimises into its taskbar button
  and pours back out (genie). Off when Windows animations are off or `VORTERM_NO_MOTION=1`.

### Changed
- `m2 -Claude` panes brought back by session restore resume their session instead of
  starting a new Claude.
- Reset also removes the session restore scripts and Vorterm's Claude Code hooks.
- `tests/Test-VortermStatic.ps1`: gitleaks output no longer stops the run on PowerShell 5.1.

### Fixed
- Install hung forever without Internet (no DNS, proxy): when the NuGet provider cannot be
  installed, PowerShell asked "install NuGet? [Y/N]" with nobody to answer. Now PowerShell
  Gallery modules are skipped with a warning and the install goes on.

## 7.2 - 2026-10-17

### Added
- **Lab** (optional): checkbox, folder picker and unattended `-LabRoot`.
  Separate generator `lab/New-VortermLab.ps1` with a manifest-driven template; validates
  the path, permissions and an existing LAB before writing; never overwrites or deletes.
- **Multi-pane**: `m2` / `m3` / `m4` (`-Rows`, `-Claude`), `close N`, `/commands`, hidden
  "Vorterm Mosaic" profile (black, no background image), shortcuts Ctrl+Shift+3 / B / Z
  added only when those keys are free.
- **Node.js LTS** option (MCP servers for Claude Code).
- Unattended options: `-WorkDir`, `-Node`, `-ClaudeCode`, `-VSCode`, `-NoMultiPane`,
  `-LabRoot`, `-LabAdopt`, `-Reset`; exit code 1 on warnings.
- Install log in `%LOCALAPPDATA%\Vorterm\logs`.
- Tests: `tests/Test-VortermStatic.ps1`, `tests/Test-VortermLab.ps1`,
  `tests/Test-VortermInstall.ps1` (disposable VM only).
- Cross-links with the companion repository Claude Code Setup Guide.

### Changed
- The PowerShell profile is no longer overwritten: Vorterm manages only its block between
  `# >>> vorterm >>>` markers and keeps everything else. 7.0/7.1 profiles are migrated.
- Windows Terminal: only the real PowerShell 7 profile is patched (not every profile that
  mentions pwsh); background and icon are set only when the profile has none; the file is
  written only when something changes.
- Backups: one `.vorterm-original` plus rotating `.vorterm-bak-*` (last 5); user `.bak-*`
  files are never touched.
- PSReadLine is installed only when PowerShell 7 does not already have 2.3.6 or newer
  (no downgrade of the 2.4.x bundled with PowerShell 7.5+).
- Execution policy check reads CurrentUser / LocalMachine / GPO instead of the process
  scope set by INSTALAR.bat.
- Module and profile paths follow OneDrive "Known Folder Move".
- Reset only removes what Vorterm added and always keeps a `.before-reset-*` copy; the
  history option is now off by default.

### Fixed
- PowerShell 7 and oh-my-posh not installed when winget's MSI fails (Windows Installer
  disabled, `0x80070422`, or no admin rights): fallback to the official portable builds in
  the user profile (SHA256 verified against the release checksums) + user PATH.
- Red `Import-Clixml: Root element is missing` when several terminals start together
  (Terminal-Icons rewrites its XML on every import; the import is now serialized).
- Embedded fallback theme had two missing icons; the installer is pure ASCII again.
