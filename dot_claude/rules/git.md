Commits are signed, and pushes are authenticated, by 1Password's SSH
agent. On the Mac the Bash sandbox blocks that agent, so `git commit`,
`git push`, and `git rebase` are set to run outside the sandbox
(`excludedCommands` in settings.json). That only happens when the
command is plain; in any other form it stays sandboxed and fails with
"1Password: Could not connect to socket".

## Steps

1. Run each of the three on its own, from the repo's root. No `cd`, no
   `git -C <path>`, no `&&`, no redirect, no `$(...)`, and no variable
   in front (`GIT_SEQUENCE_EDITOR=true git rebase ...`).
2. Give a commit message with `-m`, once per paragraph, or write it to
   a file and use `git commit -F <file>`. Don't use a heredoc.
3. This only works in the repo the session was started in: after a `cd`
   to another repo the shell is put back. For a commit or push there,
   give the user the commands to run with `!` (`git -C <path> ...`), or
   suggest a session started in that repo.
4. To fold fixups in, use `git rebase --autosquash <hash>~1`; it needs
   no editor, so it stays a plain command.
5. A commit or a rebase doesn't ask first; a push does, every time.
6. A command that signs in some other way (`git tag -s`, or
   `git commit` inside a script) still fails in the sandbox. Give the
   user the command to run with `!`.

## Review

Commit freely in small increments: a local commit is easy to amend or
drop. The review comes before the change leaves the machine, and the
repo's own CLAUDE.md says which way it works:

- **Pushes go to the main branch:** show what was committed, and push
  only once it's approved.
- **Changes go through a pull request:** work on a branch, push it, and
  open the pull request with `gh pr create`. Never merge it.

If the repo doesn't say, ask once before the first push.
