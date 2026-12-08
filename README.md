# dotfiles

Dotfiles for macOS and Windows, managed with [chezmoi][chezmoi], plus the
setup scripts that install apps and configure each system.

chezmoi copies the dotfiles into the home folder. When a file in a setup
folder changes, `chezmoi apply` runs that machine's setup script again.
The scripts are safe to rerun: anything already installed or configured
is skipped.

## What's here

| Path                      | What it is                                     |
| ------------------------- | ---------------------------------------------- |
| `dot_config/`             | `~/.config`: fish, git, Zed, Helix, and more   |
| `dot_claude/`             | `~/.claude`: Claude Code settings and rules    |
| `Documents/PowerShell/`   | The PowerShell 7 profile (Windows only)        |
| `AppData/Roaming/Zed/`    | Copies Zed's settings to Windows' location     |
| `Library/`                | Sublime Text and Sublime Merge settings (Mac)  |
| `scoop/persist/`          | Copies them to Scoop's location on Windows     |
| `.chezmoiexternal.toml.*` | Color themes downloaded from another repo      |
| `.chezmoiignore`          | Files left out on each operating system        |
| `setup/macos/`            | `setup.sh`, the Brewfile, and `setup.conf`     |
| `setup/windows/`          | `setup.ps1`, `packages.txt`, and `setup.psd1`  |

Each setup folder works the same way:

- **A package list:** the Brewfile on the Mac, `packages.txt` on Windows.
  Groups can be turned on or off.
- **A settings file:** `setup.conf` on the Mac, `setup.psd1` on Windows.
  It lists the steps in run order, and the apps with no package (the
  Mac installs them from Proton Drive; see below).
- **A setup script** that reads both, with helpers in `lib/` and one file
  per topic in `steps/`. It runs a few steps on their own with
  `--only git,fish` (`-Only git,fish` on Windows), leaves some out with
  `--skip` (`-Skip`), and lists them with `--list` (`-List`).

## New Mac

1. Finish macOS setup, and sign in to the App Store so its apps can
   install.
2. Install [Homebrew][homebrew]. It installs Apple's command line tools,
   which include git.

   ```sh
   /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
   eval "$(/opt/homebrew/bin/brew shellenv)"
   ```

3. Install chezmoi, download the repo, and preview what setup would do.
   The preview flags packages that were renamed or removed.

   ```sh
   brew install chezmoi
   chezmoi init mhheise
   ~/.local/share/chezmoi/setup/macos/setup.sh --dry-run
   ```

4. Apply the dotfiles. Applying runs `setup.sh`, which asks for your
   password once and takes a while.

   ```sh
   chezmoi apply
   ```

Then continue with [After setup](#after-setup).

## New Windows PC

Use a normal PowerShell window, not one run as administrator: Scoop
installs per user. Anything that needs admin rights goes through gsudo,
with one UAC prompt per run.

1. Install Windows updates. If `winget` isn't found, update App
   Installer from the Microsoft Store.
2. Allow local scripts to run (Windows blocks them by default).

   ```powershell
   Set-ExecutionPolicy -Scope CurrentUser RemoteSigned -Force
   ```

3. Install [Scoop][scoop], then git and chezmoi from it.

   ```powershell
   irm get.scoop.sh | iex
   scoop install git chezmoi
   ```

4. Download the repo and preview what setup would do.

   ```powershell
   chezmoi init mhheise
   ~\.local\share\chezmoi\setup\windows\setup.ps1 -DryRun
   ```

5. Apply the dotfiles. Applying runs `setup.ps1`, which takes a while.
   Restart afterwards if the summary says to (WSL needs it).

   ```powershell
   chezmoi apply
   ```

## After setup

The first run installs everything, but a few steps can only finish once
you've signed in to 1Password and Proton Drive:

1. **1Password:** sign in, then in Settings > Developer turn on the SSH
   agent and the CLI integration. In the SSH agent's advanced options,
   set "Ask approval for each new" to "application": by default every
   new terminal tab asks for Touch ID again, and signed commits make
   that often. "Remember key approval" can also be longer than "until
   1Password locks", though an approved app then uses your keys
   without asking for that long.
2. **Proton Drive:** sign in, and let `Developer` (and `Applications` on
   the Mac) sync.
3. **Run `chezmoi apply` again.** Setup notices the synced folders and
   runs again: it sets up commit signing, switches this repo's remote to
   SSH, copies the private folders, and installs the fonts (and the Mac's
   apps). If nothing changed, run those steps directly:

   ```sh
   ~/.local/share/chezmoi/setup/macos/setup.sh \
       --only git,ssh-1password,manual-apps,dev-folders,fonts
   ```

   On Windows:

   ```powershell
   ~\.local\share\chezmoi\setup\windows\setup.ps1 `
       -Only ssh-1password,git,dev-folders,fonts
   ```

4. **Work through the summary's to-do list,** such as signing in to
   GitHub (`gh auth login`), Atuin, and Claude Code's MCP servers
   (`/mcp`), and installing Zed's dev extensions. On the Mac, log out and
   back in so every macOS setting applies; on Windows, open a new
   terminal.

A failed step makes the script exit with an error, so the next
`chezmoi apply` runs it again.

GitHub's MCP server for Claude Code signs in with a fine-grained GitHub
token kept in 1Password: an API Credential item named `claude_code_mcp`,
with the token in its credential field. Turn on 1Password's CLI
integration (Settings > Developer) so the helper can read it.

## Proton Drive

Files that can't go in a public repo, such as paid apps, licensed fonts,
and paid extensions, live in Proton Drive. Setup reads two folders:

| Folder                      | What setup does with it                      |
| --------------------------- | -------------------------------------------- |
| `Developer/<group>/<item>/` | Copies each one to `~/Developer` if missing  |
| `Developer/fonts/<family>/` | Copied the same way, then installed          |
| `Applications/` (Mac only)  | Installs the apps listed in `setup.conf`     |

- **Developer:** only folders two levels down are copied, and never over
  an existing one. Loose files are skipped, and the summary lists them.
- **Fonts:** one folder per family, holding only the files to install.
  Use one format per family (TTF for fonts read on screen, especially on
  Windows), static fonts rather than variable ones, and no web fonts
  (`woff`, `woff2`, `eot`). Setup installs by file name and never removes
  a font, so rename a new version's files to match the old ones, or both
  stay installed.
- **Applications:** a `.zip` or `.dmg` per app, named after it
  (`Lettera.zip`, `Alter-2.0.dmg`). Zip an app with
  `ditto -c -k --keepParent Name.app Name.zip`; a bare `.app` doesn't
  survive syncing. An app with no file here gets its download page
  opened instead.

## Day to day

| Task                         | Command                                      |
| ---------------------------- | -------------------------------------------- |
| Edit a dotfile               | `chezmoi edit ~/.config/fish/config.fish`    |
| Preview changes              | `chezmoi diff`                               |
| Apply changes                | `chezmoi apply`                              |
| Pull and apply from GitHub   | `chezmoi update`                             |
| Go to this repo              | `chezmoi cd`                                 |
| Update apps (Mac)            | `mac-setup --update`                         |
| Update apps (Windows)        | `win-setup -Update`                          |

`mac-setup` and `win-setup` run each machine's setup script from any
folder in a new terminal window. chezmoi puts them in `~/.local/bin`:
`mac-setup` is a link to `setup/macos/setup.sh`, and `win-setup.cmd`
runs `setup/windows/setup.ps1` with Windows PowerShell
(`powershell.exe`), since Scoop can't update PowerShell 7 while it's
running.

To add an app, add it to the Brewfile or `packages.txt` and run
`chezmoi apply`. Both scripts take `--help` (`Get-Help` on Windows) for
the rest of their options.

[chezmoi]: https://www.chezmoi.io
[homebrew]: https://brew.sh
[scoop]: https://scoop.sh
