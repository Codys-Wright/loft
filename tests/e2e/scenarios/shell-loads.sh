# The bar, dock and wallpaper are up and the shell answers.
assert window_open '^quickshell'
assert_eq false "$(ipc motion status | jq .reduce)"
ipc perf status | jq -e '.pid > 0'
