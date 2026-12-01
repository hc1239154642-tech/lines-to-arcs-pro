# frozen_string_literal: true

require_relative 'math'
require_relative 'plane_fit'
require_relative 'circle_fit'
require_relative 'endpoint_fit'

module LinesToArcs
  module Core
    class FitEngine
      DEFAULT_TOLERANCE = 0.10 # millimeters
      MIN_OPEN_POINTS = 4
      MIN_CLOSED_POINTS = 6

      def initialize(tolerance: DEFAULT_TOLERANCE, plane_tolerance: DEFAULT_TOLERANCE,
                     min_open_points: MIN_OPEN_POINTS, min_closed_points: MIN_CLOSED_POINTS,
                     min_sagitta_factor: 2.0)
        @tolerance = Float(tolerance)
        @plane_tolerance = Float(plane_tolerance)
        @min_open_points = Integer(min_open_points)
        @min_closed_points = Integer(min_closed_points)
        @min_sagitta_factor = Float(min_sagitta_factor)
        raise ArgumentError, 'tolerance must be positive and finite' unless @tolerance.finite? && @tolerance > 0.0
        raise ArgumentError, 'plane_tolerance must be positive and finite' unless @plane_tolerance.finite? && @plane_tolerance > 0.0
      end

      def fit_open(points)
        pts = validate_points(points)
        return failure(:insufficient_points) if pts.length < @min_open_points
        plane = PlaneFit.open_chain(pts)
        return failure(:plane_degenerate) unless plane
        return failure(:plane_error_exceeded, plane_error: plane[:max_error]) if plane[:max_error] > @plane_tolerance
        xy = PlaneFit.project(pts, plane)
        fit = EndpointFit.fit(xy, tolerance: @tolerance, min_sagitta_factor: @min_sagitta_factor)
        return fit unless fit[:accepted]
        center2 = fit[:center_local]
        center3 = MathUtil.add(plane[:origin], MathUtil.add(MathUtil.scale(plane[:u], center2[0]), MathUtil.scale(plane[:v], center2[1])))
        normal = fit[:direction] == :clockwise ? MathUtil.scale(plane[:normal], -1.0) : plane[:normal]
        xaxis = MathUtil.normalize(MathUtil.sub(pts.first, center3))
        return failure(:invalid_start_axis) unless xaxis
        yaxis = MathUtil.normalize(MathUtil.cross(normal, xaxis))
        return failure(:invalid_arc_frame) unless yaxis
        signed_sweep = fit[:sweep_signed]
        # Recompute 3D residuals from original points; this is the common acceptance gate.
        residual3 = pts.map do |p|
          d = MathUtil.sub(p, center3)
          radial = Math.sqrt(MathUtil.dot(d, xaxis)**2 + MathUtil.dot(d, yaxis)**2)
          height = MathUtil.dot(d, normal)
          Math.sqrt((radial - fit[:radius])**2 + height**2)
        end
        max3 = residual3.max || 0.0
        rms3 = Math.sqrt(residual3.sum { |e| e * e } / residual3.length.to_f)
        return failure(:max_3d_error_exceeded, max_3d_error: max3, plane_error: plane[:max_error]) if max3 > @tolerance
        return failure(:plane_error_exceeded, max_3d_error: max3, plane_error: plane[:max_error]) if plane[:max_error] > @plane_tolerance
        {
          accepted: true, geometry_type: :open_arc,
          center: center3, radius: fit[:radius], normal: normal, xaxis: xaxis,
          start_point: pts.first.dup, end_point: pts.last.dup,
          sweep: fit[:sweep], sweep_signed: signed_sweep,
          max_error: max3, rms_error: rms3,
          radial_max_error: fit[:max_error], plane_error: plane[:max_error],
          endpoint_error: fit[:endpoint_error], sagitta: fit[:sagitta],
          curvature_observability: fit[:sagitta] / [@tolerance, 1.0e-12].max,
          iterations: fit[:iterations], algorithm: :multi_seed_strict_endpoint_1d,
          source_point_count: pts.length
        }
      rescue ArgumentError, TypeError
        failure(:invalid_points)
      end

      def fit_closed(points)
        pts = validate_points(points)
        if pts.length > 3 && MathUtil.distance(pts.first, pts.last) <= 1.0e-9
          pts = pts[0...-1]
        end
        return failure(:insufficient_points) if pts.length < @min_closed_points
        plane = PlaneFit.closed_loop(pts)
        return failure(:plane_degenerate) unless plane
        return failure(:plane_error_exceeded, plane_error: plane[:max_error]) if plane[:max_error] > @plane_tolerance
        xy = PlaneFit.project(pts, plane)
        initializers = [CircleFit.hyper(xy), CircleFit.taubin(xy), CircleFit.pratt(xy), CircleFit.kasa(xy)].compact
        return failure(:initial_fit_failed) if initializers.empty?
        weights = Array.new(xy.length, 1.0 / xy.length.to_f)
        optimized = initializers.map { |initial| CircleFit.geometric_lm(xy, initial, weights: weights) }
        optimized.compact!
        optimized.select! { |candidate| candidate[:status] == :converged }
        opt = optimized.min_by { |candidate| candidate[:objective] }
        return failure(:geometric_optimization_failed) unless opt
        cx, cy = opt[:center]
        condition_number = CircleFit.geometric_condition_number(xy, cx, cy)
        return failure(:ill_conditioned_circle_fit, condition_number: condition_number) if condition_number > 1.0e12
        radius = opt[:radius]
        return failure(:invalid_radius) unless radius.finite? && radius > 0.0
        angles = xy.map { |x, y| Math.atan2(y - cy, x - cx) }
        sweep, ok = MathUtil.ordered_sweep(angles, closed: true)
        return failure(:non_monotonic_sweep) unless ok
        return failure(:not_full_circle, sweep: sweep) if (sweep.abs - 2.0 * Math::PI).abs > 0.02
        center3 = MathUtil.add(plane[:origin], MathUtil.add(MathUtil.scale(plane[:u], cx), MathUtil.scale(plane[:v], cy)))
        normal = sweep < 0.0 ? MathUtil.scale(plane[:normal], -1.0) : plane[:normal]
        xaxis = MathUtil.normalize(MathUtil.sub(pts.first, center3))
        return failure(:invalid_start_axis) unless xaxis
        yaxis = MathUtil.normalize(MathUtil.cross(normal, xaxis))
        return failure(:invalid_circle_frame) unless yaxis
        residuals = pts.map do |p|
          d = MathUtil.sub(p, center3)
          radial = Math.sqrt(MathUtil.dot(d, xaxis)**2 + MathUtil.dot(d, yaxis)**2)
          height = MathUtil.dot(d, normal)
          Math.sqrt((radial - radius)**2 + height**2)
        end
        max3 = residuals.max || 0.0
        rms3 = Math.sqrt(residuals.sum { |e| e * e } / residuals.length.to_f)
        return failure(:max_3d_error_exceeded, max_3d_error: max3, plane_error: plane[:max_error]) if max3 > @tolerance
        {
          accepted: true, geometry_type: :closed_circle,
          center: center3, radius: radius, normal: normal, xaxis: xaxis,
          start_point: pts.first.dup, end_point: pts.first.dup,
          sweep: 2.0 * Math::PI, max_error: max3, rms_error: rms3,
          plane_error: plane[:max_error], condition_number: condition_number, algorithm: :hyper_taubin_pratt_kasa_geometric_lm,
          iterations: opt[:iterations], optimizer_status: opt[:status],
          source_point_count: pts.length
        }
      rescue ArgumentError, TypeError
        failure(:invalid_points)
      end

      private

      def validate_points(points)
        raise ArgumentError, 'points must be an Array' unless points.is_a?(Array)
        raise ArgumentError, 'invalid point' unless points.all? { |p| MathUtil.finite_point?(p) }
        points.map { |p| p.map { |v| Float(v) } }
      end

      def failure(reason, extra = {})
        { accepted: false, reason: reason }.merge(extra)
      end
    end
  end
end
