#!/bin/bash
set -euo pipefail
target="$1"
version=2.10.1
digest=1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27
if [[ -f "$target/.verified-$version" ]]; then exit 0; fi
mkdir -p "$target"
temp="$(mktemp -d)"
trap 'rm -rf -- "$temp"' EXIT
curl --fail --location --silent --show-error "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" -o "$temp/sparkle.tar.xz"
printf '%s  %s\n' "$digest" "$temp/sparkle.tar.xz" | shasum -a 256 -c
tar -xf "$temp/sparkle.tar.xz" -C "$target"
touch "$target/.verified-$version"
