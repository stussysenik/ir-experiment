## Tiny seedable LCG RNG (pure, platform-agnostic — both backends).
##
## The layout shuffler needs deterministic randomness so a seed reproduces a layout
## (and so the generator is unit-testable on both C and JS). We use a 64-bit LCG
## (Numerical Recipes coefficients) — more than enough entropy for picking split
## directions and ratios, and no dependency on a platform RNG.

type
  Rng* = ref object
    s*: uint64

proc seedRng*(seed: uint64): Rng =
  ## Create an RNG. A seed of 0 collapses the LCG, so force a non-zero state.
  Rng(s: (seed or 0x9E3779B97F4A7C15'u64))

proc next*(r: Rng): uint64 =
  ## One LCG step, returned as the new raw state.
  r.s = r.s * 6364136223846793005'u64 + 1442695040888963407'u64
  r.s

proc randInt*(r: Rng; a, b: int): int =
  ## Uniform int in [a, b] (inclusive). Returns a if the range is empty.
  if b <= a: return a
  let range = (b - a + 1).uint64
  a + int(next(r) mod range)

proc randFloat*(r: Rng): float =
  ## Uniform float in [0, 1).
  let v = next(r) shr 11   # keep 53 mantissa bits
  float(v) / float(1'u64 shl 53)

proc randBool*(r: Rng): bool =
  (next(r) and 1'u64) == 1'u64

proc pick*[T](r: Rng; items: openArray[T]): T =
  items[randInt(r, 0, items.len - 1)]
