#!/usr/bin/env bash
set -euo pipefail

# Cross-compile mbedTLS 2.28.8 LTS as a minimal armv7 iOS 6.0 static library
# for SoundCloud6 (enables modern TLS 1.2 AES-GCM / ChaCha20-Poly1305 / SNI
# directly on iPhone 4s iOS 6.1.3 with zero external proxy!).

THEOS_DIR="${THEOS:-$HOME/theos}"
BIN_DIR="$THEOS_DIR/toolchain/linux/iphone/bin"
CC="$BIN_DIR/clang"
if [ -x "$BIN_DIR/llvm-ar" ]; then
    AR="$BIN_DIR/llvm-ar"
elif [ -x "$BIN_DIR/ar" ]; then
    AR="$BIN_DIR/ar"
else
    AR="ar"
fi
if [ -x "$BIN_DIR/llvm-ranlib" ]; then
    RANLIB="$BIN_DIR/llvm-ranlib"
elif [ -x "$BIN_DIR/ranlib" ]; then
    RANLIB="$BIN_DIR/ranlib"
else
    RANLIB="true"
fi
SDK="$THEOS_DIR/sdks/iPhoneOS6.1.sdk"

if [ ! -x "$CC" ]; then
    echo "Error: clang not found at $CC"
    exit 1
fi
if [ ! -d "$SDK" ]; then
    echo "Error: iPhoneOS6.1.sdk not found at $SDK"
    exit 1
fi

MBED_VER="2.28.8"
WORK="/tmp/mbedtls-build"
OUT_DIR="$(pwd)/vendor/mbedtls"

rm -rf "$WORK" "$OUT_DIR"
mkdir -p "$WORK" "$OUT_DIR/include"

echo "==> Downloading mbedTLS $MBED_VER..."
curl -fsSL "https://github.com/Mbed-TLS/mbedtls/archive/refs/tags/v${MBED_VER}.tar.gz" \
    | tar -xz -C "$WORK"

SRC="$WORK/mbedtls-${MBED_VER}"

# Write iOS 6.1.3 safe user config and include it directly from config.h
# so both the static library and Objective-C callers share identical ABI/structs.
cat > "$SRC/include/mbedtls/mbedtls_ios6_config.h" << 'EOF'
#ifndef MBEDTLS_IOS6_CONFIG_H
#define MBEDTLS_IOS6_CONFIG_H

/* Use our arc4random() mbedtls_hardware_poll() — never call iOS 10+ getentropy() */
#define MBEDTLS_NO_PLATFORM_ENTROPY
#define MBEDTLS_ENTROPY_HARDWARE_ALT

/* Custom POSIX socket BIO in SCModernTLSClient.m (no net_sockets/timing/fs/time_date) */
#undef MBEDTLS_NET_C
#undef MBEDTLS_TIMING_C
#undef MBEDTLS_FS_IO
#undef MBEDTLS_PSA_ITS_FILE_C
#undef MBEDTLS_PSA_CRYPTO_STORAGE_C
#undef MBEDTLS_HAVE_TIME_DATE

/* Lean TLS 1.2 client-only build for iPhone 4s (armv7) */
#undef MBEDTLS_SSL_SRV_C
#undef MBEDTLS_SSL_CACHE_C
#undef MBEDTLS_SSL_COOKIE_C
#undef MBEDTLS_SSL_TICKET_C
#undef MBEDTLS_SSL_PROTO_TLS1
#undef MBEDTLS_SSL_PROTO_TLS1_1
#undef MBEDTLS_SSL_CBC_RECORD_SPLITTING
#undef MBEDTLS_SSL_PROTO_DTLS
#undef MBEDTLS_SSL_DTLS_HELLO_VERIFY
#undef MBEDTLS_SSL_DTLS_ANTI_REPLAY
#undef MBEDTLS_SSL_DTLS_BADMAC_LIMIT
#undef MBEDTLS_SSL_DTLS_CLIENT_PORT_REUSE
#undef MBEDTLS_DES_C
#undef MBEDTLS_ARC4_C
#undef MBEDTLS_CAMELLIA_C
#undef MBEDTLS_BLOWFISH_C
#undef MBEDTLS_RIPEMD160_C
#undef MBEDTLS_ARIA_C
#undef MBEDTLS_SELF_TEST

#endif
EOF

python3 - "$SRC/include/mbedtls/config.h" << 'PY'
import sys
p = sys.argv[1]
with open(p, "r", encoding="utf-8") as f:
    txt = f.read()
needle = '#include "mbedtls/check_config.h"'
assert needle in txt, "check_config.h include not found in mbedtls/config.h"
txt = txt.replace(needle, '#include "mbedtls/mbedtls_ios6_config.h"\n' + needle, 1)
with open(p, "w", encoding="utf-8") as f:
    f.write(txt)
PY

CFLAGS="-target armv7-apple-ios6.0 -isysroot $SDK -Os -fPIC -fno-common -I$SRC/include -I$SRC/library -Wno-deprecated-declarations -Wno-unused-function"

OBJ_DIR="$WORK/obj"
mkdir -p "$OBJ_DIR"

echo "==> Compiling mbedTLS $MBED_VER for armv7-apple-ios6.0..."
export CC CFLAGS OBJ_DIR
find "$SRC/library" -maxdepth 1 -name '*.c' | sort | xargs -P "$(nproc)" -I {} bash -c '
    src="$1"
    base="$(basename "$src" .c)"
    "$CC" $CFLAGS -c "$src" -o "$OBJ_DIR/${base}.o"
' _ {}

file "$OBJ_DIR/ssl_tls.o"

echo "==> Archiving libmbedtls_ios6.a..."
"$AR" rcs "$OUT_DIR/libmbedtls_ios6.a" "$OBJ_DIR"/*.o
"$RANLIB" "$OUT_DIR/libmbedtls_ios6.a"
cp -R "$SRC/include/mbedtls" "$OUT_DIR/include/"

rm -rf "$WORK"
ls -lh "$OUT_DIR/libmbedtls_ios6.a"
echo "==> mbedTLS $MBED_VER armv7 static library ready!"
