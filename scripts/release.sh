#!/bin/bash
# Corta un release: compila Release, firma ad-hoc, empaqueta, sube a GitHub
# Releases y actualiza el Cask del tap de Homebrew.
#
# Uso: scripts/release.sh <version>   (ej: scripts/release.sh 0.2.0)
#
# Requiere: xcodegen, gh (autenticado con permiso 'repo'), un checkout local
# del tap en TAP_DIR (por defecto ../homebrew-sony-controller-macos, se
# clona solo si no existe).

set -euo pipefail

VERSION="${1:?Uso: scripts/release.sh <version>, ej: 0.2.0}"
REPO="DavidTrujillo123/sony-controller-macos"
TAP_REPO="DavidTrujillo123/homebrew-sony-controller-macos"
CASK_TOKEN="sony-controller-macos"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TAP_DIR="${TAP_DIR:-$ROOT_DIR/../homebrew-sony-controller-macos}"
BUILD_DIR="$(mktemp -d)"
trap 'rm -rf "$BUILD_DIR"' EXIT

cd "$ROOT_DIR"

if [[ -n "$(git status --porcelain)" ]]; then
  echo "Hay cambios sin commitear. Commitea o descarta antes de hacer release." >&2
  exit 1
fi

echo "==> Actualizando MARKETING_VERSION a $VERSION en project.yml"
sed -i '' "s/MARKETING_VERSION: \".*\"/MARKETING_VERSION: \"$VERSION\"/" project.yml

echo "==> xcodegen generate"
xcodegen generate

echo "==> Compilando Release"
xcodebuild -project SonyHeadphonesMac.xcodeproj -scheme SonyHeadphonesMac \
  -configuration Release -derivedDataPath "$BUILD_DIR" build

APP_PATH="$BUILD_DIR/Build/Products/Release/SonyHeadphonesMac.app"
ZIP_PATH="$BUILD_DIR/SonyHeadphonesMac-$VERSION.zip"

echo "==> Empaquetando $APP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$ZIP_PATH"

SHA256=$(shasum -a 256 "$ZIP_PATH" | awk '{print $1}')
echo "==> sha256: $SHA256"

echo "==> Commit + tag v$VERSION"
git add project.yml
if ! git diff --cached --quiet; then
  git commit -m "Release v$VERSION"
  git push origin HEAD
fi
git tag "v$VERSION"
git push origin "v$VERSION"

echo "==> Creando GitHub Release"
gh release create "v$VERSION" "$ZIP_PATH" \
  --repo "$REPO" \
  --title "v$VERSION" \
  --generate-notes

ASSET_URL="https://github.com/$REPO/releases/download/v$VERSION/SonyHeadphonesMac-$VERSION.zip"

echo "==> Actualizando tap ($TAP_REPO)"
if [[ ! -d "$TAP_DIR" ]]; then
  gh repo clone "$TAP_REPO" "$TAP_DIR"
fi

mkdir -p "$TAP_DIR/Casks"
cat > "$TAP_DIR/Casks/$CASK_TOKEN.rb" <<EOF
cask "$CASK_TOKEN" do
  version "$VERSION"
  sha256 "$SHA256"

  url "$ASSET_URL"
  name "Sony Controller macOS"
  desc "Controla ANC/EQ/batería/volumen de tus Sony WH-1000XM5 desde la barra de menú"
  homepage "https://github.com/$REPO"

  depends_on macos: ">= :ventura"

  app "SonyHeadphonesMac.app"

  postflight do
    system_command "/usr/bin/xattr",
                    args: ["-dr", "com.apple.quarantine", "#{appdir}/SonyHeadphonesMac.app"],
                    sudo: false
  end

  zap trash: [
    "~/Library/Preferences/com.local.sonyheadphonesmac.plist",
  ]
end
EOF

cd "$TAP_DIR"
git add "Casks/$CASK_TOKEN.rb"
git commit -m "sony-controller-macos $VERSION"
git push

echo "==> Listo. Instalar con:"
echo "    brew tap DavidTrujillo123/sony-controller-macos"
echo "    brew install --cask $CASK_TOKEN"
