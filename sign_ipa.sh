#!/bin/bash

# IPA signing script using the zsign engine bundled with the FreeSign project.
#
# The script compiles the zsign command-line tool from the project sources on
# macOS (OpenSSL 3 + zlib required) and signs the unsigned IPA produced by
# build_unsigned_ipa.sh.
#
# Usage:
#   ./sign_ipa.sh                          Show available signing options
#   ./sign_ipa.sh --adhoc                  Create an ad-hoc signed IPA
#   ./sign_ipa.sh --p12 cert.p12 --password pass --profile dev.mobileprovision
#   ./sign_ipa.sh --output path/to/out.ipa ... (works with any mode above)

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

UNSIGNED_IPA="$SCRIPT_DIR/build/FreeSign.ipa"
ZSIGN_BUILD_DIR="$SCRIPT_DIR/build/zsign"
ZSIGN_BIN="$ZSIGN_BUILD_DIR/zsign"
OUTPUT_IPA="$SCRIPT_DIR/build/FreeSign_signed.ipa"

MODE=""
P12_PATH=""
P12_PASSWORD=""
PROFILE_PATH=""

while [ $# -gt 0 ]; do
    case "$1" in
        --adhoc)      MODE="adhoc" ;;
        --p12)        P12_PATH="$2"; MODE="p12"; shift ;;
        --password)   P12_PASSWORD="$2"; shift ;;
        --profile)    PROFILE_PATH="$2"; shift ;;
        --output)     OUTPUT_IPA="$2"; shift ;;
        *)
            echo -e "${RED}Unknown option: $1${NC}"
            echo "Usage: $0 [--adhoc | --p12 PATH [--password PASS] --profile PATH] [--output PATH]"
            exit 1
            ;;
    esac
    shift
done

if [ ! -f "$UNSIGNED_IPA" ]; then
    echo -e "${RED}Error: No unsigned IPA found at $UNSIGNED_IPA${NC}"
    echo -e "Please run ${YELLOW}./build_unsigned_ipa.sh${NC} first"
    exit 1
fi

echo -e "${GREEN}=== FreeSign IPA Signing Script ===${NC}"
echo ""

# ---------------------------------------------------------------
# Build the zsign CLI from the bundled engine sources.
# ---------------------------------------------------------------
if [ ! -x "$ZSIGN_BIN" ]; then
    OPENSSL_PREFIX="$(brew --prefix openssl@3 2>/dev/null || true)"
    if [ -z "$OPENSSL_PREFIX" ] || [ ! -d "$OPENSSL_PREFIX/include/openssl" ]; then
        echo -e "${RED}Error: OpenSSL 3 development headers are required.${NC}"
        echo -e "Install them with ${YELLOW}brew install openssl@3${NC} and re-run this script."
        exit 1
    fi

    mkdir -p "$ZSIGN_BUILD_DIR"

    CPP_SOURCES=(
        "zsign.cpp" "signing.cpp" "macho.cpp" "bundle.cpp" "archo.cpp"
        "certcheck.cpp" "metadata.cpp" "openssl.cpp"
        "common/json.cpp" "common/fs.cpp" "common/sha.cpp" "common/log.cpp"
        "common/util.cpp" "common/timer.cpp" "common/archive.cpp"
    )
    C_SOURCES=(
        "zip.c" "unzip.c" "ioapi.c" "mztools.c"
        "compress.c" "crc32.c" "deflate.c" "gzclose.c" "gzlib.c" "gzwrite.c"
        "gzread.c" "infback.c" "inffast.c" "inflate.c" "inftrees.c"
        "uncompr.c" "zutil.c" "trees.c"
        "third-party/zlib/adler32.c" "third-party/zlib/inffast.c"
    )

    echo -e "${YELLOW}Compiling zsign (this may take a while)...${NC}"
    # shellcheck disable=SC2086
    clang++ -std=c++17 -O2 \
        -DZSIGN_VERSION='"1.0.0"' \
        -I"$SCRIPT_DIR" -I"$SCRIPT_DIR/common" -I"$OPENSSL_PREFIX/include" \
        -o "$ZSIGN_BIN" \
        "${CPP_SOURCES[@]}" \
        -x c "${C_SOURCES[@]}" \
        -L"$OPENSSL_PREFIX/lib" -lcrypto -lz
    echo -e "${GREEN}zsign built: ${YELLOW}$ZSIGN_BIN${NC}"
fi

# ---------------------------------------------------------------
# Sign according to the requested mode.
# ---------------------------------------------------------------
ZSIGN_ARGS=()
case "$MODE" in
    adhoc)
        ZSIGN_ARGS+=("-a")
        ;;
    p12)
        if [ ! -f "$P12_PATH" ]; then
            echo -e "${RED}Error: p12 file not found: $P12_PATH${NC}"
            exit 1
        fi
        if [ -z "$PROFILE_PATH" ]; then
            echo -e "${RED}Error: --profile PATH is required when signing with --p12.${NC}"
            exit 1
        fi
        ZSIGN_ARGS+=("-k" "$P12_PATH")
        [ -n "$P12_PASSWORD" ] && ZSIGN_ARGS+=("-p" "$P12_PASSWORD")
        ZSIGN_ARGS+=("-m" "$PROFILE_PATH")
        ;;
    *)
        echo -e "${YELLOW}No signing mode selected.${NC}"
        echo ""
        echo "Options:"
        echo "  --adhoc                      Ad-hoc signing (no certificate needed)"
        echo "  --p12 PATH                   Sign with a p12 certificate"
        echo "  --password PASS              Password for the p12 certificate"
        echo "  --profile PATH               Provisioning profile for p12 signing"
        echo "  --output PATH                Output IPA path (default: $OUTPUT_IPA)"
        echo ""
        echo "Example:"
        echo "  $0 --adhoc"
        echo "  $0 --p12 cert.p12 --password secret --profile dev.mobileprovision"
        exit 0
        ;;
esac

echo -e "${GREEN}Signing:${NC} $UNSIGNED_IPA"
"$ZSIGN_BIN" "${ZSIGN_ARGS[@]}" -o "$OUTPUT_IPA" "$UNSIGNED_IPA"

if [ -f "$OUTPUT_IPA" ]; then
    echo -e "${GREEN}✓ Signed IPA created: ${YELLOW}$OUTPUT_IPA${NC}"
else
    echo -e "${RED}Error: Failed to create signed IPA${NC}"
    exit 1
fi
