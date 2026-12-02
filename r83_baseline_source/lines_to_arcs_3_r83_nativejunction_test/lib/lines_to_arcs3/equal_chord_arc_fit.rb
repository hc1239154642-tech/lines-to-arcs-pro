# frozen_string_literal: true
require_relative 'spatial_math'
require_relative 'curve_deviation'

module LinesToArcs3
  # Exact-geometry fast path learned from the supplied SU Lines To Arcs plugin.
  # Equal consecutive chord lengths provide a useful circle-center construction:
  # intersect the in-plane perpendicular bisectors of each adjacent chord pair.
  # This is only a candidate generator; CurveDeviation remains the final gate.
  module EqualChordArcFit
    module_function

    LENGTH_TOLERANCE_MM = 0.10
    MIN_POINTS = 4
    TURN_EPS = 1.0e-7
    PARALLEL_EPS = 1.0e-12

    def fit(points, tolerance_mm: PrecisionStandard::LIMIT_MM)
      return nil unless points.is_a?(Array) && points.length >= MIN_POINTS
      closed = SpatialMath.distance(points.first, points.last) <= 1.0e-8
      source = closed ? points[0...-1] : points
      return nil if source.length < MIN_POINTS

      chord_lengths = if closed
        source.each_with_index.map { |point, i| SpatialMath.distance(point, source[(i + 1) % source.length]) }
      else
        source.each_cons(2).map { |a, b| SpatialMath.distance(a, b) }
      end
      return nil if chord_lengths.any? { |length| !length.finite? || length <= 1.0e-9 }
      return nil if chord_lengths.max - chord_lengths.min > LENGTH_TOLERANCE_MM

      triples = if closed
        ring = source + [source[0], source[1]]
        (0...source.length).map { |i| ring[i, 3] }
      else
        source.each_cons(3).to_a
      end
      centers = []
      normals = []
      triples.each do |a, b, c|
        local = pair_circle(a, b, c)
        return nil unless local
        if normals.any? && SpatialMath.dot(normals.first, local[:normal]) < 0.995
          return nil
        end
        centers << local[:center]
        normals << local[:normal]
      end
      return nil if centers.empty?

      center = centers.transpose.map { |axis| axis.sum / axis.length.to_f }
      normal = SpatialMath.normalize(normals.transpose.map { |axis| axis.sum / axis.length.to_f })
      return nil unless normal

      if closed
        radius = source.sum { |point| SpatialMath.distance(point, center) } / source.length.to_f
        xaxis = SpatialMath.normalize(SpatialMath.sub(source.first, center))
        return nil unless xaxis
        model = { center: center, normal: normal, xaxis: xaxis, radius: radius }
        certificate = CurveDeviation.certify_circle(source, model, closed: true,
                                                      tolerance_mm: tolerance_mm)
        return nil unless certificate[:certified] && certificate[:max_bound_mm] <= tolerance_mm
        return {
          accepted: true, geometry_type: :closed_circle,
          model_type: :closed_circle, output_type: :native_circle,
          center: center, radius: radius, normal: normal, xaxis: xaxis,
          start_point: source.first.dup, end_point: source.first.dup,
          sweep: 2.0 * Math::PI, max_error: certificate[:max_bound_mm],
          rms_error: radial_rms(source, center, radius),
          source_point_count: points.length,
          source_fit_certificate: certificate,
          algorithm: :equal_chord_perpendicular_bisectors
        }
      end

      start_point = source.first
      end_point = source.last
      chord = SpatialMath.sub(end_point, start_point)
      chord_axis = SpatialMath.normalize(chord)
      return nil unless chord_axis
      projected_normal = SpatialMath.sub(normal, SpatialMath.scale(chord_axis, SpatialMath.dot(normal, chord_axis)))
      exact_normal = SpatialMath.normalize(projected_normal)
      return nil unless exact_normal
      bisector = SpatialMath.normalize(SpatialMath.cross(exact_normal, chord_axis))
      return nil unless bisector
      midpoint = SpatialMath.scale(SpatialMath.add(start_point, end_point), 0.5)
      exact_center = SpatialMath.add(midpoint,
        SpatialMath.scale(bisector, SpatialMath.dot(SpatialMath.sub(center, midpoint), bisector)))
      radius = SpatialMath.distance(exact_center, start_point)
      return nil unless radius.finite? && radius > 1.0e-9
      xaxis = SpatialMath.normalize(SpatialMath.sub(start_point, exact_center))
      yaxis = SpatialMath.normalize(SpatialMath.cross(exact_normal, xaxis))
      return nil unless xaxis && yaxis
      end_vector = SpatialMath.sub(end_point, exact_center)
      sweep = Math.atan2(SpatialMath.dot(end_vector, yaxis), SpatialMath.dot(end_vector, xaxis))
      sweep += 2.0 * Math::PI if sweep <= 0.0
      return nil unless sweep > TURN_EPS && sweep < 2.0 * Math::PI - TURN_EPS

      model = { center: exact_center, normal: exact_normal, xaxis: xaxis, radius: radius }
      certificate = CurveDeviation.certify_circle(points, model, closed: false,
                                                    tolerance_mm: tolerance_mm)
      return nil unless certificate[:certified] && certificate[:max_bound_mm] <= tolerance_mm
      {
        accepted: true, geometry_type: :open_arc,
        model_type: :arc, output_type: :native_arc,
        center: exact_center, radius: radius, normal: exact_normal, xaxis: xaxis,
        start_point: start_point.dup, end_point: end_point.dup,
        sweep: sweep, sweep_signed: sweep,
        max_error: certificate[:max_bound_mm],
        rms_error: radial_rms(points, exact_center, radius),
        source_point_count: points.length,
        source_fit_certificate: certificate,
        algorithm: :equal_chord_perpendicular_bisectors
      }
    rescue ArgumentError, TypeError, ZeroDivisionError
      nil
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
