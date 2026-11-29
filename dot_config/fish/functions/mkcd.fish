function mkcd --description 'Make a folder (and any parents) and cd into it'
    if test (count $argv) -ne 1
        echo 'usage: mkcd <folder>' >&2
        return 1
    end
    mkdir -p -- $argv[1]; and cd -- $argv[1]
end
