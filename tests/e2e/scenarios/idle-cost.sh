# Left alone, the shell starts next to nothing: the helpers it runs on a clock
# take under 5% of a core. (A /proc scan every 4 s for the camera dot took 17%.)
sleep 15                       # what it starts at login has finished
before="$(children_cpu)"
sleep 20
after="$(children_cpu)"
echo "children: $before s, then $after s"
at_most 1 "$(awk -v a="$before" -v b="$after" 'BEGIN { print b - a }')"
