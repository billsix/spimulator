# Replace British English spellings with American English ones

**Completed:** 2026-12-26

**Source:** conversation, 2026-12-26

## What was done

The British spellings in this project's own prose were replaced with the American ones
of github.com/billsix/runClaudeInContainer
`tasks/reference/american-english-spelling.md`. The maintainer asked for the task in
every project and then for it to be done (William Emerison Six <billsix@gmail.com>,
2026-12-26).

- **Changed:** 30 files, 41 words. By top-level folder: tasks 17, examples 15,
  tree-sitter 4, port 2, src 1, tests 1, tools 1.
- **Most frequent:** behaviour 8, parenthesised 7, labelled 4, recognisable 3,
  initialise 2, recognises 2, modelled 2, flavour 2, minimise 1, licence 1,
  uninitialised 1, analyse 1, favours 1, signalling 1, relabelled 1, neighbours 1,
  honours 1, recognised 1, recognise 1.
- **Searched:** `.`; left out: `deps`, `pgu`, `deps`, `pgu/upstreamSource`. `deps/` is
  other projects' code and `pgu/` another author's book. The folders with a
  `.clang-format` that turns formatting off are third-party: `deps`,
  `pgu/upstreamSource`. Never searched: `tasks/archive/`, `tasks/review/`, vendored
  Emacs packages, patches and license texts.

## What counts as prose

Markdown, reStructuredText and Org text outside code spans and code blocks, and the
comment lines of source files. A word was left alone when it touched a character that
joins the parts of a name, a path, a flag or a call, when it was in mixed case
(`wxColour`), or when it sat in a link or a slug.

## Left as it was

- **Identifiers and code** (open question 1, decided as recommended: prose only). Still
  spelled the British way in names and strings, most frequent first: `initialise` (3),
  `flavour` (3), `centre` (1), `uninitialised` (1), `initialised` (1). Renaming them is
  a change to the code, and for a published name a breaking one.
- **Docstrings and trailing comments.** Only whole comment lines were read.
- **Anchors.** A heading that changed has a new anchor; links to the old one were not
  looked for.

## Method and checks

- `tasks/adhoc/american-english-spelling-sweep/fix.py`, removed with this record's
  archive commit. Second run: no file changed.
- Changed Markdown: rewrapped with `mdformat`.
- Changed Python: none changed. Other source files: every one has as many lines added as
  removed, comment lines only.
- **Not run:** this project's own format gate and tests. The change is words inside
  comments and documents, none longer than the word it replaced.
