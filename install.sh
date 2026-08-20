#!/bin/bash
# Deploy the rdf.notes bar widget: symlink the plugin into ~/.config/omarchy/plugins,
# create the data dir, and add the widget to the bar's right section (before
# omarchy.tailscale if present) unless it's already placed.
set -euo pipefail
here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
plugins_dir="$HOME/.config/omarchy/plugins"
data_dir="${NOTES_DIR:-$HOME/.local/share/omarchy-notes}"
shell_json="$HOME/.config/omarchy/shell.json"

mkdir -p "$plugins_dir" "$data_dir"
ln -sfn "$here" "$plugins_dir/rdf.notes"
echo "linked $plugins_dir/rdf.notes -> $here"
echo "data in $data_dir"

if [[ ! -f "$shell_json" ]]; then
  echo "no $shell_json — add {\"id\":\"rdf.notes\"} to bar.layout.right yourself" >&2
  exit 0
fi

if jq -e '[.bar.layout[]?[]? | select((if type=="object" then .id else . end) == "rdf.notes")] | length > 0' "$shell_json" >/dev/null; then
  echo "rdf.notes already in the bar layout"
else
  cp -p "$shell_json" "$shell_json.bak"
  tmp="$(mktemp "$shell_json.XXXXXX")"
  jq '
    .bar.layout.right = (
      (.bar.layout.right // []) as $r
      | ($r | to_entries | map(select((.value | if type=="object" then .id else . end) == "omarchy.tailscale")) | .[0].key) as $i
      | if $i == null then $r + [{"id":"rdf.notes"}]
        else $r[:$i] + [{"id":"rdf.notes"}] + $r[$i:] end
    )' "$shell_json" > "$tmp"
  jq empty "$tmp"                    # parse-check before swapping
  mv "$tmp" "$shell_json"
  chmod --reference="$shell_json.bak" "$shell_json"
  echo "added rdf.notes to bar.layout.right (backup: $shell_json.bak)"
fi

echo "now: omarchy restart shell"
