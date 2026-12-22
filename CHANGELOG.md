# Changelog

## Unreleased

### Fixed

- **An unedited updater could message the placeholder contact.** Both updater
  scripts ship with a placeholder phone number, and the hybrid one with a
  placeholder email. A run that was never configured sent its "Skipped" notice
  there. The scripts now refuse to send while either is still the placeholder
  and say that notifications are not set up yet.

## v4.1.1 — Shell Hygiene (October 2026)

Mostly mechanical, with one real bug found along the way.

### Fixed

- **The Wi-Fi check never matched on desktop Macs.** Both updater scripts asked
  `networksetup` about a hardcoded `en0`. That is Wi-Fi on a laptop, but on a Mac
  mini, Studio or Pro `en0` is usually Ethernet and Wi-Fi is `en1` or later.
  Asking about a non-Wi-Fi interface exits 10, and that failure was being
  swallowed, so the network gate silently never matched and every scheduled run
  skipped with "not connected to <network>". The interface is now discovered
  from `networksetup -listallhardwareports`, with `NETWORK_INTERFACE` in the
  config still taking precedence.
- **`check_wifi_network()` in `lib/common.sh` could abort before its own guard.**
  It assigned from a pipeline that fails for a non-Wi-Fi interface, so under
  `set -o pipefail` the script exited before reaching the empty-value check
  written to handle exactly that case — the same pattern fixed in
  `check_power_status()` in v4.1.0.

### Changed

- **`((count++))` replaced with `count=$((count+1))` in 42 places.**
  Post-increment returns the *old* value, so `((count++))` exits non-zero
  whenever the counter is 0, and a zero arithmetic result is a false exit status.
  Bash 3.2 as shipped with macOS does not abort on it, but these scripts install
  Homebrew, after which `#!/usr/bin/env bash` may well resolve to a newer bash.
  An assignment is unambiguously exit-0 on every version, so the question no
  longer arises.
- **The remaining 16 single-bracket `[ ]` tests are now `[[ ]]`**, per this
  repo's own convention. Two string comparisons became `==` with the right-hand
  side still quoted, so they stay literal comparisons rather than becoming glob
  patterns — a network name containing `*` would otherwise have started matching
  the wrong thing.
- **`local x=$(...)` split where a failure should stop the run** (`mktemp` for
  the email body, `brew --prefix`), and given an explicit `|| true` where
  degrading is correct (`du` on the Homebrew prefix, the Wi-Fi lookup). The
  form masks the command's exit status behind the `local` builtin, which is
  what hid two bugs in v4.1.0. The field extractions that read a function's
  multi-line output keep the compact form deliberately, and now say why.

---

## v4.1.0 — Honest Notifications (September 2026)

v4.0.0 fixed the setup script. This fixes the five scripts it did not touch —
the scheduled ones, which fail where nobody is watching.

### Fixed — scheduled runs failed silently

- **A notification problem killed the whole update run.** Nine places across five
  scripts checked `if [ $? -eq 0 ]` after a bare command. Under
  `set -euo pipefail` the script aborts *at* the failing command, so every one of
  those error branches was unreachable — and a failing `osascript` (Messages not
  signed in, or Automation permission not granted) terminated
  `auto-update-brew.sh` after it had upgraded packages but before it logged
  anything. Running unattended from launchd, that failed invisibly. Each site now
  tests the command directly.
- **Email was never delivered, and the script said it was.** `mail` exits 0 even
  with no mail transfer agent running to deliver the message. macOS ships postfix
  but leaves it disabled, so on a default Mac every "Email notification sent
  successfully" was false — including the setup script's test email, whose whole
  purpose is to confirm email works. Both paths now check that an MTA is actually
  reachable and say plainly when it is not, pointing at text notifications
  instead.
- **`brew upgrade` failures were reported as successes.** The hybrid updater used
  `local output=$(brew upgrade 2>&1)` followed by `if [ $? -eq 0 ]`, but `$?`
  there is the exit status of the `local` builtin, which is always 0. The failure
  branch could never run, so a failed upgrade arrived in the email as "All
  packages upgraded successfully". Affected both the package and cask upgrades.
- **The hybrid updater crashed whenever there was nothing to upgrade.** It
  counted upgrades with `grep -E … | wc -l` assigned directly to a variable;
  under `set -o pipefail` a grep that matches nothing fails the pipeline and
  aborts the script. The most common outcome — everything already current — was
  the one that broke.
- **`check_power_status()` could abort on a Mac with no battery reading.** The
  same pipeline problem, guarded by a `-n` check two lines further down that
  `set -e` never let it reach.

### Fixed — scheduling

- **Re-running a setup script failed with no explanation.** `launchctl bootstrap`
  refuses a label that is already loaded and nothing unloaded the old agent
  first, so a second run died at that line — silently, because of the `$?` bug
  above. The installers now `bootout` any existing agent before loading.
- **Migrated off deprecated `launchctl load`.** `launchctl help` names
  `bootstrap`/`enable` as its replacements. `bootstrap` also takes an explicit
  domain target (`gui/<uid>`), so the agent cannot land in the wrong session.

### Fixed — the test-message scripts

- **Phone numbers were interpolated into AppleScript** through an unquoted
  heredoc in both setup scripts, which is exactly what the comments in the
  updater scripts warn against. They now pass the number as an argument with a
  quoted heredoc, so a number containing a quote cannot alter the script.

### Documentation

- **README and GETTING_STARTED described the old behaviour.** v4.0.0 stopped
  installing applications by default and moved every list into an `EDIT HERE`
  block, but the docs still said `install-essential-apps.sh` reads your config
  file (it never has), still listed `node` among the packages `quick-setup.sh`
  installs (it is commented out), and never mentioned the `EDIT HERE` model or
  the breaking `CUSTOM_APPS` format change at all. README gains a "Choosing what
  gets installed" section; GETTING_STARTED gains the conversion note.
- Dropped two setup steps that are no longer needed: copying the example config
  by hand (the script creates it) and `chmod +x *.sh` (the scripts ship
  executable).

---

## v4.0.0 — Actually Runs (September 2026)

This release fixes a set of defects that stopped `brew-setup.sh` from working at
all, and renames it. Read the migration notes before upgrading.

### Fixed — the setup script could not run

- **`--dry-run` installed software for real.** The argument parser that set
  `DRY_RUN_MODE` was never called, and neither was the `perform_dry_run()`
  preview function. Both were written, neither was wired up, so `--dry-run` was
  accepted, printed nothing special, and went on to install. A dry run now
  validates, prints exactly what it would do, and exits without touching
  anything. **If you relied on `--dry-run` doing nothing, it previously did the
  opposite.**
- **A plain run aborted immediately.** `INTERACTIVE_MODE` was only ever assigned
  inside the `--non-interactive` branch, so under `set -u` any run without that
  flag died with `unbound variable`. All three mode variables now have defaults.
- **A fresh clone could not create its configuration.** `create_default_config()`
  copied the template from `config/homebrew-scripts.conf` — the file it was
  trying to create — instead of `config/homebrew-scripts.example.conf`, so every
  script failed at startup with "Template configuration file not found".
- **Pre-flight checks never ran.** `run_preflight_checks()` was defined but never
  called, so a real run validated nothing before installing. It now gates both
  the dry run and the real run.
- **`--help` needed a working config.** Help and `--version` are now answered
  before anything is sourced, so they work on a fresh clone. The detailed help
  text was also unreachable; the live parser printed a four-line summary that
  omitted `--dry-run`, `--debug`, and `--config-only`.
- **Unknown options were ignored.** Passing a typo silently ran a full install.
  Unrecognised options now exit 2 with a pointer to `--help`.

### Fixed — would not run on a stock Mac

macOS ships bash 3.2. The scripts used bash 4+ features, so they required a
Homebrew-installed bash — circular, for a Homebrew installer.

- `declare -A CUSTOM_APPS` replaced with an indexed array. **Breaking: see migration.**
- `mapfile` replaced with `while read` loops (two sites).
- `${category^}` and `${response,,}` replaced with `tr`. The second broke every
  interactive yes/no prompt.
- Empty arrays are now expanded guarded — bash 3.2 treats `"${arr[@]}"` on an
  empty array as an unbound variable, which the new all-commented app lists hit
  immediately.

### Fixed — other

- **Logs were written relative to the current directory.** `LOG_DIR` was
  `"Library/Logs"` with a comment claiming it was relative to `$HOME`, but the
  value was used verbatim — so running the script scattered a `Library/Logs`
  tree into whatever directory you happened to be in, and failed outright in a
  read-only one. It is now an absolute path.
- **`validate_percentage()` aborted the config validation it was part of.** It
  required a second argument that `validate_with_error()` never passes.
- **The VS Code extensions list could not contain comments.** The reader trimmed
  lines with `xargs`, which dies on an apostrophe, and did not skip `#` lines.
- **The generated user config was not git-ignored.** `config/homebrew-scripts.conf`
  holds your email address and phone number; in a clone of this public repo it
  was staged for commit.

### Changed

- **`brew_setup_tahoe.sh` is now `brew-setup.sh`.** Nothing in it was ever
  specific to macOS 26 "Tahoe"; the codename only made the project look stale
  each September. The hyphenated name also matches every other script here.
  `brew_setup_tahoe.sh` remains as a forwarding shim that prints a deprecation
  notice — it will be removed in a future major version.
- **No applications are installed by default any more.** The app lists shipped
  with one particular person's software on them. They are now commented-out
  placeholders (`browser1`, `editor1`, …) inside a marked `EDIT HERE` block, so
  you choose your own and a default run installs nothing unexpected. Affects
  `Brewfile`, `install-essential-apps.sh`, `config/homebrew-scripts.example.conf`,
  and `dotfiles/vscode/extensions.txt`.
- **Supported macOS range restated honestly.** macOS 11 (Big Sur) is the hard
  minimum; below macOS 15 (Sequoia) Homebrew publishes no prebuilt bottles, so
  the scripts now warn that packages will compile from source instead of
  claiming support. Tested through macOS 27 (Golden Gate). The previous claim of
  "macOS 12.0 (Monterey) or later" was not accurate.
- `install-essential-apps.sh` kept two copies of its app list, one to install
  from and one to verify against. They are now one list.
- The `bambustudio` cask was renamed upstream to `bambu-studio`, which made
  `brew bundle` fail on the shipped `Brewfile`.

### Note on version numbers

Individual scripts used to carry their own version in their header comment
(several sat at `1.1.0` while the project was `3.3.0`), which told you nothing
useful and quietly implied the project was older than it was. Every script header
now states the project version, which is the one `CHANGELOG.md`, `README.md`, and
the website all track.

### Migration

1. **If you call `brew_setup_tahoe.sh`, switch to `brew-setup.sh`.** The old name
   still works but warns, and will go away.
2. **If you have a `CUSTOM_APPS` block in your own
   `config/homebrew-scripts.conf`, you must convert it.** It changed from an
   associative array to an indexed one:

   ```bash
   # before (bash 4+ only)
   declare -A CUSTOM_APPS=(
       ["visual-studio-code"]="Visual Studio Code:development"
   )

   # after (works on stock macOS bash)
   CUSTOM_APPS=(
       "visual-studio-code:Visual Studio Code:development"
   )
   ```

   The field order is `cask-name:Display Name:category`.
3. **Re-check your `Brewfile` and app lists.** The shipped defaults no longer
   install anything; if you were relying on them, list what you want in the
   `EDIT HERE` block.
4. **Expect `--dry-run` to actually do nothing now.** Any automation that passed
   `--dry-run` and depended on the install happening will stop installing.

---

## v3.3.0 — Dry-Run Everywhere (July 2026)

### New Features

- **Every script now supports `--dry-run` / `--check` and `--help`.** The auto-update scripts (`auto-update-brew.sh`, `auto-update-brew-hybrid.sh`) check their run conditions and list outdated packages/casks without upgrading anything or sending notifications; the setup scripts (`setup-auto-update.sh`, `setup-hybrid-notifications.sh`) walk through the interactive questions and show exactly what would be configured — no test messages, no file edits, no launchd changes; `install-essential-apps.sh` lists what it would install and what's already present. Dry runs write nothing, not even log files.

### Changed

- **LICENSE is now the unmodified MIT text.** The appended "additional disclaimer" paragraph moved to DISCLAIMER.md (its content was already covered there), so GitHub and license scanners detect the repo as clean MIT.
- Docs: corrected the security notes — Homebrew verifies download checksums (SHA-256), while app code signatures are checked by macOS Gatekeeper; log files capture script operations and results, not raw network traffic.

---

## v3.2.0 — Safer Cleanup (July 2026)

### Changed

- **`cleanup-homebrew.sh` no longer deletes on sight** — it now shows a preflight summary and asks for confirmation before removing anything. Preview everything first with `--check` (dry run via `brew cleanup --dry-run` / `brew autoremove --dry-run`); pass `--yes` to skip the prompt in unattended or scheduled runs. `--help` documents all options.

---

## v3.1.0 — Quick Setup & CLI Tools (February 2026)

### New Features

- **Quick setup script** — `quick-setup.sh` bootstraps a dev environment in one command (Brewfile, VSCode extensions, Git config, gh auth)
- **Brewfile** — Declarative package list for CLI tools (gh, xcbeautify, node, jq, tree) and GUI apps using `brew bundle`
- **VSCode extension management** — Install AI coding extensions (Copilot, GitLens, Gemini, Claude Code) from `dotfiles/vscode/extensions.txt`
- **Dotfiles backups** — Reference VSCode settings and Git config in `dotfiles/`
- **Disclaimer** — Added dedicated DISCLAIMER.md for third-party software notice

### Merged From

- Consolidated unique content from the `homebrewinstallapps` repository into this repo

---

## v3.0.0 — 2026 Edition (February 2026)

### New Features

- **Apple Silicon detection** — Identifies M1, M2, M3, and M4 chips with Rosetta 2 awareness
- **Security verification** — Homebrew install script is now validated before execution
- **JSON logging** — Optional structured logs for easier parsing (`ENABLE_JSON_LOGS=true` in config)
- **Modern app catalog** — Added Arc, Cursor, Warp, Raycast, Linear, ChatGPT Desktop, and more

### Improvements

- Minimum macOS version updated to **12.0 (Monterey)**
- Application management is now fully config-driven — no more hardcoded app lists
- Example config included with placeholder values for easy setup

### Bug Fixes

- Fixed incorrect use of `brew pin` on casks (pin only works on formulae)

---

## v2.0.0 — Initial Public Release (2025)

- Interactive Homebrew setup with dry-run mode
- Configurable auto-updates with text and email notifications
- Shared function library (`lib/common.sh`)
- External configuration file with validation
- Comprehensive logging and error handling
- Homebrew cleanup and maintenance script
