#!/bin/bash
# Dağıtılacak tek dosyayı üretir: dist/Makilin.dmg
#
#   scripts/build.sh                      imzasız (yalnızca deneme ve ofis içi)
#   SIGN_ID="Developer ID Application: …" NOTARY_PROFILE=makilin scripts/build.sh
#                                         herkesin sorunsuz açabildiği sürüm
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-1.0}"
BUILD="$(date +%Y%m%d%H%M)"
SIGN_ID="${SIGN_ID:--}"
# Program dist/ içinde durmaz: .app aslında bir klasördür, tek başına
# gönderilirse yolda bozulabilir ve macOS "hasarlı" der.
APP=".build/Makilin.app"
DMG="dist/Makilin.dmg"

# Onay adımı en sonda; eksik bilgi baştan söylensin.
[ "$SIGN_ID" = "-" ] || : "${NOTARY_PROFILE:?NOTARY_PROFILE gerekli (README: Kurulum dosyası üretmek)}"

mkdir -p .build dist
# Apple çipli ve Intel Mac'ler için ayrı ayrı derlenip birleştirilir.
pids=()
for arch in arm64 x86_64; do
  swift build -c release --product Makilin --triple "$arch-apple-macosx13.0" --scratch-path ".build/release-$arch" >".build/release-$arch.log" 2>&1 &
  pids+=($!)
done
for pid in "${pids[@]}"; do wait "$pid" || { cat .build/release-*.log; exit 1; }; done

rm -rf "$APP" "$DMG" dist/Makilin.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create -output "$APP/Contents/MacOS/Makilin" .build/release-{arm64,x86_64}/release/Makilin
strip -Sx "$APP/Contents/MacOS/Makilin" 2>/dev/null
sed -e "s/@VERSION@/$VERSION/" -e "s/@BUILD@/$BUILD/" Resources/Info.plist >"$APP/Contents/Info.plist"
cp Resources/Makilin.icns "$APP/Contents/Resources/"
cp -R Resources/tr.lproj "$APP/Contents/Resources/"
printf 'APPL????' >"$APP/Contents/PkgInfo"
plutil -lint -s "$APP/Contents/Info.plist"

stamp=(--timestamp)
[ "$SIGN_ID" = "-" ] && stamp=(--timestamp=none)
codesign --force --options runtime "${stamp[@]}" --entitlements Resources/Makilin.entitlements --sign "$SIGN_ID" "$APP"
codesign --verify --strict "$APP"

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto "$APP" "$stage/Makilin.app"
ln -s /Applications "$stage/Uygulamalar"
# Onaysız sürümü macOS ilk açılışta durdurur; ne yapılacağı yanında dursun.
if [ "$SIGN_ID" = "-" ]; then
  cp Resources/once-beni-oku.txt "$stage/Önce beni oku.txt"
fi
hdiutil create -quiet -volname "Makilin" -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$DMG"

if [ "$SIGN_ID" != "-" ]; then
  # Onay alınamazsa yarım kalmış dosya ortada kalıp yanlışlıkla dağıtılmasın.
  { codesign --force --timestamp --sign "$SIGN_ID" "$DMG" &&
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait &&
    xcrun stapler staple "$DMG"; } || { rm -f "$DMG"; echo "Apple onayı alınamadı, DMG silindi." >&2; exit 1; }
fi
echo "Hazır: $DMG ($(du -h "$DMG" | cut -f1 | tr -d ' '))"
