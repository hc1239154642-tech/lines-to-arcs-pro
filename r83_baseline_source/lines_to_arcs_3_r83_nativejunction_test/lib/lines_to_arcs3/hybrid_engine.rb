# frozen_string_literal: true
require_relative 'precision_standard'
require_relative 'spatial_math'
require_relative 'curve_deviation'
require_relative 'projection_diagnostics'
require_relative 'equal_chord_arc_fit'
require_relative 'bspline_fit'
require_relative 'helix_fit'
require_relative 'composite_segmenter'
require_relative '../lines_to_arcs/core/fit_engine'

module LinesToArcs3
  class HybridEngine
    DEFAULT_TOLERANCE_MM = PrecisionStandard::LIMIT_MM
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
      @options=DEFAULT_OPTIONS.merge(options)
      @circle_engine=LinesToArcs::Core::FitEngine.new(
        tolerance: @options[:tolerance_mm], plane_tolerance: @options[:plane_tolerance_mm]
      )
    end

    def fit(points, allow_composite: true)
      result = fit_core(points, allow_composite: allow_composite)
      # Advisory only: a flattened ellipse does not prove a historical 3D
      # circle. Never alter fitted geometry or invent a recovered 3D radius.
      diagnostic = ProjectionDiagnostics.analyze(points, fitted: result)
      diagnostic ? result.merge(projection_diagnostic: diagnostic) : result
    end

    def fit_core(points, allow_composite: true)
      begin
        pts = validate(points)
      rescue ArgumentError, TypeError => e
        return failure(:invalid_input, detail: "#{e.class}: #{e.message}",
                       failure_stage: :input_validation)
      end
      return failure(:insufficient_points) if pts.length<2
      spike=detect_spike(pts)
      return failure(:suspected_outlier, index: spike[:index], deviation_mm: spike[:deviation]) if spike

      # Opportunistic equal-chord geometry fast path; never bypasses strict certification.
      equal_chord = EqualChordArcFit.fit(pts, tolerance_mm: @options[:tolerance_mm])
      return equal_chord if equal_chord && equal_chord[:accepted]

      # A sharp-cornered closed polygon should be segmented as line/arc pieces,
      # not sent through whole-loop circle and open-arc optimizers first.
      polygonal_corners = polygonal_closed_outline_corner_indices(pts)
      polygonal_closed = polygonal_corners.length >= 3
      if SpatialMath.distance(pts.first,pts.last) <= 1.0e-8 && pts.length>=6 && !polygonal_closed
        closed=@circle_engine.fit_closed(pts)
        if closed[:accepted]
          certificate=CurveDeviation.certify_circle(pts[0...-1],closed,closed:true,tolerance_mm:@options[:tolerance_mm])
          if certificate[:certified] && certificate[:max_bound_mm] <= @options[:tolerance_mm]
            return closed.merge(max_error:certificate[:max_bound_mm],
                                estimated_vertex_max_error:closed[:max_error],
                                source_fit_certificate:certificate,
                                model_type: :closed_circle, output_type: :native_circle)
          end
          closed=closed.merge(accepted:false,reason:certificate[:reason] || :source_curve_deviation_exceeded,
                              max_error:certificate[:max_bound_mm],source_fit_certificate:certificate)
        end
      end

      line=fit_line(pts)
      return line if line[:accepted]

      if pts.length>=4 && !polygonal_closed
        circle=@circle_engine.fit_open(pts)
        if circle[:accepted]
          certificate=CurveDeviation.certify_circle(pts,circle,closed:false,tolerance_mm:@options[:tolerance_mm])
          if certificate[:certified] && certificate[:max_bound_mm] <= @options[:tolerance_mm]
            return circle.merge(max_error:certificate[:max_bound_mm],
                                estimated_vertex_max_error:circle[:max_error],
                                source_fit_certificate:certificate,
                                model_type: :arc, output_type: :native_arc)
          end
          circle=circle.merge(accepted:false,reason:certificate[:reason] || :source_curve_deviation_exceeded,
                              max_error:certificate[:max_bound_mm],source_fit_certificate:certificate)
        end
      end
      if pts.length>=6 && @options[:enable_helix] && !polygonal_closed
        helix=HelixFit.fit(pts,tolerance:@options[:tolerance_mm])
        return helix.merge(model_type: :helix, output_type: :adaptive_polyline) if helix[:accepted]
      end
      spline = nil
      if @options[:enable_spline] && pts.length>=4 && !polygonal_closed
        spline=BSplineFit.fit(pts,tolerance:@options[:tolerance_mm],max_controls:@options[:max_spline_controls])
        spline=spline.merge(model_type: :freeform, output_type: :adaptive_polyline) if spline[:accepted]
      end
      composite = nil
      if allow_composite
        if polygonal_closed
          forced_composite = CompositeSegmenter.fit(
            pts, engine: self, tolerance: @options[:tolerance_mm],
            corner_angle_deg: @options[:corner_angle_deg],
            max_candidates: @options[:max_composite_candidates],
            forced_break_indices: polygonal_corners.reject { |index| index.zero? }
          )
          composite = forced_composite if forced_composite[:accepted]
        end
        unless composite && composite[:accepted]
          composite=CompositeSegmenter.fit(
            pts, engine: self, tolerance: @options[:tolerance_mm],
            corner_angle_deg: @options[:corner_angle_deg],
            max_candidates: @options[:max_composite_candidates]
          )
        end
      end
      if composite && composite[:accepted]
        return composite.merge(preflight: :sharp_cornered_closed_outline,
          polygonal_corner_indices: polygonal_corners) if polygonal_closed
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
      locations = caller_locations(0, 5).map { |location| "#{location.path}:#{location.lineno}" }
      failure(:fit_execution_error,
              detail: "#{e.class}: #{e.message}",
              failure_stage: :geometry_fit_or_certification,
              source_locations: locations)
    end

    private

    def validate(points)
      raise ArgumentError, "points must be an Array (got #{points.class})" unless points.is_a?(Array)
      points.each_with_index do |point, index|
        unless point.is_a?(Array) && point.length == 3
          shape = point.respond_to?(:length) ? "length=#{point.length}" : 'no coordinate length'
          raise ArgumentError, "point[#{index}] must be a 3-value Array (got #{point.class}, #{shape})"
        end
        invalid = point.each_with_index.reject do |value, _axis|
          value.is_a?(Numeric) && value.real? && value.finite?
        end
        unless invalid.empty?
          detail = invalid.map { |value, axis| "#{%w[X Y Z][axis]}=#{value.class}" }.join(', ')
          raise ArgumentError, "point[#{index}] has non-finite or non-real coordinate(s): #{detail}"
        end
      end
      points.map { |point| point.map(&:to_f) }
    rescue NoMethodError, RangeError => e
      raise ArgumentError, "point conversion failed: #{e.class}: #{e.message}"
    end

    # Three or more strong corners identify a polygonal closed outline. This
    # is a routing hint only: it changes no tolerance, endpoint, or acceptance
    # rule. Smooth/coarse circular loops continue through the circle fitters.
    def polygonal_closed_outline_corner_indices(points)
      # Four straight boundary Edges produce five samples including closure.
      # Do not require extra subdivisions along every side to recognize a rectangle.
      return [] if points.length < 5
      return [] if SpatialMath.distance(points.first, points.last) > 1.0e-8
      ring = points[0...-1]
      return [] if ring.length < 4
      ring.each_index.select do |index|
        previous = ring[(index - 1) % ring.length]
        current = ring[index]
        following = ring[(index + 1) % ring.length]
        incoming = SpatialMath.normalize(SpatialMath.sub(current, previous))
        outgoing = SpatialMath.normalize(SpatialMath.sub(following, current))
        next false unless incoming && outgoing
        angle = Math.acos(SpatialMath.clamp(SpatialMath.dot(incoming, outgoing), -1.0, 1.0))
        angle * 180.0 / Math::PI >= 70.0
      end
    end

    def fit_line(points)
      a=points.first; b=points.last; axis=SpatialMath.normalize(SpatialMath.sub(b,a))
      return failure(:degenerate_line) unless axis
      errors=points.map do |p|
        d=SpatialMath.sub(p,a)
        t=SpatialMath.dot(d,axis)
        closest=SpatialMath.add(a,SpatialMath.scale(axis,[[t,0.0].max,SpatialMath.distance(a,b)].min))
        SpatialMath.distance(p,closest)
      end
      certificate=CurveDeviation.certify_line(points,nil)
      return failure(certificate[:reason] || :line_certificate_failed,certificate) unless certificate[:certified]
      max=certificate[:max_bound_mm]
      return failure(:line_tolerance_exceeded,max_error:max,source_fit_certificate:certificate) if max>@options[:tolerance_mm]
      {accepted:true,model_type: :line,output_type: :native_line,start_point:a.dup,end_point:b.dup,
       max_error:max,estimated_vertex_max_error:errors.max || 0.0,
       rms_error:Math.sqrt(errors.sum { |e| e*e }/errors.length.to_f),endpoint_locked:true,
       source_fit_certificate:certificate,
       algorithm: :strict_endpoint_tls_line,source_point_count:points.length}
    end

    # Conservative isolated-spike detector: only flags a point when its adjacent
    # rays nearly reverse toward the same side and the point is far from the chord.
    def detect_spike(points)
      return nil if points.length<3
      (1...(points.length-1)).each do |i|
        left=SpatialMath.normalize(SpatialMath.sub(points[i-1],points[i]))
        right=SpatialMath.normalize(SpatialMath.sub(points[i+1],points[i]))
        next unless left && right
        cosine=SpatialMath.dot(left,right)
        deviation=SpatialMath.point_segment_distance(points[i],points[i-1],points[i+1])
        if cosine>Math.cos(25.0*Math::PI/180.0) && deviation>@options[:tolerance_mm]
          return {index:i,deviation:deviation}
        end
      end
      nil
    end

    def failure(reason,extra={}); {accepted:false,reason:reason}.merge(extra); end
  end
end
