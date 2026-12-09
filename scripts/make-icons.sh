#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Regenerates the icons from their SVG sources in Resources/Icons:
#   AppIcon.svg     -> Resources/Icons/AppIcon.icns     (Dock, Finder, About)
#   MenuBarIcon.svg -> Resources/Icons/MenuBarIcon.pdf (menu bar, template image)
# The generated files are committed: build.sh only copies them.
# Needs macOS (AppKit renders the SVG, iconutil builds the .icns).

set -euo pipefail
cd "$(dirname "$0")/.."

ICONS=Resources/Icons
RENDER="swift scripts/render-icon.swift"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

ICONSET="$WORK/AppIcon.iconset"
mkdir "$ICONSET"
for size in 16 32 128 256 512; do
    $RENDER png "$ICONS/AppIcon.svg" "$ICONSET/icon_${size}x${size}.png" "$size"
    $RENDER png "$ICONS/AppIcon.svg" "$ICONSET/icon_${size}x${size}@2x.png" $((size * 2))
done
iconutil --convert icns --output "$ICONS/AppIcon.icns" "$ICONSET"

# 18 pt: the usual size of a menu bar icon.
$RENDER pdf "$ICONS/MenuBarIcon.svg" "$ICONS/MenuBarIcon.pdf" 18

echo "==> $ICONS/AppIcon.icns and $ICONS/MenuBarIcon.pdf updated"
