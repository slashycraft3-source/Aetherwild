#!/usr/bin/env bash
# Builds the arm64 APK. Needs ANDROID_HOME (build-tools 34, platform 34, NDK), a JDK and
# the Rust target aarch64-linux-android. Run from anywhere.
set -euo pipefail
cd "$(dirname "$0")/.."
NDK="${ANDROID_NDK:-$ANDROID_HOME/ndk/28.1.13356709}"
BIN="$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin"
BT="$ANDROID_HOME/build-tools/34.0.0"
JAR="$ANDROID_HOME/platforms/android-34/android.jar"
OUT=target/apk

export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$BIN/aarch64-linux-android28-clang"
export CC_aarch64_linux_android="$BIN/aarch64-linux-android28-clang"
export CXX_aarch64_linux_android="$BIN/aarch64-linux-android28-clang++"
export AR_aarch64_linux_android="$BIN/llvm-ar"
cargo build --release --lib --target aarch64-linux-android

rm -rf "$OUT" && mkdir -p "$OUT/lib/arm64-v8a" "$OUT/classes" "$OUT/dex"
cp target/aarch64-linux-android/release/libaether.so "$OUT/lib/arm64-v8a/"
javac --release 11 -classpath "$JAR" -d "$OUT/classes" android/java/com/projectearth/aether/MainActivity.java
"$BT/d8" --release --min-api 28 --lib "$JAR" --output "$OUT/dex" $(find "$OUT/classes" -name '*.class')
"$BT/aapt2" compile --dir android/res -o "$OUT/res.zip"
"$BT/aapt2" link -I "$JAR" --manifest android/AndroidManifest.xml -o "$OUT/unaligned.apk" "$OUT/res.zip"
(cd "$OUT/dex" && zip -q ../unaligned.apk classes.dex)
(cd "$OUT" && zip -qr unaligned.apk lib)
"$BT/zipalign" -f -p 4 "$OUT/unaligned.apk" "$OUT/aligned.apk"

# Throw-away signing key: uninstall the previous build before installing a new one.
keytool -genkeypair -keystore "$OUT/key.jks" -alias key -storepass android -keypass android \
  -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=Aether,O=Aether,C=US"
"$BT/apksigner" sign --ks "$OUT/key.jks" --ks-pass pass:android --out "$OUT/AetherEngine.apk" "$OUT/aligned.apk"
"$BT/apksigner" verify "$OUT/AetherEngine.apk"
ls -l "$OUT/AetherEngine.apk"
