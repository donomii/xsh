#!/bin/sh
set -eu

VERSION="0.1.1"
MAC_ARCHIVE="xsh-v0.1.1-macos-universal2.tar.gz"
MAC_SHA256="0859fcbac1c64e89ec7cf8cd0d21825edefc99aa8ba777ae068c01c8caabdb14"
SRC_ARCHIVE="xsh-v0.1.1-source.tar.gz"
SRC_SHA256="7fd7f0012122e581c7fb5636f481304f53a8037d40aa44e0acdeb828156171db"
BASE_URL="${XSH_INSTALL_BASE:-https://xsh.graubl.com}"

verify_sha256() {
    if command -v shasum >/dev/null 2>&1; then
        printf '%s  %s\n' "$2" "$1" | shasum -a 256 -c -
    elif command -v sha256sum >/dev/null 2>&1; then
        printf '%s  %s\n' "$2" "$1" | sha256sum -c -
    else
        echo "Need shasum or sha256sum to verify $1" >&2
        exit 1
    fi
}

fetch_archive() {
    curl -q -fsSL --retry 2 "$BASE_URL/$1" -o "$1"
    verify_sha256 "$1" "$2"
    tar -xzf "$1"
}

link_command() {
    target="$release/bin/$1"
    dest="$bin/$1"
    backup="$bin/.$1.before-xsh-$VERSION"
    if [ -L "$dest" ] && [ "$(readlink "$dest")" = "$target" ]; then
        return
    elif [ -d "$dest" ]; then
        echo "Cannot replace directory $dest" >&2
        exit 1
    elif [ -e "$dest" ] || [ -L "$dest" ]; then
        if [ -e "$backup" ] || [ -L "$backup" ]; then
            echo "Refusing to overwrite existing backup $backup" >&2
            exit 1
        else
            mv "$dest" "$backup"
            echo "Backed up previous $1 to $backup"
        fi
    fi
    ln -s "$target" "$dest"
}

configure_path() {
    for tool in xsh xshc; do
        if [ "$(command -v "$tool" || true)" != "$bin/$tool" ]; then
            update_profile
            return
        fi
    done
}

update_profile() {
    case "${SHELL:-/bin/sh}" in
        */zsh) profile="${ZDOTDIR:-$HOME}/.zshrc" ;;
        */bash)
            profile="$HOME/.bashrc"
            for candidate in "$HOME/.bash_profile" "$HOME/.bash_login" "$HOME/.bashrc" "$HOME/.profile"; do
                if [ -f "$candidate" ]; then
                    profile="$candidate"
                    break
                fi
            done ;;
        *) profile="$HOME/.profile" ;;
    esac
    line='export PATH="$HOME/.local/bin:$PATH"'
    if [ -f "$profile" ] && grep -Fqx "$line" "$profile"; then
        echo "PATH already includes $bin in $profile."
    else
        printf '\n%s\n' "$line" >> "$profile"
        echo "Added $bin to PATH in $profile."
    fi
    printf 'Open a new shell or run:\n  %s\n' "$line"
}

install_xsh() {
    workdir=$(mktemp -d "${TMPDIR:-/tmp}/xsh-install.XXXXXX")
    trap 'rm -rf "$workdir"' EXIT INT TERM
    cd "$workdir"

    bin="$HOME/.local/bin"
    release="$HOME/.local/libexec/xsh-$VERSION"
    mkdir -p "$bin" "$HOME/.local/libexec"

    if [ "${XSH_FROM_SOURCE:-0}" != "1" ] && [ "$(uname -s)" = "Darwin" ] && [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 11 ]; then
        fetch_archive "$MAC_ARCHIVE" "$MAC_SHA256"
        codesign --verify --strict "xsh-v$VERSION/bin/xsh"
        codesign --verify --strict "xsh-v$VERSION/bin/xshc"
        rm -rf "$release"
        mv "xsh-v$VERSION" "$release"
    else
        if ! command -v "${CC:-cc}" >/dev/null 2>&1; then
            echo "Need a C11 compiler (CC=${CC:-cc}) to bootstrap xsh from source." >&2
            exit 1
        fi
        fetch_archive "$SRC_ARCHIVE" "$SRC_SHA256"
        (cd "xsh-v$VERSION" && PREFIX="$release" ./install.sh)
    fi

    for tool in xsh xshc; do
        link_command "$tool"
    done
    "$bin/xsh" -c 'if [eq [+ 2 2] 4] { when 0 { id 0 } } else { exit 1 }'
    echo "Installed xsh and xshc ($VERSION) in $bin."
    configure_path
}

install_xsh
