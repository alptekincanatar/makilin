#!/bin/bash
# Uygulamayı sahte bir ev klasöründe baştan sona çalıştırır. Gerçek dosyalara dokunmaz.
# Kullanım: scripts/deneme.sh <resimlerin yazılacağı klasör>
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:?resim klasörü gerekli}"
swift build --product Makilin 2>&1 | tail -1
home="$(mktemp -d)/makilin-sahte"
mkdir -p "$home"
# Yardımcılar yalnızca bu denemenin geçici klasöründen çalışır.
trap 'pkill -f "$(dirname "$home")" || true; rm -rf "$(dirname "$home")"' EXIT
make() { mkdir -p "$(dirname "$home/$1")"; mkfile -n "$2" "$home/$1" 2>/dev/null; dd if=/dev/zero of="$home/$1" bs=1m count="${2%m}" 2>/dev/null; [ -n "${3:-}" ] && touch -t "$3" "$home/$1" && SetFile -d "01/01/2026 10:00:00" "$home/$1" 2>/dev/null || true; }
L=Library
make "$L/Caches/Adobe/After Effects/27.0/Disk Cache - Test.noindex/00/a.aecache" 60m 202601011000
make "$L/Caches/com.bohemiancoding.sketch3/fsCachedData/1" 30m
make "$L/Caches/BraveSoftware/Brave-Browser/Default/Cache/Cache_Data/f_1" 25m
make "$L/Application Support/BraveSoftware/Brave-Browser/Default/Login Data" 2m
make "$L/Application Support/Slack/Cache/Cache_Data/f_1" 24m
make "$L/Application Support/Slack/IndexedDB/1.ldb" 3m
make "$L/Logs/eski/eski.log" 5m 202601011000
make "$L/Caches/Adobe InDesign/Version 22.0/tr_TR/InDesign Recovery/kurtar.indd" 4m
make "$L/Caches/musteri-isi/afis.psd" 4m
make ".Trash/silinmis.mov" 12m
make "Downloads/program.dmg" 9m 202601011000
make "Downloads/Müşteri İşi/logo.ai" 3m
make "Downloads/teklif.pdf" 1m
make "Documents/Reklam/cekim.mov" 210m 202601011000
make "Documents/Reklam/reklam.prproj" 1m
# Açılıp kapatılacak sahte program ve arkada kalan yardımcısı
kukla="$(cd "$(dirname "$home")" && pwd -P)/Kukla.app"
reporter="$kukla/Contents/Frameworks/AdobeCrashReporter.framework/Versions/A"
mkdir -p "$kukla/Contents/MacOS" "$kukla/Contents/Helpers" "$reporter"
swiftc -o "$kukla/Contents/MacOS/kukla" scripts/kukla.swift
cp "$kukla/Contents/MacOS/kukla" "$kukla/Contents/Helpers/yardimci"
cp "$kukla/Contents/MacOS/kukla" "$reporter/yardimci"
plutil -create xml1 "$kukla/Contents/Info.plist"
plutil -insert CFBundleIdentifier -string com.ornek.kukla "$kukla/Contents/Info.plist"
plutil -insert CFBundleExecutable -string kukla "$kukla/Contents/Info.plist"
plutil -insert CFBundleName -string Kukla "$kukla/Contents/Info.plist"
plutil -insert CFBundlePackageType -string APPL "$kukla/Contents/Info.plist"
echo "--- önce"; (cd "$home" && find . -type f | sort)
MAKILIN_KUKLA="$kukla" MAKILIN_HOME="$home" MAKILIN_RESIM="$out" perl -e 'alarm 170; exec @ARGV' .build/debug/Makilin
echo "--- sonra"; (cd "$home" && find . -type f | sort)
