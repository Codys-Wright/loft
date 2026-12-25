# Choosing an area and cancelling keeps nothing: the shell held one picture of
# the whole screen (6 MB here, 59 MB at 5K) for each time.
overlays() { windows | grep -c $'^quickshell\t\t0,0,1600,1000\t' || true; }
none="$(overlays)"
memory() { awk '/^RssAnon/ { print $2 }' "/proc/$shell_pid/status"; } # KB
rounds() {
  local i
  for ((i = 0; i < $1; i++)); do
    ipc capture area
    wait_until 10 eval '[ "$(overlays)" -gt "$none" ]'
    ipc capture cancel
    wait_until 10 eval '[ "$(overlays)" = "$none" ]'
  done
  sleep 3
}
sleep 10 # the shell's own start
rounds 4
before="$(memory)"
rounds 16
after="$(memory)"
echo "memory: $before KB, 16 captures later $after KB"
at_most 48000 "$((after - before))" # it was 100 MB

# The colour under the pointer is still read.
"$input_bin" --session "$session" move 300 300
ipc capture color
wait_until 10 eval '[ "$(overlays)" -gt "$none" ]'
"$input_bin" --session "$session" move 310 310; sleep 1
click 312 312
wait_until 10 eval '[ "$(overlays)" = "$none" ]'
ipc capture lastColor
[[ "$(ipc capture lastColor)" =~ ^#[0-9a-f]{6}$ ]]
