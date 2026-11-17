defmodule GeomextricWeb.CGA3Motor do
  @moduledoc """
  CGA3 rigid-motor detection and approximate exponential/logarithm helpers.

  The exponential and logarithm use only the algebra operations available on
  CGA3 multivectors. Their implementations can be moved into Galixir's
  generated algebra API by replacing the qualified `CGA3.*` calls with local
  algebra operations. `motor?/2` is specifically CGA3 rigid-motion logic: in
  addition to being an even unit versor, a motor must preserve conformal
  infinity.

  The logarithm is numerical and uses repeated square roots followed by a
  truncated Mercator series. It is intended for inputs for which these series
  converge; a real logarithm is not defined for every multivector.

  ## Examples

      iex> alias Galixir.Algebras.CGA3
      iex> abs(CGA3.coefficient(exp(CGA3.new(scalar: 0.2)), :scalar) - :math.exp(0.2)) < 1.0e-12
      true

      iex> alias Galixir.Algebras.CGA3
      iex> motor = CGA3.new(scalar: :math.exp(0.2))
      iex> {:ok, generator} = log(motor)
      iex> abs(CGA3.coefficient(generator, :scalar) - 0.2) < 1.0e-8
      true
  """

  alias Galixir.Algebras.CGA3

  @max_sqrt_reductions 8

  @doc """
  Returns `{:ok, generator}` for interpolation from the identity to `value`.

  If `value` is a CGA3 rigid motor and Galixir can provide its logarithm, the
  logarithm is used as the generator. Otherwise `value` itself is used as a
  fallback generator. This keeps generalized vector-field rendering available
  for multivectors without a supported real logarithm.

  ## Examples

      iex> alias Galixir.Algebras.CGA3
      iex> generator = CGA3.new(e12: 0.2)
      iex> {:ok, result} = interpolation_generator(generator)
      iex> result == generator
      true
  """
  def interpolation_generator(value) do
    if CGA3.zero?(value) do
      {:error, :zero_generator}
    else
      interpolation_generator_for(value)
    end
  end

  defp interpolation_generator_for(value) do
    case if(motor?(value), do: log(value), else: {:ok, value}) do
      {:ok, generator} ->
        if CGA3.zero?(generator), do: {:error, :zero_generator}, else: {:ok, generator}

      {:error, reason} ->
        require Logger

        Logger.warning(
          "CGA3 motor logarithm unavailable; using the multivector as a flow generator: #{inspect(reason)}"
        )

        {:ok, value}
    end
  end

  @doc "Delegates to Galixir's general multivector exponential."
  def exp(generator), do: CGA3.exp(generator)

  @doc "Interpolates a point from the identity to a rigid motor using its SE(3) screw motion."
  def interpolate_point(motor, {x, y, z}, fraction) when fraction >= 0 and fraction <= 1 do
    {rotation, translation} = rigid_transform(motor)
    {omega, velocity} = twist(rotation, translation)
    scaled_omega = scale3(omega, fraction)
    scaled_velocity = scale3(velocity, fraction)
    partial_rotation = rodrigues(scaled_omega)
    partial_translation = apply_v_matrix(scaled_omega, scaled_velocity)
    transformed = apply_matrix(partial_rotation, {x, y, z})
    add3(transformed, partial_translation)
  end

  defp rigid_transform(motor) do
    origin = motor |> then(&CGA3.transform(CGA3.point(0, 0, 0), &1)) |> CGA3.point_coordinates()
    x_axis = motor |> then(&CGA3.transform(CGA3.point(1, 0, 0), &1)) |> CGA3.point_coordinates()
    y_axis = motor |> then(&CGA3.transform(CGA3.point(0, 1, 0), &1)) |> CGA3.point_coordinates()
    z_axis = motor |> then(&CGA3.transform(CGA3.point(0, 0, 1), &1)) |> CGA3.point_coordinates()

    rotation =
      {{elem(x_axis, 0) - elem(origin, 0), elem(y_axis, 0) - elem(origin, 0),
        elem(z_axis, 0) - elem(origin, 0)},
       {elem(x_axis, 1) - elem(origin, 1), elem(y_axis, 1) - elem(origin, 1),
        elem(z_axis, 1) - elem(origin, 1)},
       {elem(x_axis, 2) - elem(origin, 2), elem(y_axis, 2) - elem(origin, 2),
        elem(z_axis, 2) - elem(origin, 2)}}

    {rotation, origin}
  end

  defp twist(rotation, translation) do
    {{r11, _r12, _r13}, {_r21, r22, _r23}, {_r31, _r32, r33}} = rotation
    cosine = clamp((r11 + r22 + r33 - 1) / 2, -1.0, 1.0)
    theta = :math.acos(cosine)

    cond do
      theta < 1.0e-8 ->
        {{0.0, 0.0, 0.0}, translation}

      abs(:math.pi() - theta) < 1.0e-6 ->
        axis = half_turn_axis(rotation)
        omega = scale3(axis, theta)
        {omega, inverse_v_matrix(omega, translation)}

      true ->
        {{_r11, r12, r13}, {r21, _r22, r23}, {r31, r32, _r33}} = rotation
        axis = normalize3({r32 - r23, r13 - r31, r21 - r12})
        omega = scale3(axis, theta)
        {omega, inverse_v_matrix(omega, translation)}
    end
  end

  defp half_turn_axis({{r11, r12, r13}, {r21, r22, r23}, {r31, r32, r33}}) do
    candidates = [
      {:x, max(0.0, (r11 + 1) / 2)},
      {:y, max(0.0, (r22 + 1) / 2)},
      {:z, max(0.0, (r33 + 1) / 2)}
    ]

    {axis, largest} = Enum.max_by(candidates, &elem(&1, 1))
    component = :math.sqrt(largest)

    direction =
      case axis do
        :x -> {component, (r12 + r21) / (4 * component), (r13 + r31) / (4 * component)}
        :y -> {(r12 + r21) / (4 * component), component, (r23 + r32) / (4 * component)}
        :z -> {(r13 + r31) / (4 * component), (r23 + r32) / (4 * component), component}
      end

    normalize3(direction)
  end

  defp inverse_v_matrix(omega, translation) do
    theta = length3(omega)
    first_cross = cross3(omega, translation)
    second_cross = cross3(omega, first_cross)

    coefficient =
      if abs(:math.pi() - theta) < 1.0e-6 do
        1 / (theta * theta)
      else
        1 / (theta * theta) - (1 + :math.cos(theta)) / (2 * theta * :math.sin(theta))
      end

    add3(sub3(translation, scale3(first_cross, 0.5)), scale3(second_cross, coefficient))
  end

  defp apply_v_matrix(omega, velocity) do
    theta = length3(omega)
    first_cross = cross3(omega, velocity)
    second_cross = cross3(omega, first_cross)

    {a, b} =
      if theta < 1.0e-8 do
        {0.5, 1 / 6}
      else
        {(1 - :math.cos(theta)) / (theta * theta),
         (theta - :math.sin(theta)) / (theta * theta * theta)}
      end

    add3(add3(velocity, scale3(first_cross, a)), scale3(second_cross, b))
  end

  defp rodrigues(omega) do
    theta = length3(omega)

    if theta < 1.0e-8 do
      {{1.0, 0.0, 0.0}, {0.0, 1.0, 0.0}, {0.0, 0.0, 1.0}}
    else
      rodrigues(omega, theta)
    end
  end

  defp rodrigues(omega, theta) do
    axis = scale3(omega, 1 / theta)
    {x, y, z} = axis
    cosine = :math.cos(theta)
    sine = :math.sin(theta)
    one_minus_cosine = 1 - cosine

    {{cosine + x * x * one_minus_cosine, x * y * one_minus_cosine - z * sine,
      x * z * one_minus_cosine + y * sine},
     {y * x * one_minus_cosine + z * sine, cosine + y * y * one_minus_cosine,
      y * z * one_minus_cosine - x * sine},
     {z * x * one_minus_cosine - y * sine, z * y * one_minus_cosine + x * sine,
      cosine + z * z * one_minus_cosine}}
  end

  defp apply_matrix({{a, b, c}, {d, e, f}, {g, h, i}}, {x, y, z}),
    do: {a * x + b * y + c * z, d * x + e * y + f * z, g * x + h * y + i * z}

  defp add3({ax, ay, az}, {bx, by, bz}), do: {ax + bx, ay + by, az + bz}
  defp sub3({ax, ay, az}, {bx, by, bz}), do: {ax - bx, ay - by, az - bz}
  defp scale3({x, y, z}, amount), do: {x * amount, y * amount, z * amount}

  defp cross3({ax, ay, az}, {bx, by, bz}),
    do: {ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx}

  defp length3(vector), do: :math.sqrt(dot3(vector, vector))
  defp normalize3(vector), do: scale3(vector, 1 / length3(vector))
  defp dot3({ax, ay, az}, {bx, by, bz}), do: ax * bx + ay * by + az * bz
  defp clamp(value, min, max), do: value |> max(min) |> min(max)

  @doc "Returns a CGA3 motor logarithm, scaling through square roots when needed."
  def log(motor), do: motor_log(motor, 0)

  defp motor_log(motor, roots) do
    case CGA3.log(motor) do
      {:ok, generator} ->
        {:ok, CGA3.scale(:math.pow(2.0, roots), generator)}

      {:error, :outside_convergence_domain} when roots < @max_sqrt_reductions ->
        case motor_sqrt(motor) do
          {:ok, root} -> motor_log(root, roots + 1)
          {:error, reason} -> {:error, reason}
          :error -> {:error, :non_invertible_square_root_iterate}
        end

      {:error, :outside_convergence_domain} ->
        {:error, :outside_convergence_domain}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp motor_sqrt(motor), do: motor_sqrt(motor, CGA3.one(), 0)

  defp motor_sqrt(_motor, _root, 64), do: {:error, :no_convergence}

  defp motor_sqrt(motor, root, iteration) do
    with {:ok, inverse} <- CGA3.inverse(root) do
      next = CGA3.scale(0.5, CGA3.add(root, CGA3.gp(motor, inverse)))
      residual = coefficient_norm(CGA3.sub(CGA3.gp(next, next), motor))
      tolerance = 1.0e-10 * max(1.0, coefficient_norm(motor))

      if residual <= tolerance do
        {:ok, next}
      else
        motor_sqrt(motor, next, iteration + 1)
      end
    end
  end

  @doc """
  Checks whether a CGA3 multivector is an even unit versor that preserves the
  conformal infinity vector under the sandwich product.

  This predicate is CGA3-specific; it is not a general motor test for every
  geometric algebra.
  """
  def motor?(motor, tolerance \\ 1.0e-6) do
    reverse = CGA3.reverse(motor)
    product = CGA3.gp(motor, reverse)
    infinity = CGA3.new(ep: 1.0, em: 1.0)

    Enum.all?(CGA3.grades(motor), &(&1 in [0, 2, 4])) and
      coefficient_norm(CGA3.sub(product, CGA3.one())) < tolerance and
      coefficient_norm(CGA3.sub(CGA3.gp(CGA3.gp(motor, infinity), reverse), infinity)) < tolerance
  end

  defp coefficient_norm(%{data: coefficients}) when is_tuple(coefficients) do
    values = Tuple.to_list(coefficients)
    scale = Enum.reduce(values, 0.0, fn value, max -> max(abs(value), max) end)

    if scale == 0.0 do
      0.0
    else
      scale *
        :math.sqrt(Enum.reduce(values, 0.0, fn value, sum -> sum + (value / scale) ** 2 end))
    end
  end
end
