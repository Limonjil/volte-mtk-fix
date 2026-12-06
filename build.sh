#!/bin/sh
# Build dist/volte_mtk_fix-<version>.zip from module/ and write dist/SHA256SUMS.
# Nothing else is added: the zip contains exactly what module/ contains.
set -eu
ROOT=$(cd "$(dirname "$0")" && pwd)
VER=$(sed -n 's/^version=v*//p' "$ROOT/module/module.prop" | head -1)
OUT_DIR="$ROOT/dist"
OUT="$OUT_DIR/volte_mtk_fix-v$VER.zip"
mkdir -p "$OUT_DIR"
rm -f "$OUT"
cd "$ROOT/module"
if command -v zip >/dev/null 2>&1; then
  find . -type f | sed 's|^\./||' | sort | zip -q -X "$OUT" -@
else
  WIN_OUT=$(cygpath -w "$OUT")
  WIN_MOD=$(cygpath -w "$ROOT/module")
  powershell -NoProfile -Command \
    "Compress-Archive -Path '$WIN_MOD\\*' -DestinationPath '$WIN_OUT' -Force" >/dev/null
fi
cd "$ROOT"
( cd "$OUT_DIR" && sha256sum "$(basename "$OUT")" > SHA256SUMS )
echo "built: $OUT"
echo "sha256: $(cd "$OUT_DIR" && cut -d' ' -f1 SHA256SUMS)"
unzip -l "$OUT" | sed -n '4,$p' | head -n -2
