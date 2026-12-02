# frozen_string_literal: true
# Run in SketchUp 2026 Ruby Console:
# load 'C:/path/to/R83_HOST_ACCEPTANCE_SKETCHUP_2026.rb'
require 'sketchup.rb'
require 'json'

module LTA_R83_HostAcceptance
  extend self

  def assert!(condition, message)
    raise "R83 HOST ACCEPTANCE FAILED: #{message}" unless condition
  end

  def extension_root
    plugins = Sketchup.find_support_file('Plugins')
    path = File.join(plugins, 'lines_to_arcs_3_r83_nativejunction_test')
    assert!(File.directory?(path), "R83 extension folder not found: #{path}")
    path
  end

  def load_runtime!
    root = extension_root
    $LOAD_PATH.unshift(File.join(root, 'lib')) unless $LOAD_PATH.include?(File.join(root, 'lib'))
    require File.join(root, 'lib', 'lines_to_arcs3')
    require File.join(root, 'integration', 'sketchup_collector')
    require File.join(root, 'lib', 'lines_to_arcs3', 'topology_review')
    require File.join(root, 'lib', 'lines_to_arcs3', 'junction_decisions')
    require File.join(root, 'lib', 'lines_to_arcs3', 'r83_native_topology')
    root
  end

  def record(points)
    { points: points, closed: false,
      fit: { accepted: true, model_type: :line },
      vector_flatness_bound_mm: 0.0,
      manual_topology_displacement_mm: 0.0 }
  end

  def test_native_junction(records, expected_type, expected_degree, issue_id)
    analysis = LinesToArcs3::TopologyReview.analyze(records)
    assert!(analysis[:complete], "#{issue_id}: topology analysis incomplete")
    assert!(analysis[:issues].length == 1, "#{issue_id}: duplicate/missing issue records #{analysis[:issues].inspect}")
    issue = analysis[:issues].first
    assert!(issue[:type] == expected_type, "#{issue_id}: expected #{expected_type}, got #{issue[:type]}")
    decisions = LinesToArcs3::JunctionDecisions.new(analysis)
    begin
      decisions.validate!(allow_native_connections: true)
      raise "R83 HOST ACCEPTANCE FAILED: #{issue_id} connected without a human decision"
    rescue ArgumentError
      # Expected: a connection must be explicitly approved.
    end
    decisions.choose!(1, :connect)
    decisions.validate!(allow_native_connections: true)
    plan = LinesToArcs3::R83NativeTopology.prepare(records, issue.merge(id: issue_id))
    assert!(plan[:expected_degree] == expected_degree, "#{issue_id}: wrong planned degree")
    group, evidence = LinesToArcs3::R83NativeTopology.write!(Sketchup.active_model.active_entities, plan)
    assert!(group && group.valid?, "#{issue_id}: temporary output group invalid")
    assert!(evidence[:shared_native_vertex] == true, "#{issue_id}: no shared native Vertex readback")
    assert!(evidence[:shared_vertex_degree] == expected_degree, "#{issue_id}: wrong native Vertex degree")
    {issue: expected_type, degree: expected_degree, edge_count: evidence[:edge_count],
     shared_native_vertex: evidence[:shared_native_vertex]}
  end

  def run!
    version = Sketchup.version.to_s
    assert!(version.start_with?('26'), "expected SketchUp 2026, detected #{version}")
    root = load_runtime!
    assert!(LinesToArcs3::VERSION == '3.0.0-beta.12-r8-test.7',
            "wrong internal extension version: #{LinesToArcs3::VERSION}")
    model = Sketchup.active_model
    assert!(model && model.valid?, 'no active model')
    assert!((model.active_path || []).empty?, 'please run at model root, not inside a Group/Component edit context')
    entities = model.active_entities
    before_count = entities.length
    results = {}
    model.start_operation('R83 temporary host acceptance', true)
    begin
      # Real SketchUp Edge -> Collector -> world-mm arrays -> HybridEngine, 25 samples.
      edges = (0...24).map do |i|
        a = Geom::Point3d.new((i * 10.0).mm, 0, 0)
        b = Geom::Point3d.new(((i + 1) * 10.0).mm, 0, 0)
        edge = entities.add_line(a, b)
        assert!(edge && edge.valid?, "could not create sample edge #{i}")
        edge
      end
      chains = LinesToArcs3::SketchUpCollector.collect_selection(edges, model: model)
      chain = chains.find { |item| item[:accepted] }
      assert!(chain, "25-edge collector rejected: #{chains.map { |x| x[:reason] }.inspect}")
      assert!(chain[:points].length == 25, "expected 25 world-mm points, got #{chain[:points].length}")
      assert!(chain[:points].all? { |p| LinesToArcs3::SpatialMath.finite_point?(p) },
              'collector emitted non-finite or malformed coordinates')
      fit = LinesToArcs3::HybridEngine.new(enable_helix: false, enable_spline: false).fit(chain[:points])
      assert!(fit[:accepted] && fit[:model_type] == :line, "25-point Hybrid fit failed: #{fit.inspect}")
      assert!(fit[:max_error] <= 0.10, "25-point line exceeded 0.10 mm: #{fit[:max_error]}")
      results[:edge_chain_25] = {points: chain[:points].length, fit: fit[:model_type], max_error_mm: fit[:max_error]}

      crossing = [
        record([[-10.0, 0.0, 0.0], [0.0, 0.0, 0.0], [10.0, 0.0, 0.0]]),
        record([[0.0, -10.0, 0.0], [0.0, 0.0, 0.0], [0.0, 10.0, 0.0]])
      ]
      results[:internal_vertex_crossing] = test_native_junction(crossing, :vertex_crossing, 4, 'R83-HOST-X')

      t_junction = [
        record([[0.0, 0.0, 0.0], [0.0, 10.0, 0.0]]),
        record([[-10.0, 0.0, 0.0], [0.0, 0.0, 0.0], [10.0, 0.0, 0.0]])
      ]
      results[:endpoint_to_internal_vertex_t] = test_native_junction(t_junction, :vertex_t_junction, 3, 'R83-HOST-T')

      endpoints = [
        record([[0.0, 0.0, 0.0], [10.0, 0.0, 0.0]]),
        record([[10.0, 0.0, 0.0], [10.0, 10.0, 0.0]])
      ]
      end_analysis = LinesToArcs3::TopologyReview.analyze(endpoints)
      assert!(end_analysis[:issues].length == 1 &&
              end_analysis[:issues].first[:type] == :aligned_endpoints_not_welded,
              "whole-stroke endpoint contact was not kept for explicit review")
      results[:whole_stroke_endpoints] = 'kept separate pending explicit review'
    ensure
      model.abort_operation
    end
    assert!(entities.length == before_count, 'temporary acceptance operation left entities in the model')
    report = {
      schema: 'lta-r83-sketchup-2026-host-acceptance-v1',
      sketchup_version: version,
      extension_version: LinesToArcs3::VERSION,
      source_root: root,
      result: 'PASS',
      cases: results,
      model_entities_restored: true,
      note: 'Temporary operation aborted after readback; this script does not certify save/reopen or user-driven Undo/Redo.'
    }
    puts("R83_HOST_ACCEPTANCE_RESULT=#{JSON.generate(report)}")
    UI.messagebox("R83 实机检查通过：25 点输入、内部顶点交叉、T 形连接、原生 Vertex 回读。\n临时测试几何已回滚。")
    report
  rescue StandardError => e
    puts("R83_HOST_ACCEPTANCE_FAILURE=#{e.class}: #{e.message}")
    puts(e.backtrace.join("\n")) if e.backtrace
    UI.messagebox("R83 实机检查未通过：#{e.message}\n请保留 Ruby Console 完整日志。")
    raise
  end
end

LTA_R83_HostAcceptance.run!
