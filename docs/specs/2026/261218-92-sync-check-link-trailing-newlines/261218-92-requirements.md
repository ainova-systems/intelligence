---
key: 261218-92
title: Sync check compares link targets byte for byte, trailing newlines included
tracker_item_id: 92
tracker_item_url: https://github.com/ainova-systems/intelligence/issues/92
source: GitHub issue, captured by the Operator plan run
source_format: verbatim
---

# 261218-92 Sync check compares link targets byte for byte

Small, clear scope: the brief names the defect, the expected verdicts, the
portability floor and the regression, so no interview was held.

## Source as captured

> **Sync check treats link targets that differ only by trailing newlines as the same** (issue #92, opened by the maintainer, no maintainer comments)
>
> `sync --check` compares a generated symlink by its literal target text, but a target that differs from the render only by trailing newlines reports `same`: the target is read through command substitution, which drops trailing newlines, and the private copy the check renders in rebuilds such a link without them.
>
> Make every byte of a link target significant in the comparison, trailing newlines included: an unchanged target ending in a newline reports `same`, and a target that differs only by a trailing newline reports `differs`. The private copy keeps every link target exactly as the project holds it. Keep Bash 3.2 and GNU/BSD portability, and add a regression for both cases.
>
> This was found while planning #62 and kept out of it, which changes performance only and leaves the check's verdict as it is.
