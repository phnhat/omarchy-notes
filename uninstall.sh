#!/bin/bash
# Remove the widget from the bar layout and unlink the plugin. Data is kept.
set -euo pipefail
shell_json="$HOME/.config/omarchy/shell.json"
rm -f "$HOME/.config/omarchy/plugins/rdf.notes"
if [[ -f "$shell_json" ]]; then
  cp -p "$shell_json" "$shell_json.bak"
  tmp="$(mktemp "$shell_json.XXXXXX")"
  jq '.bar.layout |= with_entries(.value |= map(select((if type=="object" then .id else . end) != "rdf.notes")))' "$shell_json" > "$tmp"
  jq empty "$tmp" && mv "$tmp" "$shell_json" && chmod --reference="$shell_json.bak" "$shell_json"
fi
echo "removed rdf.notes (notes left in ~/.local/share/omarchy-notes). now: omarchy restart shell"
