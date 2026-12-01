# frozen_string_literal: true
require_relative 'spatial_math'
require_relative 'curve_deviation'
require_relative 'projection_diagnostics'
require_relative 'bspline_fit'
require_relative 'helix_fit'
require_relative 'composite_segmenter'
require_relative '../lines_to_arcs/core/fit_engine'

module LinesToArcs3
  class HybridEngine
    DEFAULT_TOLERANCE_MM = 0.10
    DEFAULT_OPTIONS = {
      tolerance_mm: DEFAULT_TOLERANCE_MM,
      plane_tolerance_mm: DEFAULT_TOLERANCE_MM,
      min_points: 4,
      max_spline_controls: 12,
      spline_flatness_mm: 0.025,
      corner_angle_deg: 35.0,
      max_composite_candidates: 12,
      enable_helix: true,
      enable_spline: true
    }.freeze

    def initialize(**options)
      @options = DEFAULT_OPTIONS.merge(options)
      @circle_engine = LinesToArcs::Core::FitEngine.new(
        tolerance: @options[:tolerance_mm], plane_tolerance: @options[:plane_tolerance_mm]
      )
    end

    def fit(points, allow_composite: true)
      normalized_points = validate(points)
      result = fit_core(normalized_points, allow_composite: allow_composite)
      diagnostic = ProjectionDiagnostics.analyze(normalized_points, fitted: result)
      diagnostic ? result.merge(projection_diagnostic: diagnostic) : result
    rescue ArgumentError, TypeError => e
      failure(:invalid_input, detail: e.message,
              point_count: points.respond_to?(:length) ? points.length : nil)
    end

    def fit_core(points, allow_composite: true)
      pts = validate(points)
      return failure(:insufficient_points) if pts.length < 2
      spike = detect_spike(pts)
      return failure(:suspected_outlier, index: spike[:index], deviation_mm: spike[:deviation]) if spike

      if SpatialMath.distance(pts.first, pts.last) <= 1.0e-8 && pts.length >= 6
        closed = @circle_engine.fit_closed(pts)
        if closed[:accepted]
          certificate = CurveDeviation.certify_circle(pts[0...-1], closed, closed: true,
                                                        tolerance_mm: @options[:tolerance_mm])
          if certificate[:certified] && certificate[:max_bound_mm] <= @options[:tolerance_mm]
            return closed.merge(max_error: certificate[:max_bound_mm],
                                estimated_vertex_max_error: closed[:max_error],
                                source_fit_certificate: certificate,
                                model_type: :closed_circle, output_type: :native_circle)
          end
          closed = closed.merge(accepted: false,
                                reason: certificate[:reason] || :source_curve_deviation_exceeded,
                                max_error: certificate[:max_bound_mm], source_fit_certificate: certificate)
        end
      end

      line = fit_line(pts)
      return line if line[:accepted]

      if pts.length >= 4
        circle = @circle_engine.fit_open(pts)
        if circle[:accepted]
          certificate = CurveDeviation.certify_circle(pts, circle, closed: false,
                                                        tolerance_mm: @options[:tolerance_mm])
          if certificate[:certified] && certificate[:max_bound_mm] <= @options[:tolerance_mm]
            return circle.merge(max_error: certificate[:max_bound_mm],
                                estimated_vertex_max_error: circle[:max_error],
                                source_fit_certificate: certificate,
                                model_type: :arc, output_type: :native_arc)
          end
          circle = circle.merge(accepted: false,
                               reason: certificate[:reason] || :source_curve_deviation_exceeded,
                               max_error: certificate[:max_bound_mm], source_fit_certificate: certificate)
        end
      end
      if pts.length >= 6 && @options[:enable_helix]
        helix = HelixFit.fit(pts, tolerance: @options[:tolerance_mm])
        return helix.merge(model_type: :helix, output_type: :adaptive_polyline) if helix[:accepted]
      end
      spline = nil
      if @options[:enable_spline] && pts.length >= 4
        spline = BSplineFit.fit(pts, tolerance: @options[:tolerance_mm],
                                max_controls: @options[:max_spline_controls])
        spline = spline.merge(model_type: :freeform, output_type: :adaptive_polyline) if spline[:accepted]
      end
      composite = nil
      if allow_composite
        composite = CompositeSegmenter.fit(
          pts, engine: self, tolerance: @options[:tolerance_mm],
          corner_angle_deg: @options[:corner_angle_deg],
          max_candidates: @options[:max_composite_candidates]
        )
      end
      if composite && composite[:accepted]
        spline_cost = CompositeSegmenter.model_cost(spline, tolerance: @options[:tolerance_mm])
        return composite if composite[:objective_cost].to_f < spline_cost - 1.0e-9
      end
      return spline if spline && spline[:accepted]
      return composite if composite && composite[:accepted]

      failure(:no_model_within_tolerance,
              circle_reason: (circle && circle[:reason]),
              helix_reason: (helix && helix[:reason]),
              spline_reason: (spline && spline[:reason]))
    rescue ArgumentError, TypeError => e
      failure(:invalid_input, detail: e.message)
    end

    private

    # Contract: coordinate arrays already use millimetres. SketchUp Point3d
    # exposes Length coordinates in internal inches, so convert those explicitly.
    def validate(points)
      raise ArgumentError, 'points must be an Array' unless points.is_a?(Array)

      points.each_with_index.map do |point, index|
        if point.is_a?(Array)
          coordinates = point
          values = coordinates.map { |value| finite_number!(value, index) }
        elsif point.respond_to?(:x) && point.respond_to?(:y) && point.respond_to?(:z)
          coordinates = [point.x, point.y, point.z]
          values = coordinates.map do |value|
            converted = value.respond_to?(:to_mm) ? value.to_mm : value
            finite_number!(converted, index)
          end
        else
          raise ArgumentError,
                "point[#{index}] must be [x,y,z] in mm or expose x/y/z (got #{point.class})"
        end

        unless values.length == 3
          raise ArgumentError, "point[#{index}] must contain exactly 3 finite numeric coordinates"
        end
        values
      end
    end

    def finite_number!(value, index)
      unless value.is_a?(Numeric) && value.finite?
        raise ArgumentError, "point[#{index}] contains a non-finite or non-numeric coordinate"
      end
      value.to_f
    end

    def fit_line(points)
      a = points.first
      b = points.last
      axis = SpatialMath.normalize(SpatialMath.sub(b, a))
      return failure(:degenerate_line) unless axis

      errors = points.map do |p|
        d = SpatialMath.sub(p, a)
        t = SpatialMath.dot(d, axis)
        closest = SpatialMath.add(a, SpatialMath.scale(axis, [[t, 0.0].max, SpatialMath.distance(a, b)].min))
        SpatialMath.distance(p, closest)
      end
      certificate = CurveDeviation.certify_line(points, nil)
      return failure(certificate[:reason] || :line_certificate_failed, certificate) unless certificate[:certified]
      max = certificate[:max_bound_mm]
      return failure(:line_tolerance_exceeded, max_error: max,
                     source_fit_certificate: certificate) if max > @options[:tolerance_mm]

      { accepted: true, model_type: :line, output_type: :native_line,
        start_point: a.dup, end_point: b.dup, max_error: max,
        estimated_vertex_max_error: errors.max || 0.0,
        rms_error: Math.sqrt(errors.sum { |e| e * e } / errors.length.to_f),
        endpoint_locked: true, source_fit_certificate: certificate,
        algorithm: :strict_endpoint_tls_line, source_point_count: points.length }
    end

    def detect_spike(points)
      return nil if points.length < 3
      (1...(points.length - 1)).each do |i|
        left = SpatialMath.normalize(SpatialMath.sub(points[i - 1], points[i]))
        right = SpatialMath.normalize(SpatialMath.sub(points[i + 1], points[i]))
        next unless left && right
        cosine = SpatialMath.dot(left, right)
        deviation = SpatialMath.point_segment_distance(points[i], points[i - 1], points[i + 1])
        if cosine > Math.cos(25.0 * Math::PI / 180.0) && deviation > @options[:tolerance_mm]
          return { index: i, deviation: deviation }
        end
      end
      nil
    end

    def failure(reason, extra = {})
      { accepted: false, reason: reason }.merge(extra)
    end
  end
end
