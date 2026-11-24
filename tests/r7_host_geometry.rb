# frozen_string_literal: true
# Lines To Arcs 3.0.0-beta.11 R7 — strict read-only host geometry oracle.
# NO SketchUp installation is inferred from running this module in a Ruby Mock.
require 'json'
module LinesToArcs3
  module R7HostGeometry
    module_function

    EXPECTED_CENTER_MM = [100.0, 100.0, 0.0].freeze
    EXPECTED_RADIUS_MM = 30.0
    EXPECTED_NORMAL = [0.0, 0.0, 1.0].freeze
    TOLERANCE_MM = 0.10
    EXPECTED_SCALE = 200.0 / 566.92913386
    EXPECTED_LINE_MM = [
      [40.0 * EXPECTED_SCALE, (566.92913386 - 400.0) * EXPECTED_SCALE, 0.0],
      [250.0 * EXPECTED_SCALE, (566.92913386 - 400.0) * EXPECTED_SCALE, 0.0]
    ].freeze
    DICT = 'LinesToArcs3 VectorImport'

    def assert!(truth, message)
      raise "R7 HOST FAIL: #{message}" unless truth
    end

    def mm_point(point)
      [point.x.to_f * 25.4, point.y.to_f * 25.4, point.z.to_f * 25.4]
    end

    def distance(a, b)
      Math.sqrt(a.zip(b).sum { |x, y| (x.to_f - y.to_f)**2 })
    end

    def close!(actual, expected, message, eps = TOLERANCE_MM)
      assert!(actual.is_a?(Numeric) && actual.finite?, message + ' is non-finite')
      assert!((actual - expected).abs <= eps, message + ": expected #{expected}, got #{actual}")
    end

    def check_root!(model)
      assert!(model && model.valid?, 'no valid SketchUp model')
      assert!(model.active_entities.equal?(model.entities), 'must return to model root')
      assert!((model.active_path || []).empty?, 'active edit context not root')
      all = model.entities.to_a
      assert!(all.length == 1, "exactly one root output Group required; got #{all.length} entities")
      assert!(all.first.is_a?(Sketchup::Group), 'root output must be a Sketchup::Group')
      all.first
    end

    def verify!(model)
      root = check_root!(model)
      assert!(root.get_attribute(DICT, 'page') == 1, 'wrong page number')
      assert!(root.get_attribute(DICT, 'source_filename') == 'vector_known_circle.pdf', 'wrong source PDF')
      assert!(root.get_attribute(DICT, 'physical_total_error_certified') == false,
              'must not assert source physical certification')
      cal_text = root.get_attribute(DICT, 'calibration_json')
      assert!(cal_text.is_a?(String), 'missing scale calibration JSON')
      cal = JSON.parse(cal_text)
      assert!(cal['physically_calibrated'] == true, 'sample must explicitly use page-width physical reference')
      close!(cal.fetch('mm_per_pt'), EXPECTED_SCALE, 'mm/page-unit factor', 1.0e-8)

      strokes = root.entities.to_a
      assert!(strokes.length == 2 && strokes.all? { |s| s.is_a?(Sketchup::Group) },
              'expected exactly TWO child stroke groups without loose geometry')
      by_type = strokes.group_by { |s| s.get_attribute(DICT, 'model_type') }
      assert!(by_type.keys.sort == %w[closed_circle line], 'expected closed_circle AND line classifications')
      circle_stroke = by_type['closed_circle'].first
      line_stroke = by_type['line'].first
      arc_entities = circle_stroke.entities.to_a
      line_entities = line_stroke.entities.to_a
      assert!(arc_entities.length >= 8, 'circle must have at least eight edges')
      assert!(arc_entities.all? { |e| e.is_a?(Sketchup::Edge) && e.valid? },
              'circle must contain only valid Sketchup::Edge entities')
      arc_curves = arc_entities.map(&:curve).compact.uniq
      assert!(arc_curves.length == 1, "expected ONE native ArcCurve, got #{arc_curves.length}")
      curve = arc_curves.first
      assert!(curve.is_a?(Sketchup::ArcCurve), 'a plain Curve or Edge chain is NOT ArcCurve')
      assert!(curve.circular? == true, 'native ArcCurve must be a full circle, not an open arc')
      assert!(curve.edges.size == arc_entities.length, 'native ArcCurve edges do not match stroke members')
      assert!(arc_entities.all? { |e| e.curve.equal?(curve) }, 'circle contains an Edge not owned by native ArcCurve')
      assert!(curve.edges.all? { |e| arc_entities.include?(e) }, 'native ArcCurve owns an Edge outside its group')
      close!(curve.radius.to_f * 25.4, EXPECTED_RADIUS_MM, 'circle radius')
      actual_center = mm_point(curve.center)
      assert!(distance(actual_center, EXPECTED_CENTER_MM) <= TOLERANCE_MM,
              'circle center differs from expected 100,100,0 mm')
      normal = curve.normal
      n = [normal.x.to_f, normal.y.to_f, normal.z.to_f]
      length = Math.sqrt(n.sum { |v| v**2 })
      assert!(length.finite? && length > 0, 'invalid native circle normal')
      expected_normal = n.map { |v| v / length }
      assert!(distance(expected_normal, EXPECTED_NORMAL) <= 1.0e-4,
              'native circle plane normal is not +Z')
      vertices = arc_entities.flat_map { |e| [e.start.position, e.end.position] }
      assert!(vertices.all? { |p| (distance(mm_point(p), EXPECTED_CENTER_MM) - EXPECTED_RADIUS_MM).abs <= TOLERANCE_MM },
              'circle vertex deviates from expected geometric radius')

      assert!(line_entities.length == 1 && line_entities.first.is_a?(Sketchup::Edge),
              'straight sample must be exactly one native Edge')
      line_edge = line_entities.first
      assert!(line_edge.valid?, 'straight line Edge invalid')
      assert!(!line_edge.curve.is_a?(Sketchup::ArcCurve), 'straight line cannot be native ArcCurve')
      endpoints = [mm_point(line_edge.start.position), mm_point(line_edge.end.position)]
      forward = endpoints.each_with_index.all? { |p, i| distance(p, EXPECTED_LINE_MM[i]) <= TOLERANCE_MM }
      reverse = endpoints.each_with_index.all? { |p, i| distance(p, EXPECTED_LINE_MM[1 - i]) <= TOLERANCE_MM }
      assert!(forward || reverse, 'straight line endpoint coordinates wrong')

      signature = {
        'native_arc_count' => arc_curves.length,
        'native_circle_radius_mm' => (curve.radius.to_f * 25.4).round(7),
        'native_circle_center_mm' => actual_center.map { |v| v.round(7) },
        'native_circle_normal' => expected_normal.map { |v| v.round(7) },
        'native_circle_edge_count' => arc_entities.length,
        'circle_vertices_mm' => vertices.map { |p| mm_point(p).map { |v| v.round(7) } }.uniq.sort,
        'line_endpoints_mm' => endpoints.map { |p| p.map { |v| v.round(7) } }.sort,
        'source_sha256_metadata' => root.get_attribute(DICT, 'source_sha256'),
        'calibration_json' => JSON.generate(cal)
      }
      assert!(signature['native_arc_count'] == 1, 'zero arc false-positive is forbidden')
      signature
    end
  end
end
