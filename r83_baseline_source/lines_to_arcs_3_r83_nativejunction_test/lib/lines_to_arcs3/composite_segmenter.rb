# frozen_string_literal: true
require_relative 'precision_standard'
require_relative 'spatial_math'
require_relative 'bspline_fit'

module LinesToArcs3
  # Error-constrained dynamic programming over a small set of geometrically
  # meaningful break candidates. Every accepted segment is independently fitted
  # by HybridEngine with composite recursion disabled.
  module CompositeSegmenter
    module_function

    DEFAULTS = {
      max_candidates: 12,
      corner_angle_deg: 35.0,
      curvature_jump_ratio: 0.65,
      minimum_curvature_jump_per_mm: 1.0e-5,
      segment_penalty: 0.5,
      type_penalty: { line: 0.0, arc: 0.15, closed_circle: 0.15,
                      helix: 0.6, freeform: 0.9 }.freeze,
      control_point_penalty: 0.10,
      residual_weight: 0.08,
      smooth_source_turn_deg: 3.0,
      g1_tolerance_deg: 2.0
    }.freeze

    def fit(points, engine:, tolerance: PrecisionStandard::LIMIT_MM, forced_break_indices: nil, **options)
      cfg = DEFAULTS.merge(options)
      forced = if forced_break_indices
        Array(forced_break_indices).map(&:to_i).select { |index| index > 0 && index < points.length - 1 }.uniq.sort
      end
      return failure(:composite_forced_breaks_invalid) if forced && forced.length < 2
      candidates = forced ? ([0] + forced + [points.length - 1]).uniq.sort : break_candidates(points, cfg)
      return failure(:composite_not_detected) if candidates.length <= 2

      cache = {}
      n = candidates.length
      best = Array.new(n)
      best[0] = { cost: 0.0, segments: [], breaks: [candidates[0]] }

      (1...n).each do |j|
        best[j] = nil
        indices_to_try = forced ? [j - 1] : (0...j)
        indices_to_try.each do |i|
          previous = best[i]
          next unless previous
          first_index = candidates[i]
          last_index = candidates[j]
          # A forced polygon corner partition may contain a single source Edge.
          # Two endpoints fully define a line; curved candidates still need the
          # primitive fitter's own minimum-point and certification gates.
          minimum_span = forced ? 1 : 2
          next if last_index - first_index < minimum_span
          # This dispatcher is only for composite results; a one-piece primitive
          # has already been evaluated by HybridEngine before this stage.
          next if i.zero? && j == n - 1

          key = [first_index, last_index]
          result = cache[key] ||= engine.fit(points[first_index..last_index], allow_composite: false)
          next unless result[:accepted]
          next unless result[:endpoint_locked] != false
          next unless result[:max_error].to_f <= tolerance
          if previous[:segments].any?
            continuity = continuity_pair(points, previous[:segments].last, result, first_index, cfg)
            next if continuity[:continuity_required] == :g1 &&
                    continuity[:tangent_gap_deg] && continuity[:tangent_gap_deg] > cfg[:g1_tolerance_deg]
          end

          complexity = cfg[:type_penalty][result[:model_type]]
          next if complexity.nil?
          control_cost = result[:model_type] == :freeform ?
            [result.fetch(:control_points, []).length - 2, 0].max * cfg[:control_point_penalty] : 0.0
          normalized_rms = result[:rms_error].to_f / [tolerance, 1.0e-12].max
          cost = previous[:cost] + cfg[:segment_penalty] + complexity + control_cost +
                 cfg[:residual_weight] * normalized_rms * normalized_rms
          proposed = {
            cost: cost,
            segments: previous[:segments] + [result.merge(source_range: key)],
            breaks: previous[:breaks] + [last_index]
          }
          best[j] = proposed if better?(proposed, best[j])
        end
      end

      solution = best[-1]
      return failure(:composite_no_valid_partition, candidate_breaks: candidates) unless solution
      return failure(:composite_not_detected) if solution[:segments].length < 2

      segments = solution[:segments]
      continuity = continuity_report(points, segments, cfg)
      bad_g1 = continuity.select { |item| item[:source_turn_deg] <= cfg[:smooth_source_turn_deg] &&
                                           item[:tangent_gap_deg] && item[:tangent_gap_deg] > cfg[:g1_tolerance_deg] }
      return failure(:composite_g1_discontinuity, continuity: continuity) unless bad_g1.empty?
      weighted_sq = 0.0
      weight_sum = 0
      segments.each do |segment|
        count = segment[:source_point_count] || 1
        weighted_sq += segment[:rms_error].to_f**2 * count
        weight_sum += count
      end
      max_error = segments.map { |s| s[:max_error].to_f }.max || 0.0
      return failure(:composite_tolerance_exceeded, max_error: max_error) if max_error > tolerance

      {
        accepted: true,
        model_type: :composite,
        output_type: :hybrid,
        segments: segments,
        break_indices: solution[:breaks],
        max_error: max_error,
        rms_error: Math.sqrt(weighted_sq / [weight_sum, 1].max.to_f),
        endpoint_locked: true,
        algorithm: forced ? :forced_polygonal_corner_partition : :geometry_candidate_dynamic_programming,
        objective_cost: solution[:cost],
        candidate_breaks: candidates,
        continuity: continuity,
        source_point_count: points.length
      }
    rescue StandardError => e
      failure(:composite_segmentation_exception, detail: "#{e.class}: #{e.message}")
    end

    def break_candidates(points, cfg = DEFAULTS)
      last = points.length - 1
      return [0, last] if last < 2
      scored = {}
      turns = Array.new(points.length, 0.0)
      curvature = Array.new(points.length, 0.0)

      (1...last).each do |i|
        incoming = SpatialMath.normalize(SpatialMath.sub(points[i], points[i - 1]))
        outgoing = SpatialMath.normalize(SpatialMath.sub(points[i + 1], points[i]))
        next unless incoming && outgoing
        angle = Math.acos(SpatialMath.clamp(SpatialMath.dot(incoming, outgoing), -1.0, 1.0))
        turns[i] = angle
        mean_length = 0.5 * (SpatialMath.distance(points[i - 1], points[i]) +
                             SpatialMath.distance(points[i], points[i + 1]))
        curvature[i] = angle / [mean_length, 1.0e-12].max
        if angle * 180.0 / Math::PI >= cfg[:corner_angle_deg]
          scored[i] = [scored[i] || 0.0, angle].max
        end
      end

      (2...last).each do |i|
        jump = (curvature[i] - curvature[i - 1]).abs
        scale = [curvature[i], curvature[i - 1], 1.0e-12].max
        relative_jump = jump / scale
        if jump >= cfg[:minimum_curvature_jump_per_mm] &&
           relative_jump >= cfg[:curvature_jump_ratio]
          scored[i] = [scored[i] || 0.0, relative_jump + jump].max
          scored[i - 1] = [scored[i - 1] || 0.0, relative_jump + jump].max if i > 1
        end
      end

      # Do not introduce arbitrary uniform breakpoints when there is no geometric
      # evidence of a transition. This avoids quadratic fitting work on a single
      # smooth freeform curve. Strong corner/curvature-change candidates drive DP.
      return [0, last] if scored.empty?
      cap = [[cfg[:max_candidates].to_i, 4].max, 32].min
      slots = cap - 2
      selected = scored.sort_by { |index, score| [-score, index] }.first(slots).map(&:first)
      ([0] + selected.uniq.sort + [last]).uniq
    end

    def continuity_report(points, segments, cfg = DEFAULTS)
      reports = []
      segments.each_cons(2) do |left, right|
        reports << continuity_pair(points, left, right, left[:source_range][1], cfg)
      end
      reports
    end

    def continuity_pair(points, left, right, index, cfg = DEFAULTS)
      incoming = SpatialMath.normalize(SpatialMath.sub(points[index], points[index - 1]))
      outgoing = SpatialMath.normalize(SpatialMath.sub(points[index + 1], points[index]))
      source_turn = if incoming && outgoing
        Math.acos(SpatialMath.clamp(SpatialMath.dot(incoming, outgoing), -1.0, 1.0)) * 180.0 / Math::PI
      else
        Float::INFINITY
      end
      left_tangent = endpoint_tangent(left, at_start: false)
      right_tangent = endpoint_tangent(right, at_start: true)
      gap = if left_tangent && right_tangent
        Math.acos(SpatialMath.clamp(SpatialMath.dot(left_tangent, right_tangent), -1.0, 1.0)) * 180.0 / Math::PI
      end
      { break_index: index, source_turn_deg: source_turn, tangent_gap_deg: gap,
        continuity_required: source_turn <= cfg[:smooth_source_turn_deg] ? :g1 : :g0 }
    end

    def endpoint_tangent(result, at_start:)
      case result[:model_type]
      when :line
        direction = SpatialMath.normalize(SpatialMath.sub(result[:end_point], result[:start_point]))
        at_start ? direction : direction
      when :arc
        normal = result[:normal]
        xaxis = result[:xaxis]
        sweep = result[:sweep].to_f
        yaxis = SpatialMath.normalize(SpatialMath.cross(normal, xaxis))
        return nil unless yaxis
        angle = at_start ? 0.0 : sweep
        radial = SpatialMath.add(SpatialMath.scale(xaxis, Math.cos(angle)),
                                 SpatialMath.scale(yaxis, Math.sin(angle)))
        tangent = SpatialMath.cross(normal, radial)
        SpatialMath.normalize(SpatialMath.scale(tangent, sweep < 0.0 ? -1.0 : 1.0))
      when :helix
        theta = at_start ? 0.0 : result[:theta_end].to_f
        radial = SpatialMath.add(SpatialMath.scale(result[:radial_u], -Math.sin(theta)),
                                 SpatialMath.scale(result[:radial_v], Math.cos(theta)))
        span = result[:theta_end].to_f
        correction = if span.abs > 1.0e-12
          SpatialMath.scale(SpatialMath.sub(result[:end_correction], result[:start_correction]), 1.0 / span)
        else
          [0.0, 0.0, 0.0]
        end
        axial = SpatialMath.scale(result[:axis], result[:pitch_per_radian])
        SpatialMath.normalize(SpatialMath.add(axial,
          SpatialMath.add(SpatialMath.scale(radial, result[:radius]), correction)))
      when :freeform
        cp = result[:control_points]
        knots = result[:knots]
        degree = result[:degree]
        u = at_start ? 0.0 : 1.0
        delta = at_start ? 1.0e-5 : -1.0e-5
        a = BSplineFit.evaluate(cp, knots, degree, u)
        b = BSplineFit.evaluate(cp, knots, degree, u + delta)
        at_start ? SpatialMath.normalize(SpatialMath.sub(b, a)) : SpatialMath.normalize(SpatialMath.sub(a, b))
      when :composite
        endpoint_tangent(at_start ? result[:segments].first : result[:segments].last, at_start: at_start)
      end
    rescue StandardError
      nil
    end

    def model_cost(result, tolerance: PrecisionStandard::LIMIT_MM, **options)
      cfg = DEFAULTS.merge(options)
      return Float::INFINITY unless result && result[:accepted]
      if result[:model_type] == :composite
        return result[:objective_cost] || Float::INFINITY
      end
      complexity = cfg[:type_penalty][result[:model_type]]
      return Float::INFINITY if complexity.nil?
      control_cost = result[:model_type] == :freeform ?
        [result.fetch(:control_points, []).length - 2, 0].max * cfg[:control_point_penalty] : 0.0
      normalized_rms = result[:rms_error].to_f / [tolerance, 1.0e-12].max
      cfg[:segment_penalty] + complexity + control_cost +
        cfg[:residual_weight] * normalized_rms * normalized_rms
    end

    def better?(candidate, incumbent)
      return true unless incumbent
      return true if candidate[:cost] < incumbent[:cost] - 1.0e-10
      return false if candidate[:cost] > incumbent[:cost] + 1.0e-10
      candidate[:segments].length < incumbent[:segments].length
    end

    def failure(reason, extra = {})
      { accepted: false, reason: reason }.merge(extra)
    end
  end
end
