#!/bin/sh
# SPDX-FileCopyrightText: © 2026 Michael Shields
# SPDX-License-Identifier: BSD-3-Clause

# Writes LICENSE into an app bundle, which BSD-3-Clause requires of a binary
# distribution: as Credits.html for the macOS About window, or as the
# Acknowledgements page of the iPad app's Settings.bundle.
#
# Usage: license-resources.sh LICENSE html|settings OUTPUT

set -eu

license=$1
format=$2
output=$3

# An assignment, so that set -e stops the build when LICENSE cannot be read.
# The shell ignores a read that fails in a command's arguments or early in a
# pipeline, and the bundle would carry an empty license.
text=$(cat "$license")

case $format in
html)
    {
        printf '<!DOCTYPE html>\n<html><head><meta charset="utf-8"></head>\n'
        printf '<body style="font: 11px -apple-system, sans-serif">\n'
        printf '%s\n' "$text" | awk '
            BEGIN { RS = "" }
            {
                gsub(/&/, "\\&amp;"); gsub(/</, "\\&lt;"); gsub(/>/, "\\&gt;")
                gsub(/\n/, "<br>\n")
                print "<p>" $0 "</p>"
            }'
        printf '</body></html>\n'
    } >"$output"
    ;;
settings)
    rm -f "$output"
    plutil -create xml1 "$output"
    plutil -insert PreferenceSpecifiers -array "$output"
    plutil -insert PreferenceSpecifiers.0 -dictionary "$output"
    plutil -insert PreferenceSpecifiers.0.Type -string PSGroupSpecifier "$output"
    plutil -insert PreferenceSpecifiers.0.FooterText -string "$text" "$output"
    ;;
*)
    echo "license-resources.sh: unknown format $format" >&2
    exit 2
    ;;
esac
