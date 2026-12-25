# system: networkmanager
# A Wi-Fi password survives the scan going on while it is typed: signal
# strengths change, and the list is sorted by them.
nm=org.freedesktop.NetworkManager o=/org/freedesktop/NetworkManager
ap() { mock $nm $o AddAccessPoint ssssuuuyu $o/Devices/wlan0 "$1" "$2" "$3" 2 2437 5400 "$4" 392; } # WPA2
strength() { mock $nm "$o/AccessPoint/$1" UpdateProperties 'sa{sv}' $nm.AccessPoint 1 Strength y "$2"; }
mock $nm $o AddWiFiDevice ssi wlan0 wlan0 30
ap ap1 Cafe 00:11:22:33:44:01 80
ap ap2 Library 00:11:22:33:44:02 60
ipc extras wifi
sleep 2
keys 'move 1400 300' 'wait 200' 'move 1400 102' 'wait 300' 'click 1400 102' # Cafe
sleep 1
shot "$art/asked.png"
type_text half-of-
shot "$art/half.png"
strength ap2 65 # still below
sleep 1
strength ap2 95 # now above
sleep 1
type_text it
shot "$art/whole.png"
press Return
wait_until 10 grep -q AddAndActivate "$art/networkmanager.log"
grep AddAndActivate "$art/networkmanager.log"
grep -q 'half-of-it' "$art/networkmanager.log" || die "NetworkManager didn't get the whole password"
