#!/usr/bin/env bash
# Run check_definition.el headless in the project container:
#   make shell-exec SCRIPT=tasks/adhoc/clangd-compile-commands-path-mismatch/check_definition.sh
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
home="$(mktemp -d)"
trap 'rm -rf "$home"' EXIT
ln -s /root/.emacs.d "$home/.emacs.d"
HOME="$home" emacs --batch -l "$here/check_definition.el"
