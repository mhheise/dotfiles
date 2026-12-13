Commits are signed, and pushes are authenticated, by 1Password's SSH
agent. On the Mac the Bash sandbox blocks that agent, so `git commit`
and `git push` are set to run outside the sandbox (`excludedCommands`
in settings.json). That only happens when the command is plain; in any
other form it stays sandboxed and fails with "1Password: Could not
connect to socket".

## Steps

1. Run `git commit` and `git push` on their own, from the repo's root.
   No `cd`, no `git -C <path>`, no `&&`, no redirect, and no `$(...)`.
2. Give a commit message with `-m`, once per paragraph, or write it to
   a file and use `git commit -F <file>`. Don't use a heredoc.
3. To work in another repo, change to it in a call of its own first.
4. A command that signs in some other way (`git rebase`, `git tag -s`,
   `git commit` inside a script) still fails in the sandbox. Give the
   user the command to run with `!`.
