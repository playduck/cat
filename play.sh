#!/bin/bash

# Get the directory where the script is located
script_dir="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"

# Build the popup binary if missing or out of date.
# A native binary is ~30MB vs ~900MB for `swift script.swift`, which matters
# when many popups run concurrently. mkdir lock avoids parallel compiles.
src="$script_dir/cat_popup.swift"
bin="$script_dir/cat_popup"
if { [ ! -x "$bin" ] || [ "$src" -nt "$bin" ]; } && command -v swiftc >/dev/null 2>&1; then
    if mkdir "$script_dir/.cat_popup.lock" 2>/dev/null; then
        tmpbin="${bin}.tmp.$$"
        swiftc -O "$src" -o "$tmpbin" 2>/dev/null && mv -f "$tmpbin" "$bin"
        rm -f "$tmpbin"
        rmdir "$script_dir/.cat_popup.lock"
    fi
fi

# Show floating cat image in parallel with the audio.
# Cap concurrent popups so repeated invocations don't flood the screen.
MAX_POPUPS=10
running=$(pgrep -f "$bin" 2>/dev/null | wc -l | tr -d ' ')
if [ -d "$script_dir/cats" ] && [ -x "$bin" ] && [ "${running:-0}" -lt "$MAX_POPUPS" ]; then
    "$bin" "$script_dir/cats" >/dev/null 2>&1 &
fi

# Create an array of all .mp3 files in the sounds directory
sounds_dir="$script_dir/sounds"
files=("$sounds_dir"/*.mp3)

# Check if any .mp3 files exist
if [ ${#files[@]} -eq 0 ] || [ ! -e "${files[0]}" ]; then
    echo "Error: No MP3 files found in $sounds_dir" >&2
    exit 1
fi

# Select a random file from the array
random_file="${files[RANDOM % ${#files[@]}]}"

# Play the file silently using mpv
#  mpv --no-video --really-quiet "$random_file" >/dev/null 2>&1
mpg123 -q "$random_file" >/dev/null 2>&1
