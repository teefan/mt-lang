#!/usr/bin/env bash
# install.sh — install a Milk Tea release archive or fetch a published release.
#
# Usage:
#   ./install.sh [latest|VERSION] [--prefix DIR] [--bin-dir DIR] [--force] [--dry-run]
#   ./install.sh --uninstall [latest|VERSION] [--prefix DIR] [--bin-dir DIR] [--dry-run]
#
# With no target, an extracted archive installs its bundled version and a source
# checkout installs the latest published release.  `latest` always resolves the
# newest published release; `VERSION` fetches that release.  A fetched archive
# is checksum-verified before its bundled installer runs.
#
# Defaults:
#   --prefix   ~/.local/opt/mtc
#   --bin-dir  ~/.local/bin
#
# Layout:
#   PREFIX/<version>/          the complete archive (bin/, std/, docs/, ...)
#   PREFIX/current -> <version>
#   BIN_DIR/mtc -> PREFIX/current/bin/mtc
#
# The compiler resolves std/ and docs/ from its own executable path, so the
# whole archive is installed and only the binary is symlinked into BIN_DIR.
# A symlink PREFIX is refused so a manual layout is never nested into.
# Shell startup files are never edited; when BIN_DIR is not on PATH the script
# prints the line to add.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PREFIX="${HOME}/.local/opt/mtc"
BIN_DIR="${HOME}/.local/bin"
FORCE=0
DRY_RUN=0
UNINSTALL=0
TARGET=""
RELEASE_REPO="teefan/mt-lang"
RELEASE_BASE="https://github.com/${RELEASE_REPO}/releases/download"

usage() {
    cat <<'EOF'
Install a Milk Tea release.

Usage:
  ./install.sh [latest|VERSION] [--prefix DIR] [--bin-dir DIR] [--force] [--dry-run]
  ./install.sh --uninstall [latest|VERSION] [--prefix DIR] [--bin-dir DIR] [--dry-run]

Target:
  (none)           An extracted archive installs its bundled version; a source
                   checkout installs the latest published release.
  latest           Resolve and install the newest published release.
  VERSION          Install that published release (for example 0.33.0).

Options:
  --prefix DIR     Install root (default: ~/.local/opt/mtc).
                   Versions live in DIR/<version>; DIR/current is a symlink.
  --bin-dir DIR    Where to link mtc (default: ~/.local/bin).
  --force          Replace an existing version or a non-symlink at the link
                   paths.
  --dry-run        Print the actions without changing anything.
  --uninstall      Remove the selected version and its links.
  -h, --help       Show this help.
EOF
}

fail() {
    echo "install.sh: $*" >&2
    exit 1
}

run() {
    if [ "$DRY_RUN" = 1 ]; then
        echo "would: $*"
    else
        "$@"
    fi
}

fetch() {
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --retry 2 --max-time 180 -o "$2" "$1"
    elif command -v wget >/dev/null 2>&1; then
        wget -q --timeout=60 -O "$2" "$1"
    else
        fail "curl or wget is required to download a release"
    fi
}

resolve_latest() {
    local tag=""
    local url=""
    if command -v curl >/dev/null 2>&1; then
        tag="$(curl -fsSL --max-time 20 "https://api.github.com/repos/${RELEASE_REPO}/releases/latest" 2>/dev/null \
            | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)" || true
        if [ -z "$tag" ]; then
            url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' --max-time 20 \
                "https://github.com/${RELEASE_REPO}/releases/latest" 2>/dev/null)" || true
            tag="${url##*/}"
        fi
    elif command -v wget >/dev/null 2>&1; then
        tag="$(wget -qO- --timeout=20 "https://api.github.com/repos/${RELEASE_REPO}/releases/latest" 2>/dev/null \
            | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)" || true
    fi
    tag="${tag#v}"
    printf '%s\n' "$tag"
}

while [ $# -gt 0 ]; do
    case "$1" in
        --prefix)
            [ $# -ge 2 ] || fail "--prefix needs a directory"
            PREFIX="$2"
            shift 2
            ;;
        --prefix=*)
            PREFIX="${1#--prefix=}"
            shift
            ;;
        --bin-dir)
            [ $# -ge 2 ] || fail "--bin-dir needs a directory"
            BIN_DIR="$2"
            shift 2
            ;;
        --bin-dir=*)
            BIN_DIR="${1#--bin-dir=}"
            shift
            ;;
        --force)
            FORCE=1
            shift
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        --uninstall)
            UNINSTALL=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -*)
            fail "unknown option: $1 (try --help)"
            ;;
        *)
            [ -z "$TARGET" ] || fail "only one version may be given"
            TARGET="$1"
            shift
            ;;
    esac
done

ARCHIVE_VERSION=""
if [ -f "$SCRIPT_DIR/VERSION" ] && [ -x "$SCRIPT_DIR/bin/mtc" ]; then
    ARCHIVE_VERSION="$(cat "$SCRIPT_DIR/VERSION")"
    [ -n "$ARCHIVE_VERSION" ] || fail "VERSION is empty"
fi

if [ -z "$TARGET" ]; then
    if [ -n "$ARCHIVE_VERSION" ]; then
        TARGET="$ARCHIVE_VERSION"
    else
        TARGET="latest"
    fi
fi

if [ "$TARGET" = "latest" ]; then
    TARGET="$(resolve_latest)"
    [ -n "$TARGET" ] || fail "cannot resolve the latest release; check the network or pass a version"
fi
TARGET="${TARGET#v}"
printf '%s' "$TARGET" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+([-+][A-Za-z0-9._-]+)?$' \
    || fail "invalid version: $TARGET"
VERSION="$TARGET"

if [ -L "$PREFIX" ]; then
    fail "$PREFIX is a symlink; refusing to install through it. Choose a real directory or remove the old layout first."
fi

INSTALL_DIR="$PREFIX/$VERSION"
CURRENT="$PREFIX/current"
BIN_LINK="$BIN_DIR/mtc"

if [ "$UNINSTALL" = 1 ]; then
    [ -d "$INSTALL_DIR" ] || fail "$INSTALL_DIR is not installed"

    if [ "$DRY_RUN" = 1 ]; then
        echo "would remove $INSTALL_DIR"
        echo "would remove $CURRENT and $BIN_LINK when they point at it"
        exit 0
    fi

    if [ -L "$CURRENT" ] && [ "$(readlink -f "$CURRENT")" = "$(readlink -f "$INSTALL_DIR")" ]; then
        rm -f "$CURRENT"
    fi
    if [ -L "$BIN_LINK" ]; then
        case "$(readlink "$BIN_LINK")" in
            "$PREFIX"/*) rm -f "$BIN_LINK" ;;
        esac
    fi
    rm -rf "$INSTALL_DIR"
    echo "uninstalled mtc $VERSION from $PREFIX"
    exit 0
fi

if [ -e "$BIN_LINK" ] && [ ! -L "$BIN_LINK" ]; then
    [ "$FORCE" = 1 ] || fail "refusing to overwrite $BIN_LINK (not a symlink); use --force"
    run rm -rf "$BIN_LINK"
fi
if [ -e "$CURRENT" ] && [ ! -L "$CURRENT" ]; then
    [ "$FORCE" = 1 ] || fail "refusing to overwrite $CURRENT (not a symlink); use --force"
    run rm -rf "$CURRENT"
fi

if [ -n "$ARCHIVE_VERSION" ] && [ "$VERSION" = "$ARCHIVE_VERSION" ]; then
    REPORTED="$("$SCRIPT_DIR/bin/mtc" version)"
    [ "$REPORTED" = "mtc $VERSION" ] || fail "archive compiler reports '$REPORTED', expected 'mtc $VERSION'"

    if [ -d "$INSTALL_DIR" ] && [ "$FORCE" != 1 ]; then
        echo "mtc $VERSION is already installed at $INSTALL_DIR"
    else
        if [ "$DRY_RUN" = 1 ]; then
            echo "would install mtc $VERSION to $INSTALL_DIR"
            echo "would link $CURRENT -> $VERSION"
            echo "would link $BIN_LINK -> $CURRENT/bin/mtc"
            exit 0
        fi

        mkdir -p "$PREFIX" "$BIN_DIR"
        TMP="$(mktemp -d "$PREFIX/.install.XXXXXX")"
        cleanup() {
            if [ -n "${TMP:-}" ]; then
                rm -rf "$TMP"
            fi
        }
        trap cleanup EXIT

        cp -a "$SCRIPT_DIR/." "$TMP/"
        COPIED="$("$TMP/bin/mtc" version)"
        [ "$COPIED" = "mtc $VERSION" ] || fail "installed compiler reports '$COPIED'"

        if [ -e "$INSTALL_DIR" ]; then
            rm -rf "$INSTALL_DIR"
        fi
        mv "$TMP" "$INSTALL_DIR"
        TMP=""
        echo "installed mtc $VERSION to $INSTALL_DIR"
    fi
else
    PLATFORM="$(uname -s | tr '[:upper:]' '[:lower:]')-$(uname -m)"
    NAME="mtc-$VERSION-$PLATFORM"
    URL="$RELEASE_BASE/v$VERSION/$NAME.tar.gz"

    if [ -d "$INSTALL_DIR" ] && [ "$FORCE" != 1 ]; then
        echo "mtc $VERSION is already installed at $INSTALL_DIR"
    else
        if [ "$DRY_RUN" = 1 ]; then
            echo "would download $URL"
            echo "would verify $URL.sha256"
            echo "would install the extracted archive to $INSTALL_DIR"
            exit 0
        fi

        command -v tar >/dev/null 2>&1 || fail "tar is required to install a release"
        command -v sha256sum >/dev/null 2>&1 || fail "sha256sum is required to verify a release"
        TMP="$(mktemp -d "${TMPDIR:-/tmp}/mtc-install-XXXXXX")"
        cleanup() {
            if [ -n "${TMP:-}" ]; then
                rm -rf "$TMP"
            fi
        }
        trap cleanup EXIT

        echo "downloading mtc $VERSION ($PLATFORM)"
        fetch "$URL" "$TMP/$NAME.tar.gz"
        fetch "$URL.sha256" "$TMP/$NAME.tar.gz.sha256"
        (cd "$TMP" && sha256sum -c "$NAME.tar.gz.sha256") || fail "checksum verification failed"
        tar xzf "$TMP/$NAME.tar.gz" -C "$TMP"
        INNER="$TMP/$NAME/install.sh"
        [ -x "$INNER" ] || fail "downloaded archive has no install.sh"

        INNER_ARGS=(--prefix "$PREFIX" --bin-dir "$BIN_DIR")
        if [ "$FORCE" = 1 ]; then
            INNER_ARGS+=(--force)
        fi
        "$INNER" "${INNER_ARGS[@]}"
        exit 0
    fi
fi

run ln -sfn "$VERSION" "$CURRENT"
run ln -sfn "$CURRENT/bin/mtc" "$BIN_LINK"

case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *)
        echo
        echo "$BIN_DIR is not on PATH. Add this to your shell startup file:"
        echo "  export PATH=\"$BIN_DIR:\$PATH\""
        ;;
esac

if [ "$DRY_RUN" = 0 ]; then
    INSTALLED="$("$BIN_LINK" version)"
    [ "$INSTALLED" = "mtc $VERSION" ] || fail "$BIN_LINK reports '$INSTALLED'"
    echo "mtc $VERSION is ready at $BIN_LINK"
fi
