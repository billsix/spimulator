# Add the `lexical-binding` cookie to this repository's Emacs config

**Created:** 2026-12-04 (William Emerison Six <billsix@gmail.com>, as part of the fleet
sweep github.com/billsix/runClaudeInContainer
`tasks/archive/2026/12/04/emacs-lexical-binding-cookies-fleet.md`).

**Done:** 2026-12-04, on branch `emacs-lexical-binding-cookies`.

Emacs 31.1 (Fedora 45) warns at load about any Emacs Lisp file whose line 1 has no
`lexical-binding` cookie. Every first-party `.emacs.d/*.el` here lacked it, so
`;; -*- lexical-binding: t; -*-` was prepended to 4 files, as
github.com/billsix/runClaudeInContainer
`tasks/reference/coding-standards/emacs-lisp-coding-standard.md` ("Rule 1") requires:

- `entrypoint/dotfiles/.emacs.d/helm.el`
- `entrypoint/dotfiles/.emacs.d/init.el`
- `entrypoint/dotfiles/.emacs.d/install-melpa-packages.el`
- `entrypoint/dotfiles/.emacs.d/preferences.el`

## Checks

- **Behavior unchanged:** the fleet task's hazard scan found no `let` of another
  package's variable, no lookup of a local by name, and no hook `lambda` that captures a
  local in any of these files.
- **Check:** `bash tools/check_lexical_binding_cookie.sh <this repo>` (in
  github.com/billsix/runClaudeInContainer) reported "checked 5 files" with no MISSING
  line. `helm.el` and `preferences.el` still match the other fleet copies they matched
  before (md5 compared across the fleet).
- **Seen in Emacs** after this repository's next `make image` when the image bakes
  `.emacs.d` with `COPY`, at once where `.emacs.d` is mounted.
