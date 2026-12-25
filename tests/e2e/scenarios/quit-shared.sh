# Quit in the app menu ends the app it names, not another one in the same
# process, as a browser and its web apps are. Here one terminal server has a
# window each under the names of two installed apps.
# shellcheck disable=SC2016
read -r one two < <(in_session sh -c 'IFS=:; for d in $XDG_DATA_DIRS; do
  grep -L "^NoDisplay=true\|^Hidden=true" "$d"/applications/*.desktop 2> /dev/null; done' |
  sed 's|.*/||; s|\.desktop$||' | grep -E '^[A-Za-z][A-Za-z0-9.-]*$' | grep -v foot | sort -u | head -2 | paste -sd' ')
[ -n "$two" ] || die "no two installed apps"
echo "apps: $one, $two"

"$input_bin" --session "$session" spawn "$foot" --server="$art/foot.sock"
wait_until 10 test -S "$art/foot.sock"
for a in "$one" "$two"; do
  "$input_bin" --session "$session" spawn "${foot}client" --server-socket="$art/foot.sock" --app-id="$a" --title="$a" sleep 600
  wait_until 15 active "$a"
done
ipc appmenu toggle; sleep 2; press Up; sleep 1; press Return    # Quit, the last item
wait_until 10 window_closed "^$two"
sleep 5                        # past "End apps that keep running" (3 s)
assert window_open "^$one"
