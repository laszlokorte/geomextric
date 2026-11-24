# Galixir TODO: validate and unify exp/log across algebras

This note tracks follow-up work for the Galixir agent after the `0.35.0-rc4` upgrade. Geomextric now delegates CGA3 motor interpolation to Galixir's `CGA3.log/1` and `CGA3.exp/1`; the application-local `GeomextricWeb.CGA3Motor` module and its coordinate-space SE(3) implementation have been removed.

## Verified in Geomextric against Galixir 0.35.0-rc4

For the half-turn screw motor

```elixir
CGA3.new(e13: -1.0, e123p: -1.3, e123m: -1.3)
```

`CGA3.log/1` now succeeds. `CGA3.exp(t * log(motor))` moves the origin to approximately `{0.0, 1.3, 0.0}` at `t = 0.5` and `{0.0, 2.6, 0.0}` at `t = 1`. Geomextric's vector-field path now uses this generic library exp/log flow for motors. It still uses the scene multivector itself as a generator for non-motor transforms, which is an intentional separate behavior.

This resolves the reported CGA3 screw interpolation failure for the tested motor. The remaining Galixir work below is broader correctness/API validation across the requested algebras—not a blocker for this Geomextric change. Keep the generic `log/1` contract explicit about its supported domain and tagged failures; do not regress the newly supported motor case.

## Remaining API and correctness work

1. Keep `exp/1` as the general multivector exponential and `log/1` as a documented real logarithm with explicit tagged failures where no supported branch is produced. Do not claim that every multivector has a unique real logarithm.
2. Confirm whether `log/1` is intended to support all finite rigid motors in each algebra or only a documented subset. In particular, document the branch convention for exact half-turns and equivalent motor signs.
3. If motor interpolation requires algebra-specific semantics that generic `log/1` cannot promise, add a clearly named motor API rather than weakening the generic logarithm's contract.
4. Keep the public convention consistent: for a supported motor `m`, the intermediate `exp(t * log(m))` should start at the identity, vary continuously for `t` in `[0, 1]`, and act like `m` at `t = 1` under sandwich action (including the documented sign equivalence).
5. Do not ask application code to extract rotation matrices, screw axes, or coordinate-space cross/dot products.

## Algebra scope

The requested algebra coverage is:

- PGA2
- PGA3
- PGA4
- CGA2
- CGA3

Please distinguish what can genuinely be generic from what depends on the algebra's motor representation. The geometric exponential/log series can be generated generically where algebra metadata supports it. Motor recognition, admissibility, and branch selection are algebra-specific and should not be smuggled into an allegedly universal multivector log.

If a shared motor implementation is possible, implement it through the algebra's own operations and metadata (products, reverse, grades, dual/undual, coefficient access as needed), not by requiring callers to pass an algebra module as a higher-order argument. Follow Galixir's existing generated-algebra API style.

## Required correctness tests

### Generic `exp/1` and `log/1`

For each algebra where the operations are generated:

- `exp(0) == 1` and `log(1) == {:ok, 0}`.
- Scalar exponential/logarithm round trips in the supported scalar domain.
- Small nilpotent and small bivector values satisfy `log(exp(x)) ~= x` when within the documented local domain.
- `exp(log(m)) ~= m` for supported values.
- Outside-domain, singular, and non-finite inputs return documented errors (or documented exceptions for `exp/1`) without producing NaN/Infinity silently.

### Motor interpolation / motor logarithm

For every supported algebra, include representative tests for the motions that algebra represents:

- identity;
- pure translation;
- a small rotation;
- a general screw combining rotation and translation;
- exact and near half-turn rotations;
- translation parallel to the rotation axis and translation perpendicular to it;
- equivalent motors `m` and `-m` where the algebra's sandwich action treats them identically;
- invalid/non-motor inputs, with an explicit tagged error rather than a fabricated result.

For each valid motor test:

- intermediate values at `t = 0`, `0.5`, and `1` are finite valid motors;
- applying the `t = 0` result fixes all tested points;
- applying the `t = 1` result matches applying the input motor (up to the documented sign/action equivalence);
- intermediate point trajectories are continuous and show both rotation and translation where expected.

The CGA3 regression above must move the origin along the screw axis: the half-way point should be approximately `{0, 1.3, 0}`, and the endpoint approximately `{0, 2.6, 0}`. A test that only checks that a multivector was returned is insufficient.

## Numerical and API requirements

- Do not turn `:outside_convergence_domain` into a successful result by returning the input multivector as its own generator. That produces incorrect motion for rigid motors.
- Keep errors stage-specific and actionable (e.g. unsupported motor, no real branch under selected convention, non-finite coefficients, no convergence).
- Use scale-aware tolerances and stable small-angle/half-turn handling. Avoid exact float comparisons.
- Ensure `exp/1` and the motor interpolation agree on conventions and composition order.
- Add doctests for straightforward generic examples, and focused ExUnit tests for numerical/branch-sensitive motor cases.
- Add documentation explaining scope, return shapes, branch behavior, and whether equality is algebraic equality or equivalence under sandwich action.

## Geomextric integration after Galixir support exists

Once the Galixir API is available:

1. Replace the motor branch in `GeomextricWeb.CGA3Live.calculate_vector_field/4` with calls to the Galixir motor interpolation API.
2. Keep the existing generic multivector exponential flow for non-motor scene transforms if that remains an intentional feature.
3. Delete the SE(3) matrix/vector implementation from `GeomextricWeb.CGA3Motor` (`rigid_transform`, `twist`, `half_turn_axis`, `inverse_v_matrix`, `apply_v_matrix`, `rodrigues`, and the manual tuple vector/matrix helpers).
4. Keep integration tests for two-plane rotation and the screw motor above, asserting rendered arrow paths and not only nonempty output.
5. Remove the temporary `CGA3Motor` motor-log fallback that substitutes the original motor as a generator; it should either use Galixir's motor interpolation or report a meaningful error.

## Suggested implementation order

1. Confirm the exact current contracts and generated API conventions for all five algebras.
2. Add/strengthen generic `exp/1`/`log/1` tests without weakening the local-domain contract.
3. Design and document the motor interpolation/log branch contract, including half-turn ambiguity.
4. Implement the shared numerical core and algebra-specific motor adapters in Galixir.
5. Run the complete Galixir test suite, then exercise the CGA3 regressions from Geomextric against the updated dependency.
6. Only after those integration tests pass, remove the application-local coordinate workaround.
