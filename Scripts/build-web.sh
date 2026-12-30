#!/bin/bash
# Builds the Iris example games for the web (WebAssembly + WebGPU).
#
# Requires the swift.org toolchain and the WebAssembly Swift SDK:
#   swiftly install 6.3.3 && swiftly use 6.3.3
#   swift sdk install <wasm SDK url from swift.org> --checksum <...>
#
# Usage: Scripts/build-web.sh [debug|release]
#
# Then serve the repository root and open Web/<game>.html:
#   npx serve .
set -euo pipefail

cd "$(dirname "$0")/.."

CONFIGURATION="${1:-debug}"
SDK_ID="${SWIFT_SDK_ID:-swift-6.3.3-RELEASE_wasm}"

if [ -f "$HOME/.swiftly/env.sh" ]; then
    . "$HOME/.swiftly/env.sh"
fi

for GAME in Breakout Snake SpaceShooter; do
    echo "==> Building $GAME ($CONFIGURATION)"
    swift package --swift-sdk "$SDK_ID" \
        --allow-writing-to-package-directory js \
        --product "$GAME" \
        --output "Web/dist/$GAME" \
        --use-cdn \
        -c "$CONFIGURATION"
done

echo
echo "Done. Serve the repo root and open the games:"
echo "  npx serve ."
echo "  http://localhost:3000/Web/breakout.html"
echo "  http://localhost:3000/Web/snake.html"
echo "  http://localhost:3000/Web/spaceshooter.html"
