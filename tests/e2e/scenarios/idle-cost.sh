# Left alone, the shell starts next to nothing: the helpers it runs on a clock
# take under 10% of a core. (A /proc scan every 4 s for the camera dot took 17%,
# 23% on a busy machine.)
sleep 12
# A fresh home's wallpapers are analysed once: a minute of CPU, many on a busy machine.
planning() { pgrep -P "$shell_pid" -f 'loft wallpaper plan' > /dev/null; }
wait_until 400 eval '! planning'
sleep 3
before="$(children_cpu)"
sleep 20
after="$(children_cpu)"
echo "children: $before s, then $after s"
at_most 2 "$(awk -v a="$before" -v b="$after" 'BEGIN { print b - a }')"
