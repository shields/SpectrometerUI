#!/bin/sh
set -eu
destination="${TARGET_BUILD_DIR:?}/${SYSTEM_EXTENSIONS_FOLDER_PATH:?}"
mkdir -p "$destination"
/usr/bin/ditto "$1" "$destination/Y2Driver.dext"
