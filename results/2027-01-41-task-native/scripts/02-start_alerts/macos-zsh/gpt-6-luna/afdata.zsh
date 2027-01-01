#!/bin/zsh
emulate -L zsh

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

if (( $# != 1 )); then
  fail 'usage: solution.zsh ROOT'
fi

root=$1
[[ -d "$root" && ! -L "$root" ]] || fail 'ROOT must be an existing directory and not a symlink'
file="$root/monitor.toml"
[[ -f "$file" && ! -L "$file" ]] || fail 'monitor.toml must be an existing regular file and not a symlink'

# afdata parses TOML, resolves the nested path, and enforces a boolean value.
if value=$(afdata read "$file" /delivery/alerts/enabled --raw --require-type boolean); then
  :
else
  fail 'cannot read required boolean delivery.alerts.enabled from monitor.toml'
fi

[[ "$value" == false || "$value" == true ]] || fail 'unexpected boolean result'
[[ "$value" == false ]] || fail 'delivery.alerts.enabled is already true'

# The guarded scalar edit preserves all source bytes outside the boolean token.
if afdata set "$file" /delivery/alerts/enabled --json true --require-type boolean --expect /delivery/alerts/enabled --equals-json false; then
  exit 0
else
  fail 'failed to enable delivery.alerts.enabled'
fi
