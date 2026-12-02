# Windows shell environment: fish on MSYS2.
#
# fish runs conf.d/ files before config.fish. MSYS2 starts fish with the
# Windows PATH appended, so Scoop's tools work here; its own tools (fish,
# starship, zoxide, fzf, atuin) come first because they understand
# /c/... paths. chezmoi installs this file on Windows only.

## SSH

# 1Password's agent is a Windows named pipe, which only Windows' OpenSSH
# can reach; MSYS2's ssh would look for a socket instead. git already
# uses Windows' ssh through core.sshCommand.
set -l openssh /c/Windows/System32/OpenSSH
if test -x $openssh/ssh.exe
    for cmd in ssh ssh-add scp sftp
        alias $cmd $openssh/$cmd.exe
    end
end
