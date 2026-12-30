#!/usr/bin/env bash
# Copy docs/diagrams/*.mmd into the matching "<!-- diagram: name -->" blocks of lab.md.
#   sync.sh          update lab.md
#   sync.sh --check  only report if lab.md is out of step (run at session start)
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
for n in $(tr -d '\r' <lab.md | sed -n 's/^<!-- diagram: \(.*\) -->$/\1/p'); do
  [ -s "diagrams/$n.mmd" ] || { echo "[docs] missing docs/diagrams/$n.mmd; lab.md left alone"; exit 1; }
done
new=$(tr -d '\r' <lab.md | awk '
  /^<!-- diagram: .* -->$/ {name=$3; print; next}
  name!="" && /^```mermaid$/ {print; f="diagrams/" name ".mmd"; while((getline l < f)>0){sub(/\r$/,"",l); print l}; skip=1; name=""; next}
  skip && /^```$/ {skip=0}
  !skip {print}')
if [ "$new" = "$(tr -d '\r' <lab.md)" ]; then
  [ "$1" = "--check" ] || echo "[docs] lab.md already matches the diagram sources"
elif [ "$1" = "--check" ]; then
  echo "[docs] a diagram in lab.md differs from docs/diagrams/. If the .mmd is right, run: bash docs/sync.sh"
else
  printf '%s\n' "$new" >lab.md && echo "[docs] lab.md updated from docs/diagrams/"
fi
