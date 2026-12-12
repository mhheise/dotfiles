# CLAUDE.md

Notes for working in this repo: chezmoi dotfiles for macOS and Windows,
plus each machine's setup scripts. README.md covers the layout and how a
new machine is set up; read it first.

## Workflow

- Work in small increments, and show each one for review before
  committing. Never push unless asked.
- Commit subjects follow Conventional Commits (`feat(windows): ...`,
  `fix: ...`, `docs: ...`). Commits are signed.
- Keep history clean: a fix to an unpushed commit is folded into that
  commit (`git commit --fixup <hash>`, then
  `GIT_SEQUENCE_EDITOR=true git rebase -i --autosquash <hash>~1`).
  Check the result with `git range-diff`.
- The setup scripts are a public repo's code: no personal details
  (devices, home network, accounts) in comments or config.
- Don't keep a log of removed packages and why. Remove the line, or
  comment it out if it may come back, and give the reason in chat.

## Style (every file)

- Lines are 79 columns or fewer; tabs count as 8. A long URL, hash,
  command, or `# renovate:` comment that can't be split is the only
  exception.
- Section headers are `## Title`, followed by a blank line. No ruled
  banners (`# ----`, `# ====`).
- A file starts with a one-line summary of what it is, then a paragraph
  or two on why, separated by an empty `#` line.
- Comments say what a setting does and why, in plain words. Use Oxford
  commas.
- Sort entries alphabetically within each group. In packages.txt, sort
  by bucket, then name.
- Trailing comments line up in one column. If one would run past 79
  columns, put it on its own line above the entry instead.

## macOS setup (setup/macos)

- Scripts run on the bash 3.2 that ships with macOS: no associative
  arrays, `mapfile`, or `${var,,}`. Use the `tilde` helper for `~`
  paths, since `${var/#"$HOME"/"~"}` keeps the quotes in 3.2.
- `result` takes exactly three arguments (step, status, detail); pass
  the detail as one string. `remind` joins its arguments with spaces.
- Start a reminder with a short label and a colon ("Atuin: run ...");
  the label prints in bold. Reminders are grouped by the step that
  makes them, so a new step that calls `remind` needs a place in
  `REMIND_ORDER` in `lib/common.sh`, or it lands under Other.
- A reminder should go away once it's done, so check for that where
  setup can. Where it can't, use `remind_once <id> <text...>`: it shows
  on one run, and again with `--all-reminders`.
- Don't pipe into `grep -q` under `set -o pipefail`: grep exits early
  and the pipeline fails.
- Check with `bash -n` and `shellcheck -x`, and run
  `setup.sh --dry-run`.

## Windows setup (setup/windows)

- Scripts must run on Windows PowerShell 5.1 (all a fresh Windows has)
  as well as PowerShell 7. Keep files ASCII-only: 5.1 reads files without
  a BOM as ANSI.
- setup.psd1 is a data file: literals only, no expressions or `+`.
- Lint with PSScriptAnalyzer and the repo's settings, a file or a folder:
  `Invoke-ScriptAnalyzer -Path <file> -Settings PSScriptAnalyzerSettings.psd1`
  (add `-Recurse` for a folder)
- On the Mac, `pwsh -File setup/windows/setup.ps1 -DryRun` checks the
  config parses. Test steps by dot-sourcing them with stubs for
  Add-Result, Invoke-Quiet, and the tools they call.

## chezmoi

- `.chezmoiignore` is a template; OS-specific files are listed there.
- A change under `setup/macos` or `setup/windows` reruns that machine's
  setup on the next `chezmoi apply` (the `run_onchange_` templates hash
  each file). Setup exits 1 on any failure so it runs again.
- Render a template with `chezmoi execute-template < <file>`; add
  `--override-data '{"chezmoi":{"os":"windows"}}'` to see another OS.
- `~/.claude/settings.json` is merged, not replaced: Claude Code writes
  to it too. Managed keys go in `.chezmoitemplates/claude-settings.jsonc`;
  `dot_claude/modify_settings.json` replaces those top-level keys in the
  file and keeps the rest. Don't add `autoMode` or other per-project keys
  there.
- Zed reads one settings file on both machines; Windows-only settings go
  in its `"windows"` block.

## Pinned downloads

- Anything fetched from the internet (scripts, themes, MCP servers,
  plugins) is pinned to an exact version or commit, with a
  `# renovate:` comment above it so Renovate proposes updates. The
  comment format is in `.github/renovate.jsonc`.
- Keep the version or commit in quotes on the line right after the
  comment, or the regex in `.github/renovate.jsonc` won't find it.
