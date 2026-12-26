#!/bin/bash
# Puts the desktop widget (Sources/ClaudioStatWidget) into an app that build.sh or run.sh made, as Xcode would: the
# binary, its Info.plist with the app's versions, the app's strings, and the App Intents file. They sign it afterwards.
#   ./scripts/widget.sh <app> <swift build's bin folder> <swift build's scratch folder>
#   ./scripts/widget.sh intents <app>   the App Intents file alone, where the first one had no Xcode to make it with
set -euo pipefail
cd "$(dirname "$0")/.."

# Edit Widget's choices: without this file macOS has none to give the widget, and the widget gets no numbers.
# It is made from constants the compiler wrote, which the build left in .intents beside the app.
intents() {
  local widget="$1/Contents/PlugIns/ClaudioStatWidget.appex" constants lists
  constants="$(cd "$(dirname "$1")" && pwd)/.intents"
  lists=$(mktemp -d)
  ls "$PWD"/Sources/ClaudioStatWidget/*.swift > "$lists/sources"
  sed -i '' "s|@repo@|$PWD|g" "$constants"/*.swiftconstvalues
  ls "$constants"/*.swiftconstvalues > "$lists/constants"
  xcrun appintentsmetadataprocessor --output "$widget/Contents/Resources" --module-name ClaudioStatWidget \
    --toolchain-dir "$(dirname "$(dirname "$(dirname "$(xcrun --find swift)")")")" --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" \
    --xcode-version "$(xcodebuild -version | sed -n 's/^Build version //p')" --platform-family macOS \
    --deployment-target 15.0 --target-triple arm64-apple-macos15.0 \
    --source-file-list "$lists/sources" --swift-const-vals-list "$lists/constants" >/dev/null
  rm -rf "$lists" "$constants"
  if [ ! -f "$widget/Contents/Resources/Metadata.appintents/extract.actionsdata" ]; then
    echo "appintentsmetadataprocessor made no App Intents file." >&2
    exit 1
  fi
}
if [ "$1" = intents ]; then intents "$2"; exit; fi

APP=$1 BIN=$2 BUILD=$3
WIDGET="$APP/Contents/PlugIns/ClaudioStatWidget.appex"
rm -rf "$WIDGET"
mkdir -p "$WIDGET/Contents/MacOS" "$WIDGET/Contents/Resources"
cp "$BIN/ClaudioStatWidget" "$WIDGET/Contents/MacOS/"
cp Sources/ClaudioStatWidget/Info.plist "$WIDGET/Contents/"
for key in CFBundleShortVersionString CFBundleVersion; do
  /usr/libexec/PlistBuddy -c "Set $key $(/usr/libexec/PlistBuddy -c "Print $key" Info.plist)" "$WIDGET/Contents/Info.plist"
done
# The widget speaks the app's Strings/ itself; macOS needs them as files for Edit Widget's names.
"$BIN/WidgetStrings" "$WIDGET/Contents/Resources"

# The constants for the App Intents file, which the compiler writes under the Swift Build engine (--build-system swiftbuild);
# one architecture's are enough. They name the sources by their full path, which another Mac doesn't have.
CONSTANTS="$(dirname "$APP")/.intents"
rm -rf "$CONSTANTS"
mkdir "$CONSTANTS"
find "$BUILD" -path "*/$(basename "$BIN")/ClaudioStatWidget*.build/Objects-normal/arm64/*.swiftconstvalues" -exec cp {} "$CONSTANTS/" \;
if [ -z "$(ls "$CONSTANTS")" ]; then
  echo "No App Intents constants under $BUILD: build with swift build --build-system swiftbuild." >&2
  exit 1
fi
sed -i '' "s|$PWD|@repo@|g" "$CONSTANTS"/*.swiftconstvalues
# The virtual Mac that builds a release has no Xcode, whose tool this is: build.sh dmg makes the file on the Mac that signs.
if xcrun --find appintentsmetadataprocessor >/dev/null 2>&1; then intents "$APP"; else echo "No Xcode here: build.sh dmg makes the App Intents file."; fi
