# The overview shows the wallpaper behind the windows, not black.
overview() { in_session qdbus org.kde.KWin /Effects org.kde.kwin.Effects.activeEffects | grep -qx overview; }
press super+ctrl+Up
wait_until 10 overview
sleep 1.5
shot "$art/overview.png"
colour="$(in_session magick "$art/overview.png" -format '%[fx:int(255*(p{800,700}.r+p{800,700}.g+p{800,700}.b))]' info:)"
echo "sum of the colour in the middle: $colour"
[ "$colour" -gt 30 ] || die "the overview's desktop is black"
