# frozen_string_literal: true
require_relative 'precision_standard'
require_relative 'spatial_math'

module LinesToArcs3
  module BSplineFit
    module_function

    def open_uniform_knots(control_count, degree)
      n=control_count; p=degree; m=n+p+1
      internal=n-p-1
      knots=Array.new(p+1,0.0)
      (1..internal).each { |i| knots << i.to_f/(internal+1) }
      knots.concat(Array.new(p+1,1.0))
      raise ArgumentError, 'invalid knot vector' unless knots.length==m
      knots
    end

    def basis_row(degree,u,knots,n_ctrl)
      return Array.new(n_ctrl,0.0).tap { |a| a[-1]=1.0 } if u >= 1.0
      values=Array.new(knots.length-1,0.0)
      values.each_index do |i|
        values[i]=1.0 if knots[i] <= u && u < knots[i+1]
      end
      degree.times do |p|
        next_values=Array.new(values.length-1,0.0)
        next_values.each_index do |i|
          left_den=knots[i+p+1]-knots[i]
          right_den=knots[i+p+2]-knots[i+1]
          left=left_den.abs>1.0e-15 ? ((u-knots[i])/left_den)*values[i] : 0.0
          right=right_den.abs>1.0e-15 ? ((knots[i+p+2]-u)/right_den)*values[i+1] : 0.0
          next_values[i]=left+right
        end
        values=next_values
      end
      values.first(n_ctrl)
    end

    def basis(i,p,u,knots,n_ctrl)
      basis_row(p,u,knots,n_ctrl)[i] || 0.0
    end

    def evaluate(control_points, knots, degree, u)
      n=control_points.length
      weights=basis_row(degree,u,knots,n)
      [0,1,2].map { |axis| weights.each_with_index.sum { |w,i| w*control_points[i][axis] } }
    end

    def fit(points, tolerance: PrecisionStandard::LIMIT_MM, min_controls: 4, max_controls: 12, degree: 3)
      return failure(:insufficient_points) if points.length < degree + 1
      return failure(:invalid_points) unless points.all? { |p| SpatialMath.finite_point?(p) }

      # Fit in a local, unit-scale frame to reduce cancellation in the normal
      # equations when SketchUp geometry is far from the model origin or very large.
      origin = points.first.dup
      mins = 3.times.map { |axis| points.map { |p| p[axis] }.min }
      maxs = 3.times.map { |axis| points.map { |p| p[axis] }.max }
      scale = SpatialMath.distance(mins, maxs)
      return failure(:degenerate_input) unless scale.finite? && scale > 1.0e-12
      normalized = points.map { |p| SpatialMath.scale(SpatialMath.sub(p, origin), 1.0 / scale) }
      params = SpatialMath.chord_parameters(normalized)
      return failure(:degenerate_input) unless params
      weights = arc_length_weights(normalized)
      maxc = [[max_controls, normalized.length].min, degree + 1].max
      candidates = []
      (min_controls..maxc).each do |count|
        knots = open_uniform_knots(count, degree)
        rows = params.map { |u| basis_row(degree, u, knots, count) }
        interior = (1...(count - 1)).to_a
        normal = Array.new(interior.length) { Array.new(interior.length, 0.0) }
        rhs = Array.new(3) { Array.new(interior.length, 0.0) }
        normalized.each_with_index do |pt, row_i|
          row = rows[row_i]
          weight = weights[row_i]
          fixed = SpatialMath.add(SpatialMath.scale(normalized.first, row[0]),
                                  SpatialMath.scale(normalized.last, row[-1]))
          target = SpatialMath.sub(pt, fixed)
          interior.each_with_index do |ci, a|
            rhs.each_index { |axis| rhs[axis][a] += weight * row[ci] * target[axis] }
            interior.each_with_index { |cj, b| normal[a][b] += weight * row[ci] * row[cj] }
          end
        end
        solved = rhs.map { |b| SpatialMath.solve_linear(normal, b) }
        next if solved.any?(&:nil?)
        local_cps = [normalized.first.dup]
        interior.each_index { |j| local_cps << [solved[0][j], solved[1][j], solved[2][j]] }
        local_cps << normalized.last.dup
        world_cps = local_cps.map do |cp|
          SpatialMath.add(origin, SpatialMath.scale(cp, scale))
        end
        model = { type: :bspline, degree: degree, control_points: world_cps,
                  knots: knots, parameters: params,
                  coordinate_normalization: { origin: origin, scale: scale } }
        metrics = error_metrics(points, model)
        next unless metrics
        candidates << model.merge(metrics)
        break if metrics[:max_error] <= tolerance
      end
      passing = candidates.select { |c| c[:max_error] <= tolerance }
      best = passing.min_by { |c| c[:control_points].length } || candidates.min_by { |c| c[:max_error] }
      return failure(:spline_fit_failed) unless best
      return failure(:spline_tolerance_exceeded, max_error: best[:max_error], rms_error: best[:rms_error], best_candidate: best) if best[:max_error] > tolerance
      best.merge(accepted: true, algorithm: :normalized_clamped_cubic_bspline_least_squares)
    rescue StandardError => e
      failure(:spline_exception, detail: "#{e.class}: #{e.message}")
    end


    def arc_length_weights(points)
      lengths=points.each_cons(2).map { |a,b| SpatialMath.distance(a,b) }
      weights=Array.new(points.length,0.0)
      weights[0]=lengths[0]*0.5
      weights[-1]=lengths[-1]*0.5
      (1...(points.length-1)).each { |i| weights[i]=0.5*(lengths[i-1]+lengths[i]) }
      sum=weights.sum
      return Array.new(points.length,1.0/points.length.to_f) if sum<=1.0e-12
      weights.map { |w| w/sum }
    end

    # Certified source-polyline <-> B-spline deviation using a common parameter.
    # The source polyline is parameterized by the same normalized chord-length
    # parameters used by fit(). On each interval cut by both source vertices and
    # B-spline knots, both curves are Bezier curves of equal degree. Their
    # difference is therefore a Bezier curve whose control points are the
    # differences of the two control polygons. By the convex-hull property,
    # ||B(u)-P(u)|| <= max_j ||D_j|| for every u in that interval. This bounds
    # both directed Hausdorff distances because the same u provides a pairing.
    def source_fit_certificate(source, model, max_intervals: 200_000)
      params = model[:parameters] || SpatialMath.chord_parameters(source)
      return { certified: false, reason: :invalid_source_parameters } unless params && params.length == source.length
      return { certified: false, reason: :invalid_source_parameters } unless params.each_cons(2).all? { |a,b| b >= a }
      spans = bezier_spans(model)
      return { certified: false, reason: :no_bezier_spans } if spans.empty?

      breaks = (params + spans.flat_map { |span| [span[:u0], span[:u1]] }).sort
      unique_breaks = []
      breaks.each do |u|
        if unique_breaks.empty? || (u - unique_breaks[-1]).abs > 1.0e-13
          unique_breaks << u
        end
      end
      return { certified: false, reason: :interval_limit_exceeded } if unique_breaks.length - 1 > max_intervals

      max_bound = 0.0
      interval_bounds = []
      unique_breaks.each_cons(2) do |a, b|
        next if b - a <= 1.0e-14
        mid = 0.5 * (a + b)
        source_index = (0...(params.length - 1)).find do |i|
          params[i] <= mid && mid <= params[i + 1] && params[i + 1] - params[i] > 1.0e-14
        end
        span = spans.find { |item| item[:u0] <= mid && mid <= item[:u1] }
        return { certified: false, reason: :parameter_partition_gap, interval: [a,b] } unless source_index && span

        source_width = params[source_index + 1] - params[source_index]
        source_t0 = (a - params[source_index]) / source_width
        source_t1 = (b - params[source_index]) / source_width
        source_p0 = interpolate(source[source_index], source[source_index + 1], source_t0)
        source_p1 = interpolate(source[source_index], source[source_index + 1], source_t1)

        span_width = span[:u1] - span[:u0]
        spline_t0 = (a - span[:u0]) / span_width
        spline_t1 = (b - span[:u0]) / span_width
        spline_controls = sub_bezier_controls(span[:control_points], spline_t0, spline_t1)
        source_controls = (0..model[:degree]).map do |j|
          interpolate(source_p0, source_p1, j.to_f / model[:degree])
        end
        return { certified: false, reason: :degree_mismatch } unless spline_controls.length == source_controls.length

        differences = spline_controls.zip(source_controls).map { |x,y| SpatialMath.distance(x,y) }
        local_bound = differences.max || 0.0
        coordinate_scale = (spline_controls + source_controls).flatten.map(&:abs).max || 1.0
        operation_count = 64.0 + 24.0 * model[:degree].to_f
        numeric_margin = operation_count * Float::EPSILON * [coordinate_scale, 1.0].max
        bound = local_bound + numeric_margin
        max_bound = [max_bound, bound].max
        interval_bounds << { interval: [a,b], bound_mm: bound, control_difference_max_mm: local_bound,
                             numeric_margin_mm: numeric_margin }
      end

      { certified: true, max_bound_mm: max_bound, interval_count: interval_bounds.length,
        certificate: :common_parameter_bezier_difference_convex_hull,
        two_sided_hausdorff_bound: true, interval_bounds: interval_bounds,
        formal_interval_arithmetic: false,
        roundoff_model: :scale_dependent_float_epsilon_margin }
    rescue StandardError => e
      { certified: false, reason: :source_fit_certificate_exception, detail: "#{e.class}: #{e.message}" }
    end

    def interpolate(a, b, t)
      SpatialMath.add(SpatialMath.scale(a, 1.0 - t), SpatialMath.scale(b, t))
    end

    # Extract the exact Bezier sub-curve over normalized interval [t0,t1].
    def sub_bezier_controls(control_points, t0, t1)
      lo = SpatialMath.clamp(t0.to_f, 0.0, 1.0)
      hi = SpatialMath.clamp(t1.to_f, 0.0, 1.0)
      raise ArgumentError, 'invalid Bezier sub-interval' unless hi > lo
      left = if hi < 1.0 - 1.0e-14
               split_bezier(control_points, hi)[0]
             else
               control_points.map(&:dup)
             end
      return left if lo <= 1.0e-14
      split_bezier(left, lo / hi)[1]
    end

    def error_metrics(source, model)
      # The conservative certificate is authoritative. Vertex residuals are
      # retained as inexpensive diagnostics and as the RMS input to composite
      # model scoring; they never replace the between-vertex bound.
      params = model[:parameters]
      return nil unless params && params.length == source.length
      vertex_errors = source.each_with_index.map do |point, i|
        fitted = evaluate(model[:control_points], model[:knots], model[:degree], params[i])
        SpatialMath.distance(point, fitted)
      end
      certificate = source_fit_certificate(source, model)
      return nil unless certificate[:certified]
      vertex_max = vertex_errors.max || Float::INFINITY
      { max_error: certificate[:max_bound_mm], certified_max_error: certificate[:max_bound_mm],
        estimated_max_error: vertex_max, vertex_residual_max: vertex_max,
        rms_error: Math.sqrt(vertex_errors.sum { |e| e * e } / vertex_errors.length.to_f),
        source_fit_certificate: certificate,
        validation_method: :common_parameter_bezier_difference_certificate,
        diagnostic_method: :source_vertex_correspondence_residual }
    end

    def sample(model, initial_steps: 64, flatness: 0.025, max_depth: 14)
      cp=model[:control_points]; knots=model[:knots]; degree=model[:degree]
      out=[evaluate(cp,knots,degree,0.0)]
      recurse=nil
      recurse=lambda do |u0,p0,u1,p1,depth|
        um=0.5*(u0+u1); pm=evaluate(cp,knots,degree,um)
        deviation=SpatialMath.point_segment_distance(pm,p0,p1)
        if deviation<=flatness || depth>=max_depth
          out << p1
        else
          recurse.call(u0,p0,um,pm,depth+1)
          recurse.call(um,pm,u1,p1,depth+1)
        end
      end
      initial_steps.times do |i|
        u0=i.to_f/initial_steps; u1=(i+1).to_f/initial_steps
        p0=evaluate(cp,knots,degree,u0); p1=evaluate(cp,knots,degree,u1)
        recurse.call(u0,p0,u1,p1,0)
      end
      out
    end

    # Extracts Bezier spans by knot insertion. Each returned control polygon
    # encloses its corresponding B-spline span by the convex-hull property.
    def bezier_spans(model)
      cps = model[:control_points].map(&:dup)
      knots = model[:knots].dup
      degree = model[:degree]
      internal = knots.select { |u| u > knots[degree] + 1.0e-12 && u < knots[cps.length] - 1.0e-12 }.uniq
      internal.each do |u|
        multiplicity = knots.count { |v| (v - u).abs <= 1.0e-12 }
        (degree - multiplicity).times do
          cps, knots = insert_knot_once(cps, knots, degree, u)
        end
      end
      n = cps.length - 1
      spans = []
      (degree..n).each do |k|
        next if knots[k + 1] - knots[k] <= 1.0e-12
        spans << { u0: knots[k], u1: knots[k + 1], control_points: cps[(k - degree)..k].map(&:dup) }
      end
      spans
    end

    def insert_knot_once(control_points, knots, degree, value)
      n = control_points.length - 1
      k = (degree..n).find { |i| knots[i] <= value && value < knots[i + 1] }
      raise ArgumentError, 'knot insertion parameter outside active domain' unless k
      multiplicity = knots.count { |u| (u - value).abs <= 1.0e-12 }
      raise ArgumentError, 'knot multiplicity exceeds degree' if multiplicity >= degree
      q = Array.new(n + 2)
      (0..(k - degree)).each { |i| q[i] = control_points[i].dup }
      (k - multiplicity..n).each { |i| q[i + 1] = control_points[i].dup }
      ((k - degree + 1)..(k - multiplicity)).each do |i|
        denominator = knots[i + degree] - knots[i]
        alpha = denominator.abs > 1.0e-15 ? (value - knots[i]) / denominator : 0.0
        q[i] = SpatialMath.add(SpatialMath.scale(control_points[i], alpha),
                               SpatialMath.scale(control_points[i - 1], 1.0 - alpha))
      end
      new_knots = knots[0..k] + [value] + knots[(k + 1)..-1]
      raise 'knot insertion produced invalid control polygon' if q.any?(&:nil?)
      [q, new_knots]
    end

    def split_bezier(control_points, t = 0.5)
      levels = [control_points.map(&:dup)]
      while levels[-1].length > 1
        previous = levels[-1]
        levels << previous.each_cons(2).map do |a, b|
          SpatialMath.add(SpatialMath.scale(a, 1.0 - t), SpatialMath.scale(b, t))
        end
      end
      left = levels.map(&:first)
      right = levels.map(&:last).reverse
      [left, right]
    end

    # A two-sided Hausdorff certificate for one Bezier span and its endpoint
    # chord. Convex-hull flatness bounds curve->chord. Monotone projection of
    # the Bezier control polygon onto the chord guarantees chord->curve coverage.
    def bezier_chord_certificate(control_points)
      first = control_points.first
      last = control_points.last
      chord = SpatialMath.sub(last, first)
      length = SpatialMath.norm(chord)
      return { certified: false, reason: :degenerate_chord } if length <= 1.0e-12
      axis = SpatialMath.scale(chord, 1.0 / length)
      projections = control_points.map { |p| SpatialMath.dot(SpatialMath.sub(p, first), axis) }
      scale = [1.0, control_points.flatten.map(&:abs).max || 1.0, length].max
      numeric_margin = 64.0 * Float::EPSILON * scale
      monotone = projections.each_cons(2).all? { |a, b| b >= a - numeric_margin }
      within_chord = projections.all? { |v| v >= -numeric_margin && v <= length + numeric_margin }
      flatness = control_points.map { |p| SpatialMath.point_segment_distance(p, first, last) }.max || 0.0
      { certified: monotone && within_chord, flatness_bound: flatness + numeric_margin,
        monotone_projection: monotone, within_chord_projection: within_chord,
        numeric_margin: numeric_margin }
    end

    def certified_sample(model, tolerance_mm: 0.01, max_depth: 24, max_segments: 20_000)
      raise ArgumentError, 'tolerance must be positive' unless tolerance_mm.to_f > 0.0
      spans = bezier_spans(model)
      return { accepted: false, reason: :no_bezier_spans } if spans.empty?
      output = []
      bounds = []
      segment_count = 0
      recurse = nil
      recurse = lambda do |control_polygon, depth|
        cert = bezier_chord_certificate(control_polygon)
        if cert[:certified] && cert[:flatness_bound] <= tolerance_mm
          segment_count += 1
          return nil if segment_count > max_segments
          return { points: [control_polygon.first, control_polygon.last], bound: cert[:flatness_bound] }
        end
        return nil if depth >= max_depth
        left, right = split_bezier(control_polygon, 0.5)
        a = recurse.call(left, depth + 1)
        return nil unless a
        b = recurse.call(right, depth + 1)
        return nil unless b
        { points: a[:points][0...-1] + b[:points], bound: [a[:bound], b[:bound]].max }
      end

      spans.each do |span|
        part = recurse.call(span[:control_points], 0)
        return { accepted: false, reason: :bezier_bound_not_certified,
                 span: [span[:u0], span[:u1]], max_depth: max_depth } unless part
        if output.empty?
          output.concat(part[:points])
        else
          output.concat(part[:points][1..-1])
        end
        bounds << part[:bound]
      end
      return { accepted: false, reason: :segment_limit_exceeded } if output.length - 1 > max_segments
      { accepted: true, points: output, max_bound_mm: bounds.max || 0.0,
        segment_count: output.length - 1, certificate: :bezier_convex_hull_monotone_projection,
        two_sided_hausdorff_bound: true, formal_interval_arithmetic: false,
        roundoff_model: :scale_dependent_float_epsilon_margin }
    rescue StandardError => e
      { accepted: false, reason: :certification_exception, detail: "#{e.class}: #{e.message}" }
    end

    def failure(reason, extra={}); {accepted:false,reason:reason}.merge(extra); end
  end
end
