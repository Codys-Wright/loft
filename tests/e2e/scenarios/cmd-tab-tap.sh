# A Cmd-Tab let go at once, before the switcher has the keyboard: it switches
# known-failing: a release before the switcher has the keyboard is lost (#97); needs #101 with LOFT_DEV_HELD_KEYS
# and doesn't stay on screen.
app e2e-a; app e2e-b
for want in e2e-a e2e-b e2e-a; do
  keys 'keydown super' 'key Tab' 'keyup super'
  wait_until 10 active "$want"
  sleep 1                     # a late command must not open it again
  assert switcher_closed
  assert active "$want"
done
