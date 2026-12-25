# The bar, dock and wallpaper are up and the shell answers.
assert window_open '^quickshell'
assert_eq false "$(ipc motion status | jq .reduce)"
ipc perf status | jq -e '.pid > 0'

# It has none of its starter's files: not their LOFT_* settings, not their home.
shell_env="$(tr '\0' '\n' < "/proc/$shell_pid/environ")"
assert_eq "" "$(grep -E '^LOFT_(LIBRARY|SPACES_DIR|SPOTIFY_DIR)=' <<< "$shell_env")"
assert_eq "HOME=$XDG_RUNTIME_DIR/loft-dev-$session/home" "$(grep '^HOME=' <<< "$shell_env")"
probe="$HOME/.loft-e2e-probe-$$"
spawn sh -c 'touch "$1"; echo done > "$2"' _ "$probe" "$art/probed"
wait_until 5 test -s "$art/probed"
[ ! -e "$probe" ] || { rm -f "$probe"; die "the session can write $HOME"; }
