# frozen_string_literal: true
require_relative 'spatial_math'
require_relative 'curve_deviation'

module LinesToArcs3
  # Geometry-first fast path learned from the supplied SULinesToArcs sample.
  # Local perpendicular-bisector solutions are traced from both ends toward
  # the middle; their consensus only proposes a circle. The common strict
  # source-to-curve certificate remains the sole acceptance gate.
  module EqualChordArcFit
    module_function

    LENGTH_TOLERANCE_MM = 0.10
    MIN_POINTS = 4
    TURN_EPS = 1.0e-7
    PARALLEL_EPS = 1.0e-12
    NORMAL_DOT_MIN = 0.995
    CENTER_SPREAD_FACTOR = 4.0

    def fit(points, tolerance_mm: PrecisionStandard::LIMIT_MM)
      return nil unless valid_points?(points) && points.length >= MIN_POINTS
      pts = points.map { |point| point.map(&:to_f) }
      closed = SpatialMath.distance(pts.first, pts.last) <= 1.0e-8
      source = closed ? pts[0...-1] : pts
      return nil if source.length < MIN_POINTS

      chord_lengths = if closed
        source.each_with_index.map { |point, i| SpatialMath.distance(point, source[(i + 1) % source.length]) }
      else
        source.each_cons(2).map { |a, b| SpatialMath.distance(a, b) }
      end
      return nil if chord_lengths.any? { |length| !length.finite? || length <= 1.0e-9 }
      chord_spread = chord_lengths.max - chord_lengths.min
      return nil if chord_spread > LENGTH_TOLERANCE_MM

      local = trace_local_circles(source, closed: closed)
      return nil unless local && !local.empty?
      centers = local.map { |item| item[:center] }
      normals = local.map { |item| item[:normal] }
      center = robust_center(centers)
      normal = consensus_normal(normals)
      return nil unless center && normal
      center_spread = centers.map { |candidate| SpatialMath.distance(candidate, center) }.max || 0.0
      # This is a conservative fast-path gate, not a user tolerance override.
      # Difficult/noisy cases fall through to the general multi-seed fitter.
      return nil if center_spread > [tolerance_mm * CENTER_SPREAD_FACTOR, 1.0e-6].max

      accumulated_turn = local.sum { |item| item[:turn] }
      # An open chain has n chords but only n-1 interior vertices. Each local
      # three-point solution measures one chord's central turn; add one robust
      # representative turn for the two unbracketed end chords. A closed ring
      # already has a local triple at every vertex and needs no correction.
      unless closed
        representative_turn = SpatialMath.median(local.map { |item| item[:turn] })
        return nil unless representative_turn && representative_turn.finite?
        accumulated_turn += representative_turn
      end

      if closed
        return nil if (accumulated_turn - 2.0 * Math::PI).abs > [1.0e-5, source.length * 1.0e-8].max
        radius = source.sum { |point| SpatialMath.distance(point, center) } / source.length.to_f
        xaxis = SpatialMath.normalize(SpatialMath.sub(source.first, center))
        return nil unless xaxis
        model = { center: center, normal: normal, xaxis: xaxis, radius: radius }
        certificate = CurveDeviation.certify_circle(source, model, closed: true, tolerance_mm: tolerance_mm)
        return nil unless certified_within?(certificate, tolerance_mm)
        return {
          accepted: true, geometry_type: :closed_circle, model_type: :closed_circle,
          output_type: :native_circle, center: center, radius: radius, normal: normal,
          xaxis: xaxis, start_point: source.first.dup, end_point: source.first.dup,
          sweep: 2.0 * Math::PI, max_error: certificate[:max_bound_mm],
          rms_error: radial_rms(source, center, radius), source_point_count: pts.length,
          source_fit_certificate: certificate,
          chord_spread_mm: chord_spread, local_center_spread_mm: center_spread,
          accumulated_turn_rad: accumulated_turn,
          algorithm: :equal_chord_bidirectional_perpendicular_bisectors
        }
      end

      start_point = source.first
      end_point = source.last
      chord_axis = SpatialMath.normalize(SpatialMath.sub(end_point, start_point))
      return nil unless chord_axis
      projected_normal = SpatialMath.sub(normal, SpatialMath.scale(chord_axis, SpatialMath.dot(normal, chord_axis)))
      exact_normal = SpatialMath.normalize(projected_normal)
      return nil unless exact_normal
      bisector = SpatialMath.normalize(SpatialMath.cross(exact_normal, chord_axis))
      return nil unless bisector
      midpoint = SpatialMath.scale(SpatialMath.add(start_point, end_point), 0.5)
      exact_center = SpatialMath.add(midpoint, SpatialMath.scale(bisector,
        SpatialMath.dot(SpatialMath.sub(center, midpoint), bisector)))
      radius = SpatialMath.distance(exact_center, start_point)
      return nil unless radius.finite? && radius > 1.0e-9
      xaxis = SpatialMath.normalize(SpatialMath.sub(start_point, exact_center))
      yaxis = SpatialMath.normalize(SpatialMath.cross(exact_normal, xaxis))
      return nil unless xaxis && yaxis
      end_vector = SpatialMath.sub(end_point, exact_center)
      sweep = Math.atan2(SpatialMath.dot(end_vector, yaxis), SpatialMath.dot(end_vector, xaxis))
      sweep += 2.0 * Math::PI if sweep <= 0.0
      return nil unless sweep > TURN_EPS && sweep < 2.0 * Math::PI - TURN_EPS
      # The sum of signed local turns must agree with the endpoint-derived
      # sweep. This catches reversed, folded, and self-winding chains.
      return nil if (sweep - accumulated_turn).abs > [1.0e-5, source.length * 1.0e-8].max
      model = { center: exact_center, normal: exact_normal, xaxis: xaxis, radius: radius }
      certificate = CurveDeviation.certify_circle(pts, model, closed: false, tolerance_mm: tolerance_mm)
      return nil unless certified_within?(certificate, tolerance_mm)
      {
        accepted: true, geometry_type: :open_arc, model_type: :arc,
        output_type: :native_arc, center: exact_center, radius: radius,
        normal: exact_normal, xaxis: xaxis, start_point: start_point.dup,
        end_point: end_point.dup, sweep: sweep, sweep_signed: sweep,
        max_error: certificate[:max_bound_mm],
        rms_error: radial_rms(source, exact_center, radius), source_point_count: pts.length,
        source_fit_certificate: certificate, chord_spread_mm: chord_spread,
        local_center_spread_mm: center_spread, accumulated_turn_rad: accumulated_turn,
        endpoint_locked: true,
        algorithm: :equal_chord_bidirectional_perpendicular_bisectors
      }
    rescue ArgumentError, TypeError, ZeroDivisionError
      nil
    end

    def valid_points?(points)
      points.is_a?(Array) && points.all? do |point|
        point.is_a?(Array) && point.length == 3 && point.all? do |value|
          value.is_a?(Numeric) && value.real? && value.finite?
        end
      end
    end

    # Trace from both chain ends. Reversing a local triple reverses its normal;
    # orient every result to the seed normal before combining the two traces.
    def trace_local_circles(source, closed:)
      ring = closed ? source + [source[0], source[1]] : source
      triples = if closed
        (0...source.length).map { |i| ring[i, 3] }
      else
        source.each_cons(3).to_a
      end
      return nil if triples.empty?
      forward = triples.map { |triple| pair_circle(*triple) }
      return nil if forward.any?(&:nil?)
      reverse = triples.reverse.map { |triple| pair_circle(*triple.reverse) }
      return nil if reverse.any?(&:nil?)
      seed_normal = forward.first[:normal]
      merged = []
      forward.each_with_index do |item, i|
        f = orient_local(item, seed_normal)
        r = orient_local(reverse[reverse.length - 1 - i], seed_normal)
        return nil unless f && r
        # Same physical local triple reached from opposite directions must
        # produce the same circle centre and normal within floating tolerance.
        return nil if SpatialMath.distance(f[:center], r[:center]) > 1.0e-6
        merged << { center: SpatialMath.scale(SpatialMath.add(f[:center], r[:center]), 0.5),
                    normal: SpatialMath.normalize(SpatialMath.add(f[:normal], r[:normal])),
                    turn: f[:turn] }
      end
      return nil if merged.any? { |item| !item[:normal] }
      merged
    end

    def orient_local(item, reference_normal)
      dot = SpatialMath.dot(item[:normal], reference_normal)
      return nil if dot.abs < NORMAL_DOT_MIN
      if dot < 0.0
        { center: item[:center], normal: SpatialMath.scale(item[:normal], -1.0), turn: item[:turn] }
      else
        item
      end
    end

    def robust_center(centers)
      return nil if centers.empty?
      centers.transpose.map { |axis| SpatialMath.median(axis) }
    end

    def consensus_normal(normals)
      return nil if normals.empty?
      reference = normals.first
      aligned = normals.map do |normal|
        dot = SpatialMath.dot(normal, reference)
        return nil if dot.abs < NORMAL_DOT_MIN
        dot < 0.0 ? SpatialMath.scale(normal, -1.0) : normal
      end
      SpatialMath.normalize(aligned.transpose.map { |axis| axis.sum / aligned.length.to_f })
    end

    def certified_within?(certificate, tolerance_mm)
      certificate && certificate[:certified] && certificate[:max_bound_mm].is_a?(Numeric) &&
        certificate[:max_bound_mm].finite? && certificate[:max_bound_mm] <= tolerance_mm
    end

    def pair_circle(a, b, c)
      u1 = SpatialMath.sub(b, a)
      u2 = SpatialMath.sub(c, b)
      cross = SpatialMath.cross(u1, u2)
      normal = SpatialMath.normalize(cross)
      return nil unless normal
      turn = Math.atan2(SpatialMath.norm(cross), SpatialMath.dot(u1, u2))
      return nil if turn <= TURN_EPS || turn >= Math::PI - TURN_EPS
      d1 = SpatialMath.normalize(SpatialMath.cross(normal, u1))
      d2 = SpatialMath.normalize(SpatialMath.cross(normal, u2))
      return nil unless d1 && d2
      denominator = SpatialMath.dot(SpatialMath.cross(d1, d2), normal)
      return nil if denominator.abs <= PARALLEL_EPS
      m1 = SpatialMath.scale(SpatialMath.add(a, b), 0.5)
      m2 = SpatialMath.scale(SpatialMath.add(b, c), 0.5)
      t = SpatialMath.dot(SpatialMath.cross(SpatialMath.sub(m2, m1), d2), normal) / denominator
      center = SpatialMath.add(m1, SpatialMath.scale(d1, t))
      radius = SpatialMath.distance(center, b)
      return nil unless center.all?(&:finite?) && radius.finite? && radius > 1.0e-9
      { center: center, normal: normal, radius: radius, turn: turn }
    end

    def radial_rms(points, center, radius)
      errors = points.map { |point| (SpatialMath.distance(point, center) - radius).abs }
      Math.sqrt(errors.sum { |error| error * error } / errors.length.to_f)
    end
  end
end
