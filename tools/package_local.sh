#!/bin/sh
# Run via make package-local; this packages only, with no installer or upload.
set -eu

project=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$project"
test "$#" -eq 1
build=$1
version=0.4.0-rc.1
archive=Borno-$version-arm64
output=build/releases/$version
src=$build/Borno.app

test -d "$src" && test ! -L "$src"
test -f "$build/previews/preferences-light.png"
test ! -e "$output" && test ! -L "$output"
test ! -e build/latest || test -L build/latest

version_value=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$src/Contents/Info.plist")
build_value=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$src/Contents/Info.plist")
test "$version_value/$build_value" = 0.4.0/8
test "$(lipo -archs "$src/Contents/MacOS/Borno")" = arm64
codesign --verify --strict "$src"
cmp data/bn/borno-bn-v1.tsv "$src/Contents/Resources/Lexicon/borno-bn-v1.tsv"

mkdir -p build/releases
scratch=$(mktemp -d "$project/build/releases/.staging-$version.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
payload=$scratch/payload/$archive
mkdir -p "$payload/tests/browser" "$payload/tools/dictionary" "$payload/data/bn"
ditto "$src" "$payload/Borno.app"
cp README.md ARCHITECTURE.md CORE.md LAYOUTS.md SUGGESTIONS.md RELEASE-0.4.0-rc.1.md "$payload/"
cp tests/browser/blank-typing.html "$payload/tests/browser/"
cp tools/dictionary/README.md "$payload/tools/dictionary/"
cp data/bn/NOTICE.md data/bn/borno-bn-v1.json "$payload/data/bn/"
for name in avro khipro fixed; do
    mkdir -p "$payload/crates/borno-core/data/$name"
    for notice in crates/borno-core/data/"$name"/*.md; do
        cp "$notice" "$payload/crates/borno-core/data/$name/"
    done
done
mkdir -p "$payload/crates/borno-lexicon/data"
cp crates/borno-lexicon/data/seed.tsv "$payload/crates/borno-lexicon/data/"
(
    cd "$payload"
    shasum -a 256 Borno.app/Contents/MacOS/Borno \
        Borno.app/Contents/Resources/Lexicon/borno-bn-v1.tsv > SHA256SUMS
)

mkdir "$scratch/result"
ditto -c -k --keepParent "$payload" "$scratch/result/$archive.zip"
(
    cd "$scratch/result"
    shasum -a 256 "$archive.zip" > "$archive.zip.sha256"
    shasum -a 256 -c "$archive.zip.sha256"
)
mkdir "$scratch/extracted"
ditto -x -k "$scratch/result/$archive.zip" "$scratch/extracted"
(
    cd "$scratch/extracted/$archive"
    codesign --verify --strict Borno.app
    shasum -a 256 -c SHA256SUMS
    test -s Borno.app/Contents/Resources/Notices/Avro/MPL-1.1.txt
    test -s Borno.app/Contents/Resources/Notices/Khipro/bn-khipro.mim
    python3 Borno.app/Contents/Resources/Notices/Avro/corresponding-source/tools/layouts/compile_avro.py --check
)
ditto "$payload/Borno.app" "$scratch/result/Borno.app"
cp "$payload/SHA256SUMS" "$payload/RELEASE-0.4.0-rc.1.md" "$scratch/result/"
ditto "$build/previews" "$scratch/result/previews"
codesign --verify --strict "$scratch/result/Borno.app"
mv "$scratch/result" "$output"
ln -sfn "releases/$version" build/latest
printf '\nLocal RC: %s/%s\n' "$project" "$output"
cat "$output/SHA256SUMS" "$output/$archive.zip.sha256"
