#!/bin/sh
# SPDX-FileCopyrightText: © 2026 Michael Shields
# SPDX-License-Identifier: BSD-3-Clause

# Writes LICENSE and NOTICE into an app bundle, as the BSD-3-Clause and
# CC BY-SA 4.0 licenses require of a distribution: as Credits.html for the
# macOS About window, or as the Acknowledgements page of the iPad app's
# Settings.bundle. Each input file becomes its own section.
#
# Usage: license-resources.sh html|settings OUTPUT FILE...

set -eu

format=$1
output=$2
shift 2

case $format in
html | settings) ;;
*)
    echo "license-resources.sh: unknown format $format" >&2
    exit 2
    ;;
esac

if [ $# -eq 0 ]; then
    echo "license-resources.sh: no files to write" >&2
    exit 2
fi

if [ "$format" = settings ]; then
    rm -f "$output"
    plutil -create xml1 "$output"
    plutil -insert PreferenceSpecifiers -array "$output"
else
    printf '<!DOCTYPE html>\n<html><head><meta charset="utf-8"></head>\n' >"$output"
    printf '<body style="font: 11px -apple-system, sans-serif">\n' >>"$output"
fi

section=0
for file in "$@"; do
    # An assignment, so that set -e stops the build when a file cannot be
    # read. The shell ignores a read that fails in a command's arguments or
    # early in a pipeline, and the bundle would carry an empty notice.
    text=$(cat "$file")

    if [ "$format" = settings ]; then
        plutil -insert PreferenceSpecifiers.$section -dictionary "$output"
        plutil -insert PreferenceSpecifiers.$section.Type -string PSGroupSpecifier "$output"
        plutil -insert PreferenceSpecifiers.$section.FooterText -string "$text" "$output"
    else
        if [ $section -gt 0 ]; then
            printf '<hr>\n' >>"$output"
        fi
        printf '%s\n' "$text" | awk '
            BEGIN { RS = "" }
            {
                gsub(/&/, "\\&amp;"); gsub(/</, "\\&lt;"); gsub(/>/, "\\&gt;")
                gsub(/\n/, "<br>\n")
                print "<p>" $0 "</p>"
            }' >>"$output"
    fi
    section=$((section + 1))
done

if [ "$format" = html ]; then
    printf '</body></html>\n' >>"$output"
fi
