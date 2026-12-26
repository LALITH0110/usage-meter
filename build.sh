#!/bin/sh
# Builds Usage Meter for both chips, installs it to ~/Applications and (re)starts it.
# With --no-install it only builds, into build/.
set -e
cd "$(dirname "$0")"
case "$*" in
"" | --no-install) ;;
*)
    echo "usage: ./build.sh [--no-install]" >&2
    exit 2
    ;;
esac

new="build/Usage Meter.app"
rm -rf build
mkdir -p "$new/Contents/MacOS"
for arch in arm64 x86_64; do
    swiftc -O -gnone -swift-version 5 -parse-as-library -module-name UsageMeter -target "$arch-apple-macos14.0" \
        Sources/UsageMeter/*.swift -o "build/UsageMeter-$arch"
done
bin="$new/Contents/MacOS/UsageMeter"
lipo -create build/UsageMeter-arm64 build/UsageMeter-x86_64 -output "$bin"
rm build/UsageMeter-arm64 build/UsageMeter-x86_64
strip -S -x "$bin"
if grep -aqF -- "$HOME" "$bin"; then
    echo "error: the program contains the path of your home folder" >&2
    exit 1
fi
cp Info.plist "$new/Contents/Info.plist"
codesign --force --sign - "$new"
if [ "$1" = --no-install ]; then
    echo "Built $new"
    exit
fi

mkdir -p "$HOME/Applications"
app="$(cd "$HOME/Applications" && pwd -P)/Usage Meter.app"
id=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$app/Contents/Info.plist" 2>/dev/null) || id=
if [ -e "$app" ] && [ "$id" != local.usage-meter ]; then
    echo "error: $app is another app. Move it away first" >&2
    exit 1
fi
# Another app could have the same name, so stop only the copy that runs from this very path.
ps -axww -o pid=,comm= | while read -r pid path; do
    [ "$path" = "$app/Contents/MacOS/UsageMeter" ] || continue
    kill "$pid" || continue
    tries=0
    while kill -0 "$pid" 2>/dev/null && [ $tries -lt 50 ]; do
        sleep 0.1
        tries=$((tries + 1))
    done
done
rm -rf "$app"
cp -R "$new" "$app"
open "$app"
echo "Installed $app"
