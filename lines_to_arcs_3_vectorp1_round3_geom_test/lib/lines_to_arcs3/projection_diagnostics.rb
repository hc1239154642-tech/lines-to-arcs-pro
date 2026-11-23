# frozen_string_literal: true
require_relative 'spatial_math'

module LinesToArcs3
  # Geometry-only diagnostics. No historical 3D circle can be recovered from
  # flattened XY vertices without trustworthy source/projector metadata.
  module ProjectionDiagnostics
    module_function

    def analyze(points, fitted: nil)
      if fitted && fitted[:accepted] && [:arc, :closed_circle].include?(fitted[:model_type])
        n = SpatialMath.normalize(fitted[:normal])
        if n
          cosine = SpatialMath.clamp(n[2].abs, 0.0, 1.0)
          angle = Math.acos(cosine) * 180.0 / Math::PI
          return {
            kind: :measured_3d_circle_plane, certainty: :geometric,
            plane_tilt_deg: angle,
            orthographic_xy_minor_to_major_ratio: cosine,
            actual_3d_radius_mm: fitted[:radius],
            note: 'XY orthographic projection changes apparent radius unless this plane is horizontal'
          } if angle > 1.0e-5
        end
      end
      flattened_ellipse_warning(points)
    rescue StandardError
      nil # advisory only; never affect fitting or change a source entity
    end

    def flattened_ellipse_warning(points)
      return nil unless points.is_a?(Array) && points.length >= 17
      return nil unless points.all? { |p| SpatialMath.finite_point?(p) }
      spans = 3.times.map do |axis|
        lo, hi = points.map { |pt| pt[axis] }.minmax
        hi - lo
      end
      # Use LOCAL span, not absolute WCS coordinates: a 1e9 mm offset must
      # not turn an open 1 mm gap into an apparently closed ellipse.
      scale = [1.0, spans.max].max
      return nil unless SpatialMath.distance(points.first, points.last) <= 1.0e-8 * scale
      return nil unless points.map { |p| p[2] }.minmax.then { |lo, hi| hi - lo <= 1.0e-9 * scale }
      ring = points[0...-1]
      resampled = equal_arclength_xy_samples(ring, 256)
      return nil unless resampled
      mx = resampled.sum { |p| p[0] } / resampled.length.to_f
      my = resampled.sum { |p| p[1] } / resampled.length.to_f
      xx = resampled.sum { |p| (p[0] - mx)**2 } / resampled.length.to_f
      yy = resampled.sum { |p| (p[1] - my)**2 } / resampled.length.to_f
      xy = resampled.sum { |p| (p[0] - mx) * (p[1] - my) } / resampled.length.to_f
      half_angle = 0.5 * Math.atan2(2.0 * xy, xx - yy)
      c, s = Math.cos(half_angle), Math.sin(half_angle)
      aligned = resampled.map do |p|
        dx, dy = p[0] - mx, p[1] - my
        [c*dx + s*dy, -s*dx + c*dy]
      end
      lows = [aligned.map(&:first).min, aligned.map(&:last).min]
      highs = [aligned.map(&:first).max, aligned.map(&:last).max]
      axes = 2.times.map { |i| (highs[i] - lows[i]) / 2.0 }
      return nil if axes.min <= 1.0e-9
      ratio = axes.min / axes.max
      return nil unless ratio >= 0.15 && ratio <= 0.90
      mid = 2.times.map { |i| (highs[i] + lows[i]) / 2.0 }
      rms = Math.sqrt(aligned.sum do |p|
        e = ((p[0] - mid[0]) / axes[0])**2 + ((p[1] - mid[1]) / axes[1])**2 - 1.0
        e * e
      end / aligned.length.to_f)
      return nil unless rms <= 0.02
      {
        kind: :possible_flattened_ellipse, certainty: :ambiguous,
        xy_axis_ratio: ratio, normalized_ellipse_rms: rms,
        note: 'Closed XY contour resembles an ellipse; its prior 3D shape and original radius are not recoverable from XY alone. Never label it as a recovered circle.'
      }
    end

    def equal_arclength_xy_samples(points, sample_count)
      return nil if points.length < 16
      edges = points.each_with_index.map do |a, i|
        b = points[(i + 1) % points.length]
        Math.hypot(a[0] - b[0], a[1] - b[1])
      end
      return nil if edges.any? { |x| x <= 1.0e-12 }
      total = edges.sum
      return nil if total <= 0.0
      cumulative = [0.0]
      edges.each { |e| cumulative << cumulative[-1] + e }
      index = 0
      (0...sample_count).map do |k|
        target = total * k / sample_count.to_f
        index += 1 while index < edges.length - 1 && cumulative[index + 1] < target
        t = (target - cumulative[index]) / edges[index]
        a, b = points[index], points[(index + 1) % points.length]
        [a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1])]
      end
    end
  end
end
