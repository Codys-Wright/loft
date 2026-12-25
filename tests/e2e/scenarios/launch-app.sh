# allow: pixmaps/.*\.(png|svg)$
# (AppIcon tries an app's icon in every pixmaps folder; the test account's apps miss some.)
# An app installed while the shell runs, the first one of a new account, opens
# by its name from the Launchpad and from Spotlight, and its window gets the keys.
apps="$(sed -n 's/^XDG_DATA_HOME=//p' "$(session_env)")/applications"
mkdir -p "$apps"
for n in one two; do
  printf '[Desktop Entry]\nType=Application\nName=Zebra %s\nExec=%s --app-id=e2e-%s sleep 600\n' "$n" "$foot" "$n" > "$apps/zebra-$n.desktop"
done
sleep 3 # both read the folder again

press super+shift+a
sleep 1.5
type_text "zebra one"
sleep 1
shot "$art/launchpad.png"
press Return
wait_until 15 active e2e-one

press super+space
wait_until 15 window_open '^walker'
type_text "zebra two"
sleep 1.5
shot "$art/spotlight.png"
press Return
wait_until 15 active e2e-two
wait_until 10 window_closed '^walker'
