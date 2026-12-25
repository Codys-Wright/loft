# Quickshell's detailed log is in memory and has no limit of its own: the shell
# empties its own when it is large (here: always) and removes those of shells
# that ended over a day ago, and only those.
# session: --kwin-env LOFT_SHELL_LOG_MB=0
dir="$XDG_RUNTIME_DIR/loft-dev-$session/run/quickshell"
own="$(realpath "$dir/by-pid/$shell_own_pid")"
own="$dir/by-id/${own##*/}"
size() { du -k "$own/log.qslog" | cut -f1; }
# Three more shells: ended long ago, ended just now, and one that still runs.
for n in old new running; do
  mkdir -p "$dir/by-id/$n"
  echo x | tee "$dir/by-id/$n/log.qslog" > "$dir/by-id/$n/log.log"
done
ln -s ../by-id/old "$dir/by-pid/999999901"
ln -s ../by-id/new "$dir/by-pid/999999902"
ln -s ../by-id/running "$dir/by-pid/1"
touch -d '2 days ago' "$dir/by-id/"{old,running}/log.*

head -c 400000 /dev/zero >> "$own/log.qslog" # a day's worth takes too long here
before="$(size)"
ipc perf trimLogs
wait_until 10 eval '[ ! -e "$dir/by-id/old/log.qslog" ]'
sleep 1
echo "own: $before KB, then $(size) KB"
[ "$(size)" -lt "$((before / 2))" ]
assert [ -s "$own/log.log" ]
assert [ -e "$dir/by-id/old/log.log" ]
assert [ -e "$dir/by-id/new/log.qslog" ]
assert [ -e "$dir/by-id/running/log.qslog" ]
# It goes on writing from where it was, but only what is new takes memory.
home="$(sed -n 's/^HOME=//p' "$(session_env)")"
grow() { touch "$home/e2e"; rm "$home/e2e"; sleep 0.3; [ "$(size)" -ge 4 ]; } # reads the applications again
wait_until 30 grow
at_most 100 "$(size)"
