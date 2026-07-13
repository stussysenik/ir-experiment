# OpenSpec conventions for this repo

- `openspec/changes/<id>/` holds one change proposal: `proposal.md` (why/what),
  `design.md` (architecture & invariants), `tasks.md` (implementation checklist).
- `SPEC.md` remains the runtime contract. A change proposal, once approved, is folded
  into `SPEC.md` as a milestone section by the implementer (that folding is a task in
  `tasks.md`), and `scripts/verify.sh mN` remains the only definition of done.
- Archive a completed change by moving its directory to `openspec/archive/`.
- Engineering rules in `SPEC.md` §5 (strict style, failing-test-first, no app-specific
  behavior in the runtime, SPEC/schema/types agree at every milestone boundary) apply to
  all change work.
