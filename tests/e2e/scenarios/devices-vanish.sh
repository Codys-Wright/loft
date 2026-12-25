# system: networkmanager upower bluez5
# A battery, a Bluetooth headset (then its adapter) and a Wi-Fi adapter go away
# while their panels are open. The run fails on any QML error.
nm=org.freedesktop.NetworkManager no=/org/freedesktop/NetworkManager
up=org.freedesktop.UPower uo=/org/freedesktop/UPower
bz=org.bluez

mock $up $uo AddDischargingBattery ssdx bat0 Battery 42 7200
mock $up $uo/devices/DisplayDevice AddProperty ssv $up.Device PowerSupply b false
mock $up $uo/devices/DisplayDevice UpdateProperties 'sa{sv}' $up.Device 1 PowerSupply b true
mock $up $uo SetupDisplayDevice uuddddxxbsu 2 2 42 40 50 10 7200 0 true battery-good-symbolic 1
mock $bz / $bz.Mock.AddAdapter ss hci0 desk
mock $bz / $bz.Mock.AddDevice sss hci0 11:22:33:44:55:66 Headset
sleep 1 # Quickshell misses a change that comes right after the device
mock $bz / $bz.Mock.PairDevice ss hci0 11:22:33:44:55:66
sleep 1
mock $bz / $bz.Mock.ConnectDevice ss hci0 11:22:33:44:55:66
mock $nm $no AddWiFiDevice ssi wlan0 wlan0 30
mock $nm $no AddAccessPoint ssssuuuyu $no/Devices/wlan0 ap1 Cafe 00:11:22:33:44:01 2 2437 5400 80 392
sleep 1
ipc extras battery; sleep 2; shot "$art/battery.png"
mock $up $uo RemoveDevice o $uo/devices/bat0
mock $up $uo SetupDisplayDevice uuddddxxbsu 0 0 0 0 0 0 0 0 false "" 0
sleep 1; shot "$art/battery-gone.png"
ipc extras bluetoothDetails; sleep 2; shot "$art/bluetooth.png"
mock $bz /org/bluez/hci0 $bz.Adapter1.RemoveDevice o /org/bluez/hci0/dev_11_22_33_44_55_66
sleep 1; shot "$art/headset-gone.png"
mock $bz / $bz.Mock.RemoveAdapter s hci0
sleep 1; shot "$art/adapter-gone.png"
ipc extras wifiDetails; sleep 2; shot "$art/wifi.png"
mock $nm $no EmitSignal sssav $nm DeviceRemoved o 1 o $no/Devices/wlan0
mock $nm $no RemoveObject s $no/Devices/wlan0
sleep 2; shot "$art/wifi-gone.png"
ipc extras close
