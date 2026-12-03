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
| `Documents/PowerShell/`   | The PowerShell 7 profile (Windows only)        |
| `AppData/Roaming/Zed/`    | Copies Zed's settings to Windows' location     |
| `.chezmoiexternal.toml.*` | Color themes downloaded from another repo      |
| `.chezmoiignore`          | Files left out on each operating system        |
| `setup/macos/`            | `setup.sh`, the Brewfile, and `setup.conf`     |
| `setup/windows/`          | `setup.ps1`, `packages.txt`, and `setup.psd1`  |

Each setup folder works the same way:

- **A package list:** the Brewfile on the Mac, `packages.txt` on Windows.
  Groups can be turned on or off.
- **A settings file:** `setup.conf` on the Mac, `setup.psd1` on Windows.
  It lists the steps in run order, the language runtimes for mise, and
  apps to download by hand.
- **A setup script** that reads both, with helpers in `lib/` and one file
  per topic in `steps/`. It runs a few steps on their own with
  `--only git,fish` (`-Only git,fish` on Windows), leaves some out with
  `--skip` (`-Skip`), and lists them with `--list` (`-List`).

## New Mac

1. Sign in to the App Store, so apps from it can install.
2. Install [Homebrew][homebrew]. It installs Apple's command line tools,
   which include git.

   ```sh
   /bin/bash -c "$(curl -fsSL \
       https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
   eval "$(/opt/homebrew/bin/brew shellenv)"
   ```

3. Install chezmoi, then apply the dotfiles. Applying runs `setup.sh`,
   which asks for your password once and takes a while.

   ```sh
   brew install chezmoi
   chezmoi init --apply mhheise
   ```

To look before changing anything, run `chezmoi init mhheise` instead,
then `~/.local/share/chezmoi/setup/macos/setup.sh --dry-run`, then
`chezmoi apply`.

## New Windows PC

Use a normal PowerShell window, not one run as administrator: Scoop
installs per user. Anything that needs admin rights goes through gsudo,
with one UAC prompt per run.

1. Allow local scripts to run (Windows blocks them by default).

   ```powershell
   Set-ExecutionPolicy -Scope CurrentUser RemoteSigned -Force
   ```

2. Install [Scoop][scoop], then git and chezmoi from it.

   ```powershell
   irm get.scoop.sh | iex
   scoop install git chezmoi
   ```

3. Apply the dotfiles. Applying runs `setup.ps1`, which takes a while.

   ```powershell
   chezmoi init --apply mhheise
   ```

To look first, run `chezmoi init mhheise`, then
`~\.local\share\chezmoi\setup\windows\setup.ps1 -DryRun`, then
`chezmoi apply`.

## After setup

Each script ends with a summary and a list of things it can't do for
you, such as signing in to 1Password, turning on its SSH agent, and
logging in to Atuin and GitHub. Once 1Password's agent is on, run the
script again: it switches this repo's remote to SSH and sets up commit
signing.

A failed step makes the script exit with an error, so the next
`chezmoi apply` runs it again.

GitHub's MCP server for Claude Code signs in with a fine-grained GitHub
token kept in 1Password: an API Credential item named `claude_code_mcp`,
with the token in its credential field. Turn on 1Password's CLI
integration (Settings > Developer) so the helper can read it.

## Day to day

| Task                         | Command                                      |
| ---------------------------- | -------------------------------------------- |
| Edit a dotfile               | `chezmoi edit ~/.config/fish/config.fish`    |
| Preview changes              | `chezmoi diff`                               |
| Apply changes                | `chezmoi apply`                              |
| Pull and apply from GitHub   | `chezmoi update`                             |
| Go to this repo              | `chezmoi cd`                                 |
| Update apps (Mac)            | `setup.sh --update`                          |
| Update apps (Windows)        | `setup.ps1 -Update`                          |

To add an app, add it to the Brewfile or `packages.txt` and run
`chezmoi apply`. Both scripts take `--help` (`Get-Help` on Windows) for
the rest of their options.

On Windows, run `setup.ps1 -Update` from Windows PowerShell
(`powershell.exe`): Scoop can't update PowerShell 7 while it's running.

[chezmoi]: https://www.chezmoi.io
[homebrew]: https://brew.sh
[scoop]: https://scoop.sh
