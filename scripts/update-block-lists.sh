#!/bin/zsh
# Refreshes the EasyList and EasyPrivacy copies that come with the app. Run it before a release,
# then run the tests, which check that WebKit accepts the new lists.
set -euo pipefail
folder="${0:A:h}/../Shared/Resources/BlockLists"

for list in easylist easyprivacy; do
    new=$(mktemp)
    curl --fail --silent --show-error --proto '=https' "https://easylist.to/easylist/$list.txt" -o "$new"
    if [[ "$(head -c 14 "$new")" != "[Adblock Plus " ]] || (( $(stat -f %z "$new") * 2 < $(stat -f %z "$folder/$list.txt") )); then
        print -u2 "$list.txt doesn't look right, so it was left alone."
        exit 1
    fi
    mv "$new" "$folder/$list.txt"
    chmod 644 "$folder/$list.txt"
    print "$list: $(grep -m1 '^! Version:' "$folder/$list.txt" | cut -c 12-)"
done
