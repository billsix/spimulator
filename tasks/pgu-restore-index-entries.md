# pgu book: restore upstream's index entries where the text still uses them

**Status:** in progress (go-ahead William Emerison Six <billsix@gmail.com>, 2026-12-21)

**Priority:** 4

**Difficulty:** 4

**Source:** `tasks/pgu-port-review.md`, finding 4.

## BLUF

Upstream marks 775 index terms; the conversion dropped them all, and the MIPS rewrite
changed much of the text, so many terms (`movl`, `%eax`, `int`) no longer describe it.
Done means each upstream term whose words still appear in the block it aligns to is an
`.. index::` entry there, the others are left out, and the book builds with an index.

## Plan

Reuse the x86 book's one-off script (programmingFromTheGroundUp
`tasks/archive/2026/12/21/book-restore-index-entries.md`), with one added rule: keep a
term only when its primary text (or, for a register or instruction name, the name
itself) occurs in the block where it lands.
