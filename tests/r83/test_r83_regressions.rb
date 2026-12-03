# frozen_string_literal: true
require 'minitest/autorun'
require_relative '../../r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test/lib/lines_to_arcs3/hybrid_engine'
require_relative '../../r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test/lib/lines_to_arcs3/topology_review'
require_relative '../../r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test/lib/lines_to_arcs3/r83_native_topology'
require_relative '../../r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test/lib/lines_to_arcs3/junction_decisions'

class R83RegressionsTest < Minitest::Test
  ROOT = File.expand_path('../../r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test', __dir__)

  def record(points, flatness: 0.0, movement: 0.0)
    { points: points, closed: false,
      fit: { accepted: true, model_type: :line },
      vector_flatness_bound_mm: flatness,
      manual_topology_displacement_mm: movement }
  end

  def crossing_records
    [record([[-10.0, 0.0, 0.0], [0.0, 0.0, 0.0], [10.0, 0.0, 0.0]]),
     record([[0.0, -10.0, 0.0], [0.0, 0.0, 0.0], [0.0, 10.0, 0.0]])]
  end

  def t_records
    [record([[0.0, 0.0, 0.0], [0.0, 10.0, 0.0]]),
     record([[-10.0, 0.0, 0.0], [0.0, 0.0, 0.0], [10.0, 0.0, 0.0]])]
  end

  def test_25_point_edge_chain_is_valid_in_r83_hybrid_engine
    points = Array.new(25) { |i| [i * 10.0, 0.0, 0.0] }
    result = LinesToArcs3::HybridEngine.new(enable_helix: false, enable_spline: false).fit(points)
    assert result[:accepted], result.inspect
    assert_equal :line, result[:model_type]
    assert_equal 25, result[:source_point_count]
    assert_operator result[:max_error], :<=, 0.10
  end


  def test_invalid_25_point_input_reports_exact_bad_point_index_and_coordinate_type
    points = Array.new(25) { |i| [i * 10.0, 0.0, 0.0] }
    points[17] = [170.0, Float::NAN, 0.0]
    result = LinesToArcs3::HybridEngine.new(enable_helix: false, enable_spline: false).fit(points)
    assert_equal false, result[:accepted]
    assert_equal :invalid_input, result[:reason]
    assert_match(/point\[17\]/, result[:detail])
    assert_match(/Y=Float/, result[:detail])
  end


  def test_geometry_execution_type_error_is_not_misreported_as_invalid_input
    original = LinesToArcs3::CurveDeviation.method(:certify_line)
    LinesToArcs3::CurveDeviation.define_singleton_method(:certify_line) do |_points, _model|
      raise TypeError, 'injected certificate argument failure'
    end
    points = Array.new(25) { |i| [i * 10.0, 0.0, 0.0] }
    result = LinesToArcs3::HybridEngine.new(enable_helix: false, enable_spline: false).fit(points)
    assert_equal false, result[:accepted]
    assert_equal :fit_execution_error, result[:reason]
    assert_equal :geometry_fit_or_certification, result[:failure_stage]
    assert_match(/injected certificate argument failure/, result[:detail])
  ensure
    LinesToArcs3::CurveDeviation.define_singleton_method(:certify_line, original) if original
  end


  def equal_chord_arc(radius: 1000.0, sweep: Math::PI / 2.0, segments: 64, tilt: 0.0, noise: 0.0)
    u = [1.0, 0.0, 0.0]
    v = [0.0, Math.cos(tilt), Math.sin(tilt)]
    (0..segments).map do |i|
      angle = sweep * i / segments.to_f
      radial = [u[0] * Math.cos(angle) + v[0] * Math.sin(angle),
                u[1] * Math.cos(angle) + v[1] * Math.sin(angle),
                u[2] * Math.cos(angle) + v[2] * Math.sin(angle)]
      [radius * radial[0], radius * radial[1], radius * radial[2] + (i.odd? ? noise : -noise)]
    end
  end

  def test_equal_chord_fast_path_recognizes_certified_open_arc
    points = equal_chord_arc
    result = LinesToArcs3::HybridEngine.new(enable_helix: false, enable_spline: false).fit(points)
    assert result[:accepted], result.inspect
    assert_equal :arc, result[:model_type]
    assert_equal :equal_chord_bidirectional_perpendicular_bisectors, result[:algorithm]
    assert_operator result[:max_error], :<=, 0.10
    assert_equal points.length, result[:source_point_count]
  end


  def test_equal_chord_fast_path_covers_90_120_180_and_270_degree_sweeps
    [90, 120, 180, 270].each do |degrees|
      points = equal_chord_arc(radius: 1000.0, sweep: degrees * Math::PI / 180.0,
                               segments: (degrees == 270 ? 256 : 128))
      result = LinesToArcs3::EqualChordArcFit.fit(points, tolerance_mm: 0.10)
      assert result && result[:accepted], "#{degrees} degrees: #{result.inspect}"
      assert_equal :arc, result[:model_type]
      assert_operator result[:max_error], :<=, 0.10
    end
  end

  def test_equal_chord_fast_path_handles_clockwise_tilted_plane
    points = equal_chord_arc(radius: 800.0, sweep: -Math::PI * 0.75, segments: 128, tilt: 0.47)
    result = LinesToArcs3::EqualChordArcFit.fit(points, tolerance_mm: 0.10)
    assert result && result[:accepted], result.inspect
    assert_equal :arc, result[:model_type]
    assert_operator result[:max_error], :<=, 0.10
  end

  def test_equal_chord_fast_path_recognizes_closed_circle
    radius = 1200.0
    points = (0...256).map do |i|
      a = 2.0 * Math::PI * i / 256.0
      [radius * Math.cos(a), radius * Math.sin(a), 0.0]
    end
    points << points.first.dup
    result = LinesToArcs3::EqualChordArcFit.fit(points, tolerance_mm: 0.10)
    assert result && result[:accepted], result.inspect
    assert_equal :closed_circle, result[:model_type]
    assert_operator result[:max_error], :<=, 0.10
  end

  def test_equal_chord_fast_path_rejects_arc_that_exceeds_strict_error_budget
    coarse = equal_chord_arc(segments: 32)
    assert_nil LinesToArcs3::EqualChordArcFit.fit(coarse, tolerance_mm: 0.10)
  end

  def test_equal_chord_fast_path_declines_unequal_sampling_and_lines
    unequal = equal_chord_arc(segments: 32).each_with_index.map do |point, i|
      angle = (i.to_f / 32.0)**1.25 * Math::PI / 2.0
      [1000.0 * Math.cos(angle), 1000.0 * Math.sin(angle), 0.0]
    end
    line = Array.new(25) { |i| [i * 10.0, 0.0, 0.0] }
    assert_nil LinesToArcs3::EqualChordArcFit.fit(unequal, tolerance_mm: 0.10)
    assert_nil LinesToArcs3::EqualChordArcFit.fit(line, tolerance_mm: 0.10)
  end

  def test_equal_chord_fast_path_declines_noisy_case_and_hybrid_fallback_certifies
    points = equal_chord_arc(radius: 1000.0, segments: 32, tilt: 0.25, noise: 0.0005)
    fast_path = LinesToArcs3::EqualChordArcFit.fit(points, tolerance_mm: 0.10)
    assert_nil fast_path, 'ill-conditioned local center consensus must fall through to the general fitter'

    result = LinesToArcs3::HybridEngine.new(enable_helix: false, enable_spline: false).fit(points)
    assert result[:accepted], result.inspect
    assert_equal :arc, result[:model_type]
    assert_equal :multi_seed_strict_endpoint_1d, result[:algorithm]
    assert_operator result[:max_error], :<=, 0.10
    assert result[:source_fit_certificate][:certified]
  end

  def test_exact_crossing_at_two_internal_polyline_vertices_is_not_lost_or_duplicated
    result = LinesToArcs3::TopologyReview.analyze(crossing_records)
    assert_equal 1, result[:issues].length, result[:issues].inspect
    assert_equal :vertex_crossing, result[:issues].first[:type]
    assert result[:requires_explicit_review]
  end

  def test_vertex_crossing_builds_a_four_degree_native_topology_plan
    records = crossing_records
    issue = LinesToArcs3::TopologyReview.analyze(records)[:issues].first.merge(id: 'J0001')
    plan = LinesToArcs3::R83NativeTopology.prepare(records, issue)
    assert_equal :vertex_crossing, plan[:type]
    assert_equal 4, plan[:expected_degree]
    assert_equal 4, plan[:expected_edge_count]
    refute plan[:native_host_verified]
  end

  def test_endpoint_to_internal_vertex_t_junction_is_reported_once
    records = t_records
    result = LinesToArcs3::TopologyReview.analyze(records)
    assert_equal 1, result[:issues].length, result[:issues].inspect
    issue = result[:issues].first
    assert_equal :vertex_t_junction, issue[:type]
    plan = LinesToArcs3::R83NativeTopology.prepare(records, issue.merge(id: 'J0002'))
    assert_equal 3, plan[:expected_degree]
    assert_equal 3, plan[:expected_edge_count]
  end

  def test_vertex_junction_requires_an_explicit_connect_decision
    analysis = LinesToArcs3::TopologyReview.analyze(crossing_records)
    decisions = LinesToArcs3::JunctionDecisions.new(analysis)
    assert_raises(ArgumentError) { decisions.validate!(allow_native_connections: true) }
    decisions.choose!(1, :connect)
    assert_equal :connect, decisions.validate!(allow_native_connections: true).first[:choice]
  end

  def test_aligned_whole_stroke_endpoints_remain_separate_until_reviewed
    records = [record([[0.0, 0.0, 0.0], [10.0, 0.0, 0.0]]),
               record([[10.0, 0.0, 0.0], [10.0, 10.0, 0.0]])]
    result = LinesToArcs3::TopologyReview.analyze(records)
    assert_equal 1, result[:issues].length
    assert_equal :aligned_endpoints_not_welded, result[:issues].first[:type]
  end

  def test_multiple_approved_junctions_on_one_source_stroke_build_one_graph
    records = [record([[-10.0, 0.0, 0.0], [10.0, 0.0, 0.0]]),
               record([[-5.0, -10.0, 0.0], [-5.0, 10.0, 0.0]]),
               record([[5.0, -10.0, 0.0], [5.0, 10.0, 0.0]])]
    issues = [
      { id: 'J1001', type: :crossing, stroke_a: 0, stroke_b: 1, segment_a: 0, segment_b: 0 },
      { id: 'J1002', type: :crossing, stroke_a: 0, stroke_b: 2, segment_a: 0, segment_b: 0 }
    ]
    plan = LinesToArcs3::R83NativeTopology.prepare_batch(records, issues)
    assert_equal 'lta-r83-native-topology-batch-v1', plan[:schema]
    assert_equal [0, 1, 2], plan[:connected_source_indices]
    assert_equal 2, plan[:junctions].length
    assert_equal [4, 4], plan[:junctions].map { |junction| junction[:expected_degree] }
    assert_equal 7, plan[:expected_edge_count]
    assert_equal 3, plan[:edges].count { |edge| edge[:stroke] == 0 }
  end

  def test_batch_graph_refuses_coincident_independent_junctions
    records = [record([[-10.0, 0.0, 0.0], [10.0, 0.0, 0.0]]),
               record([[0.0, -10.0, 0.0], [0.0, 10.0, 0.0]]),
               record([[0.0, -20.0, 0.0], [0.0, 20.0, 0.0]])]
    issues = [
      { id: 'J2001', type: :crossing, stroke_a: 0, stroke_b: 1, segment_a: 0, segment_b: 0 },
      { id: 'J2002', type: :crossing, stroke_a: 0, stroke_b: 2, segment_a: 0, segment_b: 0 }
    ]
    error = assert_raises(ArgumentError) do
      LinesToArcs3::R83NativeTopology.prepare_batch(records, issues)
    end
    assert_match(/coincide/, error.message)
  end

  def test_batch_graph_refuses_unreviewed_contact_between_included_strokes
    records = [record([[-10.0, 0.0, 0.0], [10.0, 0.0, 0.0]]),
               record([[-5.0, -10.0, 0.0], [-5.0, 10.0, 0.0]]),
               record([[-10.0, 5.0, 0.0], [10.0, -5.0, 0.0]])]
    issues = [
      { id: 'J4001', type: :crossing, stroke_a: 0, stroke_b: 1, segment_a: 0, segment_b: 0 },
      { id: 'J4002', type: :crossing, stroke_a: 0, stroke_b: 2, segment_a: 0, segment_b: 0 }
    ]
    unreviewed = [
      { id: 'J4003', type: :crossing, stroke_a: 1, stroke_b: 2,
        segment_a: 0, segment_b: 0 }
    ]
    error = assert_raises(ArgumentError) do
      LinesToArcs3::R83NativeTopology.prepare_batch(records, issues, other_issues: unreviewed)
    end
    assert_match(/unreviewed contact J4003/, error.message)
  end

  def test_batch_graph_honors_explicit_keep_separate_contact_between_included_strokes
    records = [record([[-10.0, 0.0, 0.0], [10.0, 0.0, 0.0]]),
               record([[-5.0, -10.0, 0.0], [-5.0, 10.0, 0.0]]),
               record([[-10.0, 5.0, 0.0], [10.0, -5.0, 0.0]])]
    issues = [
      { id: 'J4001', type: :crossing, stroke_a: 0, stroke_b: 1, segment_a: 0, segment_b: 0 },
      { id: 'J4002', type: :crossing, stroke_a: 0, stroke_b: 2, segment_a: 0, segment_b: 0 }
    ]
    reviewed_separate = [
      { id: 'J4003', type: :crossing, stroke_a: 1, stroke_b: 2,
        segment_a: 0, segment_b: 0, decision: :keep_separate }
    ]
    plan = LinesToArcs3::R83NativeTopology.prepare_batch(records, issues, other_issues: reviewed_separate)
    assert_equal ['J4001', 'J4002'], plan[:issue_ids]
    assert_equal [0, 1, 2], plan[:connected_source_indices]
  end

  def test_batch_graph_refuses_two_contacts_between_same_stroke_pair
    records = [record([[-10.0, 0.0, 0.0], [10.0, 0.0, 0.0]]),
               record([[-5.0, -10.0, 0.0], [-5.0, 10.0, 0.0]])]
    issues = [
      { id: 'J3001', type: :crossing, stroke_a: 0, stroke_b: 1, segment_a: 0, segment_b: 0 },
      { id: 'J3002', type: :crossing, stroke_a: 0, stroke_b: 1, segment_a: 0, segment_b: 0 }
    ]
    assert_raises(ArgumentError) do
      LinesToArcs3::R83NativeTopology.prepare_batch(records, issues)
    end
  end

  def test_native_vertex_plan_refuses_total_source_error_over_budget
    records = crossing_records
    records[0][:vector_flatness_bound_mm] = 0.08
    records[0][:manual_topology_displacement_mm] = 0.03
    issue = LinesToArcs3::TopologyReview.analyze(crossing_records)[:issues].first.merge(id: 'J0003')
    assert_raises(ArgumentError) { LinesToArcs3::R83NativeTopology.prepare(records, issue) }
  end

  def test_every_emitted_reason_has_a_chinese_label
    files = Dir.glob(File.join(ROOT, '**', '*.rb'))
    source = files.map { |path| File.read(path, encoding: 'UTF-8') }.join("\n")
    labels_source = File.read(File.join(ROOT, 'integration/chinese.rb'), encoding: 'UTF-8')
    label_block = labels_source.split('LABELS = {', 2).last.split('}.freeze', 2).first
    labels = label_block.scan(/\b([a-z][a-z0-9_]+):/).flatten.uniq
    reasons = source.scan(/(?:failure\(|reason:\s*):([a-z][a-z0-9_]+)/).flatten.uniq
    assert_empty(reasons - labels, "Missing Chinese labels: #{(reasons - labels).join(', ')}")
  end

  def test_all_toolbar_icon_assets_referenced_by_r83_loader_exist
    loader = File.read(File.join(ROOT, 'loader.rb'), encoding: 'UTF-8')
    names = loader.scan(/'([a-z_]+)', LinesToArcs3::/).flatten
    refute_empty names
    names.each do |name|
      [24, 32].each do |size|
        path = File.join(ROOT, 'assets', "#{name}_#{size}.png")
        assert File.file?(path), "missing R83 toolbar icon: #{path}"
        assert_operator File.size(path), :>, 100
      end
    end
  end

  def test_extension_and_internal_version_are_consistent_beta12_r8
    entry = File.read(File.join(ROOT, '..', 'lines_to_arcs_3_r83_nativejunction_test.rb'), encoding: 'UTF-8')
    library = File.read(File.join(ROOT, 'lib/lines_to_arcs3.rb'), encoding: 'UTF-8')
    entry_version = entry[/extension\.version\s*=\s*'([^']+)'/, 1]
    library_version = library[/VERSION\s*=\s*'([^']+)'/, 1]
    assert_equal '3.0.0-beta.12-r8-test.9', entry_version
    assert_equal entry_version, library_version
  end
  def test_diagnose_selection_caches_collected_chains_before_all_consumers
    source = File.read(File.join(ROOT, 'integration/sketchup_tool.rb'), encoding: 'UTF-8')
    method_body = source.split('def diagnose_selection', 2).last.split('def preview_selection', 2).first
    assert_includes method_body, 'collected = SketchUpCollector.collect_selection(selected, model: model)'
    assert_equal 1, method_body.scan('SketchUpCollector.collect_selection').length
    assert_includes method_body, 'collected.each do |entry|'
    assert_includes method_body, 'collected.each_with_index do |entry, index|'
  end

  def test_host_acceptance_contains_real_post_creation_rollback_fault_injection
    host = File.read(File.join(__dir__, 'R83_HOST_ACCEPTANCE_SKETCHUP_2026.rb'), encoding: 'UTF-8')
    assert_includes host, 'LTA_R83_INJECTED_CREATE_FAILURE_AFTER_OUTPUT'
    assert_includes host, 'SketchUpBuilder.replace_transactionally(model, entities, edges, fit)'
    assert_includes host, 'GeometryIntegrity.check_edge_snapshots!(before, after, label:'
    assert_includes host, 'successful replacement did not preserve source attributes'
    builder = File.read(File.join(ROOT, 'integration/sketchup_builder.rb'), encoding: 'UTF-8')
    transaction = builder.split('def replace_transactionally', 2).last.split('def capture_edit_context', 2).first
    assert_includes transaction, 'rescue StandardError'
    assert_includes transaction, 'model.abort_operation'
  end

  def test_build_identity_is_embedded_inside_the_installable_extension_folder
    script = File.read(File.join(ROOT, '..', '..', 'scripts', 'build_r83_test_rbz.py'), encoding: 'UTF-8')
    assert_includes script, 'IDENTITY_MEMBER = "lines_to_arcs_3_r83_nativejunction_test/BUILD-IDENTITY.json"'
    assert_includes script, 'z.writestr(IDENTITY_MEMBER, identity_bytes)'
    assert_includes script, 'json.loads(z.read(IDENTITY_MEMBER))'
    assert_includes script, '(DIST / IDENTITY_NAME).write_bytes(identity_bytes)'
  end

end
