#!/bin/zsh
set -e
cd "${0:A:h}"

sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk
[[ -d $sdk ]] || sdk=$(xcrun --show-sdk-path)
app=.build/PixelPals.app
mkdir -p "$app/Contents/MacOS"
swiftc -sdk "$sdk" -module-cache-path .build/module-cache Pet.swift Wand.swift -framework AppKit -o "$app/Contents/MacOS/PixelPals"
cp Info.plist "$app/Contents/Info.plist"
mkdir -p "$app/Contents/Resources"
cp assets/idle.png "$app/Contents/Resources/idle.png"
cp assets/petted.png "$app/Contents/Resources/petted.png"
cp assets/lick.png "$app/Contents/Resources/lick.png"
cp assets/nuzzle.png "$app/Contents/Resources/nuzzle.png"
if [[ -f assets/feeding.png ]]; then
    cp assets/feeding.png "$app/Contents/Resources/feeding.png"
else
    rm -f "$app/Contents/Resources/feeding.png"
fi
if [[ -f assets/invitation.png ]]; then
    cp assets/invitation.png "$app/Contents/Resources/invitation.png"
else
    rm -f "$app/Contents/Resources/invitation.png"
fi
if [[ -f assets/play.png ]]; then
    cp assets/play.png "$app/Contents/Resources/play.png"
else
    rm -f "$app/Contents/Resources/play.png"
fi
open "$app"
