# An app without a name neither breaks nor empties the lists of apps (#109).
apps="$(sed -n 's/^XDG_DATA_HOME=//p' "$(session_env)")/applications"
mkdir -p "$apps"
printf '[Desktop Entry]\nType=Application\nExec=true\n' > "$apps/e2e-nameless.desktop"
printf '[Desktop Entry]\nType=Application\nName=Zebra e2e\nExec=true\n' > "$apps/e2e-zebra.desktop"
sleep 2
for page in windowrules keyremaps; do
  ipc settings open "$page"
  sleep 2
  # Apps come, go and lose their name while the page is up (an update).
  for i in 1 2 3; do
    rm "$apps/e2e-zebra.desktop"; printf '[Desktop Entry]\nType=Application\nName=\nExec=true\n' > "$apps/e2e-nameless.desktop"; sleep 0.7
    printf '[Desktop Entry]\nType=Application\nName=Zebra e2e\nExec=true\n' > "$apps/e2e-zebra.desktop"; printf '[Desktop Entry]\nType=Application\nExec=true\n' > "$apps/e2e-nameless.desktop"; sleep 0.7
  done
  sleep 0.5
  shot "$art/$page.png"
done
