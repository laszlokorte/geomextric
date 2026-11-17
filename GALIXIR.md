# Galixir TODO: clean exponential, logarithm, and motor interpolation

This note is for the agent working on Galixir. The goal is to make Geomextric's vector-field interpolation correct without application-local coordinate-space workarounds.

## Current problem

Galixir currently provides generated generic `exp/1` and `log/1` operations for multivectors:

- `exp/1` uses a scaled Taylor series and repeated squaring.
- `log/1` uses the Mercator series around the identity and intentionally returns `{:error, :outside_convergence_domain}` outside its supported local domain.

That generic logarithm contract is reasonable, but it is not enough to interpolate finite rigid motors. In particular, valid motors can be far outside the local log domain, and repeated Newton square roots are not a reliable universal bridge. In Geomextric, the motor

```elixir
CGA3.new(e13: -1.0, e123p: -1.3, e123m: -1.3)
```

is a valid half-turn screw motion: it sends the origin to approximately `{0.0, 2.6, 0.0}`. Galixir's `CGA3.log/1` returns `{:error, :outside_convergence_domain}` for it. The app previously attempted to use the motor itself as a generator; that rotated points but did not interpolate the translation. The temporary application-side workaround extracts a 3D rigid transform and interpolates it with matrix/vector formulas. That works for the tested screw but is precisely the code we want to remove from Geomextric.

## Desired API direction

Keep generic multivector operations distinct from motor operations:

1. Keep `exp/1` as the general multivector exponential.
2. Keep `log/1` as a documented real, principal/local logarithm with explicit tagged errors when unsupported. Do not claim that every multivector—or every motor—has a unique real logarithm.
3. Add a motor-aware operation for supported algebras, preferably a clear interpolation API such as `interpolate_motor/3`, or a separately named motor logarithm such as `motor_log/1` plus `exp/1`.
4. Make the returned interpolation satisfy, for `t` in `[0, 1]`, that the intermediate motor is a valid motor, starts at the identity, varies continuously, and at `t = 1` acts the same as the target motor under sandwich action. Motor signs may be equivalent under sandwich action; document this explicitly.
5. Define the branch choice for ambiguous rotations (especially exact half-turns) and use the same convention across supported algebras.

Prefer keeping the app contract simple: Geomextric should be able to ask Galixir for the intermediate motor at each sample and apply it to points. It should not decompose motors into coordinate matrices, recover a screw axis, or duplicate cross/dot product implementations.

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
