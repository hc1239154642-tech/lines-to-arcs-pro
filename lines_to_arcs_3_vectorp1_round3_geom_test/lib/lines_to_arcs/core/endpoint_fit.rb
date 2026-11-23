# frozen_string_literal: true

require_relative 'math'
require_relative 'circle_fit'

module LinesToArcs
  module Core
    module EndpointFit
      extend self
      include MathUtil

      GOLDEN = (Math.sqrt(5.0) - 1.0) / 2.0

      # Strict endpoint fit in a chord-aligned 2D frame.
      # points must include the exact first and last vertices; endpoint coordinates are never changed.
      def fit(points, tolerance: 0.10, min_sagitta_factor: 2.0)
        return failure(:insufficient_points) if points.length < 4
        return failure(:invalid_points) unless points.all? { |p| p.is_a?(Array) && p.length == 2 && p.all?(&:finite?) }
        a = points.first
        b = points.last
        chord = [b[0] - a[0], b[1] - a[1]]
        length = Math.sqrt(chord[0]**2 + chord[1]**2)
        return failure(:degenerate_chord) unless length.finite? && length > 1.0e-12
        ux = chord[0] / length
        uy = chord[1] / length
        # Local v axis is the left-hand normal to chord; origin is the exact start point.
        local = points.map do |p|
          dx = p[0] - a[0]
          dy = p[1] - a[1]
          [dx * ux + dy * uy, -dx * uy + dy * ux]
        end
        # The end point is forced by construction to (L, 0); reject if numerical input is inconsistent.
        local[-1] = [length, 0.0]
        initializers = [CircleFit.hyper(local), CircleFit.taubin(local), CircleFit.pratt(local), CircleFit.kasa(local)].compact
        return failure(:initial_fit_failed) if initializers.empty?
        weights = vertex_weights(local)
        objective = lambda do |t|
          radius = Math.sqrt((length * 0.5)**2 + t * t)
          local.each_with_index.inject(0.0) do |sum, (p, i)|
            next sum if i.zero? || i == local.length - 1
            d = Math.sqrt((p[0] - length * 0.5)**2 + (p[1] - t)**2)
            e = d - radius
            sum + weights[i] * e * e
          end
        end
        candidates = initializers.map do |initial|
          minimize_1d(objective, initial[1], length, local)
        end.select { |row| row && row[0] && row[0].finite? }
        best = candidates.min_by { |row| objective.call(row[0]) }
        return failure(:optimization_failed) unless best
        t, iterations = best
        radius = Math.sqrt((length * 0.5)**2 + t * t)
        sagitta = (length * length) / (4.0 * (radius + t.abs))
        return failure(:near_linear, sagitta: sagitta, radius: radius) if sagitta <= [min_sagitta_factor * tolerance, 1.0e-9].max
        center = [length * 0.5, t]
        angles = local.map { |x, y| Math.atan2(y - t, x - length * 0.5) }
        sweep_signed, direction_ok = MathUtil.ordered_sweep(angles, closed: false)
        return failure(:non_monotonic_sweep, radius: radius) unless direction_ok
        return failure(:invalid_sweep, sweep: sweep_signed) if sweep_signed.abs <= 1.0e-9 || sweep_signed.abs >= 2.0 * Math::PI - 1.0e-8
        residuals = local.map do |x, y|
          rho = Math.sqrt((x - center[0])**2 + (y - center[1])**2)
          rho - radius
        end
        max_error = residuals.map(&:abs).max || 0.0
        rms = Math.sqrt(residuals.sum { |e| e * e } / residuals.length.to_f)
        endpoint_error = [
          (Math.sqrt(center[0]**2 + center[1]**2) - radius).abs,
          (Math.sqrt((length - center[0])**2 + center[1]**2) - radius).abs
        ].max
        accepted = max_error <= tolerance && endpoint_error <= 1.0e-10 * [1.0, length, radius].max
        {
          accepted: accepted,
          reason: accepted ? nil : :max_error_exceeded,
          center_2d: [a[0] + ux * center[0] - uy * center[1], a[1] + uy * center[0] + ux * center[1]],
          center_local: center,
          radius: radius,
          sweep_signed: sweep_signed,
          sweep: sweep_signed.abs,
          direction: sweep_signed < 0.0 ? :clockwise : :counterclockwise,
          max_error: max_error,
          rms_error: rms,
          endpoint_error: endpoint_error,
          sagitta: sagitta,
          iterations: iterations,
          residuals: residuals,
          start_point: a.dup,
          end_point: b.dup,
          algorithm: :strict_endpoint_1d
        }
      end

      def vertex_weights(points)
        weights = Array.new(points.length, 1.0)
        (1...(points.length - 1)).each do |i|
          l0 = MathUtil.distance(points[i - 1], points[i])
          l1 = MathUtil.distance(points[i], points[i + 1])
          weights[i] = 0.5 * (l0 + l1)
        end
        weights[0] = weights[1] if points.length > 2
        weights[-1] = weights[-2] if points.length > 2
        MathUtil.normalize_weights(weights) || Array.new(points.length, 1.0 / points.length.to_f)
      end

      def minimize_1d(fn, x0, chord_length, points)
        scale = [chord_length, x0.abs, points.map { |_x, y| y.abs }.max || 0.0, 1.0e-6].max
        step = [scale * 0.02, 1.0e-7].max
        f0 = fn.call(x0)
        return [nil, 0] unless f0.finite?
        fl = fn.call(x0 - step)
        fr = fn.call(x0 + step)
        if fl >= f0 && fr >= f0
          return golden_minimize(fn, x0 - step, x0 + step)
        end
        direction = fl < fr ? -1.0 : 1.0
        prev = x0
        curr = x0 + direction * step
        fcurr = fn.call(curr)
        64.times do
          step *= 1.618033988749895
          nxt = curr + direction * step
          fnxt = fn.call(nxt)
          if !fnxt.finite? || fnxt >= fcurr
            lo, hi = [prev, nxt].minmax
            return golden_minimize(fn, lo, hi)
          end
          prev = curr
          curr = nxt
          fcurr = fnxt
        end
        [nil, 64]
      end

      def golden_minimize(fn, lo, hi, max_iterations: 256)
        x1 = hi - GOLDEN * (hi - lo)
        x2 = lo + GOLDEN * (hi - lo)
        f1 = fn.call(x1)
        f2 = fn.call(x2)
        iterations = 0
        max_iterations.times do |i|
          iterations = i + 1
          break if (hi - lo).abs <= 1.0e-12 * [1.0, lo.abs, hi.abs].max
          if f1 <= f2
            hi = x2; x2 = x1; f2 = f1
            x1 = hi - GOLDEN * (hi - lo); f1 = fn.call(x1)
          else
            lo = x1; x1 = x2; f1 = f2
            x2 = lo + GOLDEN * (hi - lo); f2 = fn.call(x2)
          end
        end
        x = f1 <= f2 ? x1 : x2
        [x, iterations]
      end

      def failure(reason, extra = {})
        { accepted: false, reason: reason }.merge(extra)
      end
    end
  end
end
