#!/usr/bin/env bash
set -euo pipefail
tarball="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
here="$(cd "$(dirname "$0")" && pwd)"; repo="$(cd "$here/.." && pwd)"
tmp="$(mktemp -d)"; trap 'WINEPREFIX="$tmp/prefix" "$rt/bin/wineserver" -k 2>/dev/null || true; rm -rf "$tmp"' EXIT
tar -xJf "$tarball" -C "$tmp"; rt="$tmp/runtime"
export WINEPREFIX="$tmp/prefix" DYLD_LIBRARY_PATH="$rt/lib/external" WINEDEBUG=-all WINEMSYNC=1
fail() { echo "FAIL: $*" >&2; exit 1; }
# a hung Wine process fails the check instead of hanging the run
# macOS drops DYLD_LIBRARY_PATH when it starts the system perl, and Wine finds no FreeType without it
limit() { perl -e '$ENV{DYLD_LIBRARY_PATH} = shift; alarm shift; exec @ARGV or die "$ARGV[0]: $!"' "$DYLD_LIBRARY_PATH" "$@"; }

echo "==> wineboot"
WINEDLLOVERRIDES="mscoree=;mshtml=" limit 300 "$rt/bin/wine" wineboot -i >/dev/null 2>&1 || fail "wineboot"
"$rt/bin/wineserver" -w
[[ -f "$tmp/prefix/system.reg" ]] || fail "prefix not created"

echo "==> patched win32u present"
strings "$rt/lib/wine/x86_64-unix/win32u.so" | grep -c "Flushing %p window surface" >/dev/null || fail "launcher window patch missing"

echo "==> WebView2 browser arguments from the registry"
x86_64-w64-mingw32-gcc -O2 -o "$tmp/msedgewebview2.exe" "$here/tests/wv2args.c"
limit 60 "$rt/bin/wine" reg add 'HKCU\Software\Wine\WebView2' /v AdditionalBrowserArguments \
  /d "--in-process-gpu --disable-features=CalculateNativeWinOcclusion" /f >/dev/null 2>&1 || fail "reg add"
(cd "$tmp" && limit 120 "$rt/bin/wine" msedgewebview2.exe 2>/dev/null) | tr -d '\r' | tee "$tmp/wv2.txt"
grep -qx -- "--child --disable-features=Ignored --embedded-browser-webview=1 --disable-features=msSmartScreenProtection,CalculateNativeWinOcclusion --lang=en-US --in-process-gpu" "$tmp/wv2.txt" \
  || fail "browser process did not get the arguments"
grep -qx -- "--child --type=renderer --embedded-browser-webview=1" "$tmp/wv2.txt" || fail "renderer command line changed"

echo "==> emoji fallback font"
[[ -f "$rt/share/wine/fonts/TwemojiMozilla.ttf" ]] || fail "Twemoji Mozilla missing"

echo "==> fonts and DirectManipulation for the GPUI launcher"
x86_64-w64-mingw32-gcc -O2 -o "$tmp/gpui.exe" "$here/tests/gpui.c" -ldwrite -lole32
(cd "$tmp" && limit 60 "$rt/bin/wine" gpui.exe 2>/dev/null) || fail "the launcher's font or DirectManipulation calls"

echo "==> MTLd3D loads (native route)"
W="$tmp/prefix/drive_c/windows"
cp "$rt/mtld3d/native/i386-windows/d3d9.dll" "$W/syswow64/d3d9.dll"
cp "$rt/mtld3d/prefix-markers/syswow64/mtld3d.dll" "$W/syswow64/mtld3d.dll"
cp "$rt/mtld3d/prefix-markers/system32/mtld3d.dll" "$W/system32/mtld3d.dll"
i686-w64-mingw32-gcc -O2 -o "$tmp/ld32.exe" "$here/tests/ld32.c"
(cd "$tmp" && WINEDLLOVERRIDES="d3d9=n" limit 120 "$rt/bin/wine" ld32.exe mtld3d.dll d3d9.dll 2>/dev/null) | tr -d '\r' | tee "$tmp/ld.txt"
grep -q "mtld3d.dll ok" "$tmp/ld.txt" && grep -q "d3d9.dll ok" "$tmp/ld.txt" || fail "MTLd3D does not load"

echo "==> anti-cheat fix lookup"
make -s -C "$repo/app/launcher-hooks" all
WINE="$rt/bin/wine" limit 180 bash "$repo/app/launcher-hooks/tests/run.sh" || fail "anti-cheat fix lookup"

echo "==> x87 acceleration"
# hosted CI runners don't let rosettax87 attach to another process, so CI only checks the files
if [[ -n "${AAC_SKIP_X87:-}" ]]; then
  [[ -x "$rt/x87/rosettax87" && -f "$rt/x87/libRuntimeRosettax87" ]] || fail "rosettax87 missing"
  echo "x87 bench skipped (AAC_SKIP_X87)"
  echo "PASS"
  exit 0
fi
i686-w64-mingw32-gcc -O2 -mfpmath=387 -march=i686 -o "$tmp/archeage.exe" "$here/tests/x87bench.c"
t="$(cd "$tmp" && ROSETTA_X87_PATH="$rt/x87/rosettax87" limit 120 "$rt/bin/wine" archeage.exe 2>/dev/null | tr -d '\r' | grep -E '^[0-9]+\.[0-9]+$' | tail -1)"
echo "x87 bench: ${t}s"
awk -v t="$t" 'BEGIN { exit !(t > 0 && t < 1.0) }' || fail "x87 bench too slow (${t}s)"

echo "PASS"
