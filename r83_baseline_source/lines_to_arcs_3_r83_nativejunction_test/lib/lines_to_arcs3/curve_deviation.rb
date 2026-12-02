# frozen_string_literal: true
require_relative 'spatial_math'

module LinesToArcs3
  # Conservative same-parameter deviation bounds between source Edge polylines
  # and analytic fitted curves. Bounds are valid in exact arithmetic; a scale-
  # dependent floating-point allowance is added for implementation roundoff.
  module CurveDeviation
    module_function

    def certify_line(points, model)
      return failure(:insufficient_points) if points.length < 2
      a = points.first
      b = points.last
      chord = SpatialMath.sub(b, a)
      length = SpatialMath.norm(chord)
      return failure(:degenerate_chord) if length <= 1.0e-14
      axis = SpatialMath.scale(chord, 1.0 / length)
      projections = points.map { |p| SpatialMath.dot(SpatialMath.sub(p, a), axis) }
      scale = [1.0, length, points.flatten.map(&:abs).max || 1.0].max
      margin = roundoff_margin(scale, points.length * 12)
      monotone = projections.each_cons(2).all? { |x, y| y >= x - margin }
      within = projections.all? { |x| x >= -margin && x <= length + margin }
      return failure(:line_projection_not_monotone, monotone_projection: monotone,
                     within_segment_projection: within) unless monotone && within
      errors = points.map { |p| SpatialMath.point_segment_distance(p, a, b) }
      bound = (errors.max || 0.0) + margin
      { certified: true, max_bound_mm: bound, vertex_max_mm: errors.max || 0.0,
        numeric_margin_mm: margin, certificate: :monotone_projection_linear_convexity,
        two_sided_hausdorff_bound: true, formal_interval_arithmetic: false,
        roundoff_model: :scale_dependent_float_epsilon_margin }
    end

    def certify_circle(points, model, closed: false, tolerance_mm: nil, max_bisections: 7)
      return failure(:insufficient_points) if points.length < (closed ? 3 : 2)
      center = model[:center]
      normal = SpatialMath.normalize(model[:normal])
      xaxis = SpatialMath.normalize(model[:xaxis])
      radius = model[:radius].to_f
      return failure(:invalid_circle_frame) unless center && normal && xaxis && radius.finite? && radius > 0.0
      yaxis = SpatialMath.normalize(SpatialMath.cross(normal, xaxis))
      return failure(:invalid_circle_frame) unless yaxis

      angles = points.map do |p|
        d = SpatialMath.sub(p, center)
        Math.atan2(SpatialMath.dot(d, yaxis), SpatialMath.dot(d, xaxis))
      end
      unwrapped, sign = unwrap_angles(angles)
      return failure(:non_monotone_circle_parameter) unless unwrapped
      deltas = unwrapped.each_cons(2).map { |a, b| b - a }
      if closed
        closing = sign * 2.0 * Math::PI - (unwrapped[-1] - unwrapped[0])
        deltas << closing
      end
      return failure(:ambiguous_or_reversed_circle_segment) if deltas.any? { |d| d * sign <= 1.0e-10 || d.abs >= Math::PI - 1.0e-8 }

      residuals = points.each_with_index.map do |p, i|
        q = circle_point(center, radius, xaxis, yaxis, angles[i])
        SpatialMath.distance(p, q)
      end
      scale = [1.0, radius, center.map(&:abs).max || 1.0, points.flatten.map(&:abs).max || 1.0].max
      margin = roundoff_margin(scale, points.length * 32)
      return failure(:invalid_certificate_tolerance) if tolerance_mm && (!tolerance_mm.is_a?(Numeric) || !tolerance_mm.finite? || tolerance_mm <= 0.0)
      return failure(:invalid_certificate_depth) unless max_bisections.is_a?(Integer) && max_bisections.between?(0, 12)
      segment_bounds = []
      curvature_bounds = []
      refinements = 0
      deltas.each_with_index do |delta, i|
        j = (i + 1) % points.length
        endpoint_residual = [residuals[i], residuals[j]].max
        # On [0,1], C(t) is a constant-speed circle arc and L(t) is the
        # exact source Edge chord. D(t) = C(t) - L(t) has
        #   ||D''(t)|| = R * delta^2.
        # Therefore, for ANY dyadic subinterval of length h:
        #   max ||D|| <= max(||D(left)||, ||D(right)||) + R*delta^2*h*h/8.
        # This bound is rigorous in real arithmetic (no sample-only acceptance).
        curvature_bound = radius * delta * delta / 8.0
        curvature_bounds << curvature_bound
        bound = endpoint_residual + curvature_bound
        if tolerance_mm && bound + margin > tolerance_mm
          # Bisect only borderline intervals. The upper bounds converge to
          # the true maximum without removing an input vertex or altering
          # the strict 0.10 mm criterion. Cap work explicitly.
          samples = [endpoint_residual]
          n = 1
          while bound + margin > tolerance_mm && n < (1 << max_bisections)
            n *= 2
            # Preserve previous sample maxima, evaluate only new midpoints.
            (1...n).step(2) do |k|
              t = k.to_f / n
              c = circle_point(center, radius, xaxis, yaxis, angles[i] + delta * t)
              a = points[i]
              b = points[j]
              l = SpatialMath.add(SpatialMath.scale(a, 1.0 - t), SpatialMath.scale(b, t))
              samples << SpatialMath.distance(c, l)
            end
            bound = samples.max + curvature_bound / (n * n).to_f
            refinements += 1
          end
        end
        segment_bounds << bound
      end
      bound = (segment_bounds.max || 0.0) + margin
      { certified: true, max_bound_mm: bound, vertex_max_mm: residuals.max || 0.0,
        curvature_interpolation_bound_mm: curvature_bounds.max || 0.0,
        numeric_margin_mm: margin, segment_count: deltas.length,
        refined_bisection_rounds: refinements,
        certificate: refinements > 0 ? :dyadic_circle_interpolation_upper_bound : :circle_second_derivative_same_parameter_bound,
        two_sided_hausdorff_bound: true, formal_interval_arithmetic: false,
        roundoff_model: :scale_dependent_float_epsilon_margin }
    rescue StandardError => e
      failure(:circle_certificate_exception, detail: "#{e.class}: #{e.message}")
    end

    def circle_point(center, radius, xaxis, yaxis, theta)
      radial = SpatialMath.add(SpatialMath.scale(xaxis, Math.cos(theta)),
                               SpatialMath.scale(yaxis, Math.sin(theta)))
      SpatialMath.add(center, SpatialMath.scale(radial, radius))
    end

    def unwrap_angles(angles)
      return [nil, nil] if angles.length < 2
      values = [angles.first]
      deltas = []
      (1...angles.length).each do |i|
        delta = angles[i] - angles[i - 1]
        delta -= 2.0 * Math::PI while delta > Math::PI
        delta += 2.0 * Math::PI while delta < -Math::PI
        deltas << delta
        values << values[-1] + delta
      end
      significant = deltas.find { |d| d.abs > 1.0e-10 }
      return [nil, nil] unless significant
      sign = significant < 0.0 ? -1.0 : 1.0
      return [nil, nil] if deltas.any? { |d| d * sign <= 1.0e-10 }
      [values, sign]
    end

    def roundoff_margin(scale, operations)
      [operations.to_f, 1.0].max * Float::EPSILON * [scale.to_f.abs, 1.0].max * 8.0
    end

    def failure(reason, extra = {})
      { certified: false, reason: reason }.merge(extra)
    end
  end
end
