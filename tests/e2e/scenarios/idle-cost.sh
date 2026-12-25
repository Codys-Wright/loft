# Left alone, the shell starts next to nothing: the helpers it runs on a clock
# take under 10% of a core. (A /proc scan every 4 s for the camera dot took 17%,
# 23% on a busy machine.)
sleep 12
# A fresh home's wallpapers are analysed once, a minute of CPU (many on a busy machine), and then a
# video one is copied at the display's size.
preparing() { pgrep -P "$shell_pid" -f 'loft wallpaper (plan|video-variant)' > /dev/null; }
wait_until 400 eval '! preparing'
sleep 4
wait_until 120 eval '! preparing'
sleep 3
before="$(children_cpu)"
sleep 20
after="$(children_cpu)"
echo "children: $before s, then $after s"
at_most 2 "$(awk -v a="$before" -v b="$after" 'BEGIN { print b - a }')"
