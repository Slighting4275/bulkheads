#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

SAFEC23_BIN="${SAFEC23_BIN:-safec23}"
CHECK_PUBLIC=0
UPDATE_PUBLIC=0
OUT_DIR=""

usage() {
    cat <<'EOF'
Usage: ./scripts/verify_and_build.sh [OPTIONS]

Deterministically verifies the Bulkheads sparse index and tarballs, rebuilds
the static web catalog, and assembles the combined publish tree.

Options:
  --safec23 <path>   Path to safec23 binary (default: $SAFEC23_BIN or "safec23")
  --check-public     Diff freshly built publish tree against committed public/
  --update-public    Refresh committed site/ and public/ from verified sources
  --out-dir <dir>    Write the freshly assembled publish tree to <dir>
  -h, --help         Show this help message
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --safec23)
            if [ "$#" -lt 2 ]; then
                echo "ERROR: --safec23 requires a path argument" >&2
                exit 2
            fi
            SAFEC23_BIN="$2"
            shift 2
            ;;
        --check-public)
            CHECK_PUBLIC=1
            shift
            ;;
        --update-public)
            UPDATE_PUBLIC=1
            shift
            ;;
        --out-dir)
            if [ "$#" -lt 2 ]; then
                echo "ERROR: --out-dir requires a directory argument" >&2
                exit 2
            fi
            OUT_DIR="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "ERROR: unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [ "$CHECK_PUBLIC" -eq 1 ] && [ "$UPDATE_PUBLIC" -eq 1 ]; then
    echo "ERROR: --check-public and --update-public are mutually exclusive" >&2
    exit 2
fi

if [[ "$SAFEC23_BIN" == */* ]]; then
    if [ ! -x "$SAFEC23_BIN" ]; then
        echo "ERROR: safec23 binary is not executable: $SAFEC23_BIN" >&2
        exit 1
    fi
else
    if ! SAFEC23_BIN="$(command -v "$SAFEC23_BIN")"; then
        echo "ERROR: safec23 binary not found in PATH (set SAFEC23_BIN or pass --safec23)" >&2
        exit 1
    fi
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/bulkheads-stage.XXXXXX")"
cleanup() {
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

STAGE_SITE="$WORK_DIR/site"
STAGE_PUBLIC="$WORK_DIR/public"

cd "$REPO_ROOT"

echo "==> 1. Verifying sparse index and release tarballs"
"$SAFEC23_BIN" pkg registry-verify index --tarballs dl

echo "==> 2. Generating static catalog into clean staging directory"
"$SAFEC23_BIN" pkg registry-site index -o "$STAGE_SITE"

echo "==> 3. Assembling fresh publish tree"
mkdir -p "$STAGE_PUBLIC"
cp -a index/. "$STAGE_PUBLIC/"
cp -a dl "$STAGE_PUBLIC/dl"
cp -a "$STAGE_SITE/." "$STAGE_PUBLIC/"
: > "$STAGE_PUBLIC/.nojekyll"

if [ -n "$OUT_DIR" ]; then
    case "$OUT_DIR" in
        /*) ABS_OUT="$OUT_DIR" ;;
        *)  ABS_OUT="$REPO_ROOT/$OUT_DIR" ;;
    esac
    rm -rf "$ABS_OUT"
    mkdir -p "$(dirname "$ABS_OUT")"
    cp -a "$STAGE_PUBLIC" "$ABS_OUT"
    chmod -R a+rX "$ABS_OUT"
    echo "Wrote verified publish tree to $ABS_OUT"
fi

if [ "$CHECK_PUBLIC" -eq 1 ]; then
    echo "==> 4. Checking committed public/ matches freshly generated publish tree"
    if [ ! -d "$REPO_ROOT/public" ]; then
        echo "ERROR: committed public/ directory is missing." >&2
        exit 1
    fi
    if ! diff -ruN --no-dereference "$STAGE_PUBLIC" "$REPO_ROOT/public"; then
        echo "ERROR: committed public/ is out of date with index/ + dl/ + registry-site output." >&2
        echo "Run './scripts/verify_and_build.sh --update-public' locally and commit the result." >&2
        exit 1
    fi
    echo "OK: committed public/ matches freshly generated publish tree byte-for-byte."
fi

if [ "$UPDATE_PUBLIC" -eq 1 ]; then
    echo "==> 4. Updating committed site/ and public/"
    rm -rf "$REPO_ROOT/site" "$REPO_ROOT/public"
    cp -a "$STAGE_SITE" "$REPO_ROOT/site"
    cp -a "$STAGE_PUBLIC" "$REPO_ROOT/public"
    echo "Updated site/ and public/ cleanly."
fi
