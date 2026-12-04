# Add the `lexical-binding` cookie to this repository's Emacs config

**Status:** in progress

**Priority:** 3

**Difficulty:** 1

**Created:** 2026-12-04 (William Emerison Six <billsix@gmail.com>, as part of the fleet
sweep github.com/billsix/runClaudeInContainer
`tasks/archive/2026/12/04/emacs-lexical-binding-cookies-fleet.md`).

## BLUF

Emacs 31.1 (Fedora 45) warns at load about any Emacs Lisp file whose line 1 has no
`lexical-binding` cookie, and every `.emacs.d/*.el` here lacks it. Prepend
`;; -*- lexical-binding: t; -*-` to each, as github.com/billsix/runClaudeInContainer
`tasks/reference/emacs-lisp-coding-standard.md` ("Rule 1") requires. Done means that
repository's `tools/check_lexical_binding_cookie.sh` passes here.
