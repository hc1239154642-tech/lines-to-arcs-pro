# frozen_string_literal: true
require_relative 'spatial_math'
require_relative 'bspline_fit'
require_relative 'helix_fit'

module LinesToArcs3
  module CurveSampler
    module_function

    def helix(model, flatness_mm: 0.01, max_segments: 20_000)
      result = helix_with_certificate(model, tolerance_mm: flatness_mm, max_segments: max_segments)
      raise "helix tessellation could not be certified: #{result[:reason]}" unless result[:accepted]
      result[:points]
    end

    # The fitted helix has linear axial/pin-end correction terms plus a circular
    # radial term. Its second derivative norm with respect to theta is exactly R.
    # The standard linear interpolation remainder gives the conservative
    # same-parameter two-sided Hausdorff bound R * delta_theta^2 / 8.
    def helix_with_certificate(model, tolerance_mm: 0.01, max_segments: 20_000)
      radius = model[:radius].abs
      theta = model[:theta_end].abs
      return { accepted: false, reason: :invalid_helix_tolerance } unless tolerance_mm.to_f > 0.0
      if radius <= 1.0e-14 || theta <= 1.0e-14
        count = 1
        points = [HelixFit.evaluate(model, 0.0), HelixFit.evaluate(model, model[:theta_end])]
        return { accepted: true, points: points, max_bound_mm: 0.0, segment_count: count,
                 certificate: :analytic_helix_second_derivative_bound,
                 two_sided_hausdorff_bound: true, formal_interval_arithmetic: false }
      end
      max_delta = Math.sqrt(8.0 * tolerance_mm.to_f / radius)
      max_delta = [max_delta, Math::PI / 2.0].min
      count = [(theta / [max_delta, 1.0e-10].max).ceil, 1].max
      return { accepted: false, reason: :segment_limit_exceeded, required_segments: count } if count > max_segments
      direction = model[:theta_end] < 0.0 ? -1.0 : 1.0
      points = (0..count).map do |i|
        HelixFit.evaluate(model, direction * theta * i / count.to_f)
      end
      delta = theta / count.to_f
      coordinate_scale = [1.0, radius, points.flatten.map(&:abs).max || 1.0].max
      numeric_margin = 64.0 * Float::EPSILON * coordinate_scale
      bound = radius * delta * delta / 8.0 + numeric_margin
      while bound > tolerance_mm.to_f && count < max_segments
        count += 1
        return { accepted: false, reason: :segment_limit_exceeded, required_segments: count } if count > max_segments
        points = (0..count).map do |i|
          HelixFit.evaluate(model, direction * theta * i / count.to_f)
        end
        delta = theta / count.to_f
        bound = radius * delta * delta / 8.0 + numeric_margin
      end
      return { accepted: false, reason: :segment_limit_exceeded, required_segments: count + 1 } if bound > tolerance_mm.to_f
      { accepted: true, points: points, max_bound_mm: bound, segment_count: count,
        numeric_margin_mm: numeric_margin,
        certificate: :analytic_helix_second_derivative_bound,
        two_sided_hausdorff_bound: true,
        formal_interval_arithmetic: false }
    rescue StandardError => e
      { accepted: false, reason: :helix_sampling_exception, detail: "#{e.class}: #{e.message}" }
    end

    def bspline(model, flatness_mm: 0.01, max_segments: 20_000)
      result = BSplineFit.certified_sample(model, tolerance_mm: flatness_mm,
                                           max_depth: 24, max_segments: max_segments)
      raise "B-Spline tessellation could not be certified: #{result[:reason]}" unless result[:accepted]
      result[:points]
    end

    def bspline_with_certificate(model, flatness_mm: 0.01, max_segments: 20_000)
      BSplineFit.certified_sample(model, tolerance_mm: flatness_mm,
                                  max_depth: 24, max_segments: max_segments)
    end
  end
end
