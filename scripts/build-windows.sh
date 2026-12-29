#!/bin/bash
# Tests the Windows version and makes "dist/Chat Archive.exe". Runs on the Mac.
set -euo pipefail
cd "$(dirname "$0")/.."
export DOTNET_CLI_TELEMETRY_OPTOUT=1 AVALONIA_TELEMETRY_OPTOUT=1

if grep -rnE 'System\.Net|HttpClient|Socket|Process\.Start|Launcher' windows/ChatArchive.App windows/ChatArchive.Core --include='*.cs' --exclude-dir=obj; then
    echo "The app must not use the internet or start other programs" >&2
    exit 1
fi
dotnet test windows/ChatArchive.Tests --nologo -v quiet

out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
dotnet publish windows/ChatArchive.App --nologo -v quiet -c Release -r win-x64 --self-contained -o "$out" \
    -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true
rm -f "$out"/lib{Skia,HarfBuzz}Sharp.pdb # Debug files of the drawing library.
if [ "$(ls "$out")" != "Chat Archive.exe" ]; then
    echo "Expected one file, got:" >&2
    ls "$out" >&2
    exit 1
fi
mkdir -p dist
cp "$out/Chat Archive.exe" dist/
echo "dist/Chat Archive.exe: $(($(stat -f %z "dist/Chat Archive.exe") / 1000000)) MB, one file"
