# Galixir multivector exponential and logarithm: implementation handoff

## Goal

Add general multivector `exp/1` and `log/1` operations to Galixir, available on the generated algebra modules for PGA2, PGA3, PGA4, CGA2, CGA3, and other algebras using `Galixir.GeometricAlgebra`.

Keep these separate from motor-specific helpers. A geometric-algebra exponential is defined for any finite multivector in a finite-dimensional associative algebra; a real logarithm is not defined for every multivector and requires a numerical/domain policy.

## Findings in the current checkout

- `Galixir.GeometricAlgebra` generates modules with a common `%__MODULE__{data: tuple}` representation and common operations (`new/0`, `one/0`, `add/2`, `sub/2`, `scale/2`, `gp/2`, `grade/2`, etc.). A reusable implementation can be generated inside each algebra module and call those functions directly. There is no need to pass the algebra module around or use dynamic dispatch.
- The natural integration point is a new `Galixir.Generator` implementation, registered in `Galixir.GeneratorRegistry`. Its quoted functions should use the generated module's local operations. Check method-name conflicts before registering `exp/1` and `log/1`.
- The current Galixir PGA3 API has `motor_exp/1`, `motor_log/1`, and `motor_pow/2`. Its docs explicitly limit these to translation motors; they are not general bivector exponential/logarithm functions. In particular, `motor_log/1` divides the grade-2 part by the scalar coefficient and is unsuitable for general rotations/screws.
- `Geomextric.Bodies.exp/1` and `log/1` duplicate that specialized PGA3 formula. `Geomextric.Bodies.pow/2` composes those operations. Do not silently replace these with general `exp/1` and `log/1` until comparison tests verify behavior for all callers. The one current direct use found is `make_trace/…` through `pow/2`.
- `GeomextricWeb.CGA3Motor` currently uses a Taylor exponential with repeated squaring and a logarithm formed by repeated square roots followed by a Mercator series. `motor?/2` additionally checks even grades, unit reverse product, and preservation of CGA infinity. That final condition is CGA3 rigid-motion policy, not a generic algebra operation.
- An earlier run of the CGA3 interpolation tests overflowed during repeated square-root series evaluation for a two-plane motor. The current root-reduction method should therefore be treated as experimental until the motor round-trip tests pass. Doctests on scalar examples alone are insufficient.

## Mathematical scope and design

### Exponential

For a unital associative algebra, define

`exp(X) = 1 + X + X^2/2! + X^3/3! + ...`,

where powers use `gp/2`. This applies to scalar, blade, and mixed-grade multivectors; it is not limited to bivectors or motors.

A practical implementation is a scaled Taylor series:

1. Measure the coefficient-vector size of `X`.
2. Scale `X` down by `2^s` so the series argument is modest.
3. Sum `1 + X + X²/2! + ...` using repeated geometric products.
4. Square the result `s` times.

The scale measure should be the Euclidean L2 norm of the coefficient tuple, not Galixir's metric-dependent algebra `norm/1`. In indefinite or degenerate metrics, the latter can be negative/zero for nonzero elements and is not suitable for convergence control. Accumulate the coefficient norm with max-scaling (`m * sqrt(sum((c/m)^2))`) to avoid overflow in the sum of squares.

Use a stable recurrence for Taylor terms:

`term_k = gp(term_(k-1), X) / k`

and accumulate `sum += term_k`. Keep operation ordering and term counts documented and tested. Consider a convergence/finite-value check instead of relying solely on a fixed truncation count.

### Logarithm

There is no globally valid real `log/1` for arbitrary multivectors. There are branch choices, singular/noninvertible values, and values with no real logarithm. Its API must state its supported domain and report non-convergence/domain errors rather than silently returning an exploding approximation.

The current local approach expands `sqrt(1 + X)` as a binomial series, repeats that to move near identity, then applies

`log(1 + X) = X - X²/2 + X³/3 - ...`.

Both series are local expansions. The binomial square-root series only converges when its argument is sufficiently close to identity (more precisely, its spectrum lies inside the convergence region); it is unsafe to apply it directly to a far-away motor. Repeatedly calling that truncated series does not guarantee a valid square root. This is the likely source of the observed CGA3 overflow.

Before adopting this method for motors, establish a reliable square-root step and explicit convergence/branch checks. Options to investigate:

- Newton square root iteration `Y_next = (Y + A * inverse(Y))/2`, with convergence checks and clear errors for noninvertible/unsupported cases. This is not universally convergent and must be tested on each target family.
- A matrix/regular-representation logarithm for small finite-dimensional algebras. The left-regular representation turns a multivector into a `2^n × 2^n` matrix; this is general but adds numerical linear algebra complexity and likely cost.
- Keep a documented local-series logarithm for a deliberately limited near-identity domain, and implement motor logarithms separately if robust rigid-motion interpolation is required.

Do not call the result a general `log/1` unless its behavior for the intended domain is demonstrated and errors are explicit.

## API proposal

- `exp/1`: general multivector exponential generated for every algebra module.
- `log/1`: general only if the implementation can report unsupported domains and non-convergence. Prefer `{:ok, value} | {:error, reason}` (or another convention consistent with Galixir's existing fallible APIs) over silently returning a bad value.
- Motor recognition/interpolation should remain separate and algebra-specific. Avoid a generic `motor?/1`: PGA and CGA have different motor constraints, and CGA rigid motors additionally preserve infinity.
- Keep existing PGA3 translation-only `motor_exp/log/pow` under their current names/documentation until a migration proves they can safely delegate to general operations.

## Suggested implementation plan

1. **Add tests before the implementation.** Test each target generated algebra: PGA2, PGA3, PGA4, CGA2, and CGA3.
2. Add one `Galixir.Generator` for shared `exp/1` and, if the chosen contract supports it, `log/1`; register it in `Galixir.GeneratorRegistry`. Generate code with local algebra calls, not a module argument/callback.
3. Implement exponential first. Test `exp(0) = 1`, scalar exponentials, nilpotent generators, Euclidean bivectors (trigonometric behavior), and mixed-grade inputs. Check against an independent high-term Taylor reference for small inputs.
4. Implement logarithm separately with explicit result/error behavior. Test `log(1) = 0`, `exp(log(M)) ≈ M`, and `log(exp(B)) ≈ B` only on a declared supported branch/domain. Add negative scalar, singular, and deliberately non-convergent examples to verify clean failure.
5. Add algebra-family cases: Euclidean rotation bivectors; PGA ideal/translation bivectors; PGA screw motors; CGA translations, rotations, and rigid screws. Include the previously failing CGA3 two-plane motor and the arbitrary mixed multivector used by the app.
6. Verify coefficient-relative tolerances across different scales. Avoid exact float equality. Test that input remains unchanged and that outputs are finite.
7. Only after these tests pass, adapt `Geomextric.Bodies.exp/log/pow` and `GeomextricWeb.CGA3Motor` to Galixir's methods. Keep their motor-specific classification and interpolation policy out of the general algebra API.
8. Document the logarithm's domain, branch, tolerance, convergence behavior, and numerical limitations in both API docs and doctests.

## Specific regression inputs from the app

- Two-plane motor that previously overflowed in `interpolation_generator/1`:

  `~G[-0.2102735335060552 - 0.8210680832141203e13 - 0.5306903464676631e23 - 1.3e3p - 1.3e3m]`

- Arbitrary mixed multivector used as a flow generator (exponential should remain finite even when this is not a motor):

  `~G[-0.41666666666666663e3p + 0.75e13p - 1.0833333333333333e3m + 1.25e13m]`

- Screw-motion generator previously used in the app:

  `~G[-1.0e23 - 1.0e123p - 1.0e123m]`

The key distinction is that `exp/1` should handle the arbitrary mixed generator, while `log/1` and motor interpolation need a mathematically valid domain and must not assume every multivector is a motor.
