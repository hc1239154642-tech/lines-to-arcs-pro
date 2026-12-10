# frozen_string_literal: true
require 'minitest/autorun'
require 'json'
require 'timeout'
require 'sketchup.rb'
require 'lines_to_arcs3/hybrid_engine'
require_relative '../../r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test/integration/sketchup_collector'
class R83CollectorMockTest < Minitest::Test
  def test_24_edges_yield_25_valid_points_and_hybrid_fit
    model=Sketchup::Model.new
    vertices=(0..24).map { |i| Sketchup::Vertex.new(Sketchup::Point.new(i*10.0,0.0,0.0)) }
    edges=24.times.map { |i| model.entities.add(Sketchup::Edge.new(vertices[i],vertices[i+1],model)) }
    chains=LinesToArcs3::SketchUpCollector.collect_selection(edges,model:model)
    assert_equal 1,chains.length
    chain=chains.first
    assert chain[:accepted],chain.inspect
    assert_equal 25,chain[:points].length
    assert chain[:points].all? { |p| LinesToArcs3::SpatialMath.finite_point?(p) }
    probe=LinesToArcs3::SketchUpCollector.point_diagnostics(chain[:points])
    assert probe[:valid],probe.inspect
    assert_equal 25,probe[:point_count]
    fit=LinesToArcs3::HybridEngine.new(enable_helix:false,enable_spline:false).fit(chain[:points])
    assert fit[:accepted],fit.inspect
    assert_equal :line,fit[:model_type]
  end

  def closed_loop(points, model)
    vertices = points.map { |x, y, z| Sketchup::Vertex.new(Sketchup::Point.new(x, y, z)) }
    edges = vertices.each_with_index.map do |vertex, index|
      model.entities.add(Sketchup::Edge.new(vertex, vertices[(index + 1) % vertices.length], model))
    end
    [edges, vertices]
  end

  def rectangle_points(subdivisions: 4, width: 1000.0, height: 600.0)
    corners = [[0.0,0.0,0.0],[width,0.0,0.0],[width,height,0.0],[0.0,height,0.0]]
    corners.each_with_index.flat_map do |a, index|
      b = corners[(index + 1) % corners.length]
      (0...subdivisions).map do |step|
        t = step.to_f / subdivisions
        3.times.map { |axis| a[axis] + (b[axis] - a[axis]) * t }
      end
    end
  end

  def test_closed_rectangle_is_collected_as_one_closed_chain_and_hybrid_fits
    model = Sketchup::Model.new
    edges, = closed_loop(rectangle_points, model)
    chain = LinesToArcs3::SketchUpCollector.collect_selection(edges, model: model).first
    assert chain[:accepted], chain.inspect
    assert_equal :closed, chain[:topology]
    assert_equal edges.length, chain[:source_edges].length
    assert_equal chain[:points].first, chain[:points].last
    fit = LinesToArcs3::HybridEngine.new(enable_helix: false, enable_spline: false,
      max_composite_candidates: 6).fit(chain[:points])
    assert fit[:accepted], fit.inspect
    assert_equal :composite, fit[:model_type]
    assert_equal :sharp_cornered_closed_outline, fit[:preflight]
    assert_equal :forced_polygonal_corner_partition, fit[:algorithm]
    assert_operator fit[:max_error], :<=, 0.10
  end

  def test_minimal_four_edge_rectangle_fits_four_endpoint_locked_lines
    model = Sketchup::Model.new
    edges, = closed_loop(rectangle_points(subdivisions: 1), model)
    chain = LinesToArcs3::SketchUpCollector.collect_selection(edges, model: model).first
    assert chain[:accepted], chain.inspect
    assert_equal :closed, chain[:topology]
    assert_equal 4, chain[:source_edges].length
    assert_equal 5, chain[:points].length
    fit = LinesToArcs3::HybridEngine.new(enable_helix: false, enable_spline: false,
      max_composite_candidates: 6).fit(chain[:points])
    assert fit[:accepted], fit.inspect
    assert_equal :composite, fit[:model_type]
    assert_equal :sharp_cornered_closed_outline, fit[:preflight]
    assert_equal :forced_polygonal_corner_partition, fit[:algorithm]
    assert_equal 4, fit[:segments].length
    assert fit[:segments].all? { |segment| segment[:model_type] == :line && segment[:endpoint_locked] }
    assert_operator fit[:max_error], :<=, 0.10
  end

  def test_minimal_four_edge_face_boundary_rectangle_is_copy_only_and_fits
    model = Sketchup::Model.new
    edges, = closed_loop(rectangle_points(subdivisions: 1), model)
    face = Sketchup::Face.new
    edges.each { |edge| edge.faces << face }
    chain = LinesToArcs3::SketchUpCollector.collect_selection(edges, model: model).first
    assert chain[:accepted], chain.inspect
    assert chain[:copy_only], chain.inspect
    assert_includes chain[:copy_only_reasons], :face_boundary_protected
    fit = LinesToArcs3::HybridEngine.new(enable_helix: false, enable_spline: false,
      max_composite_candidates: 6).fit(chain[:points])
    assert fit[:accepted], fit.inspect
    assert_equal :composite, fit[:model_type]
    assert_equal 4, fit[:segments].length
    assert fit[:segments].all? { |segment| segment[:model_type] == :line }
    assert chain[:source_edges].all?(&:valid?)
    assert chain[:source_edges].all? { |edge| edge.faces.include?(face) }
  end

  def circle_points(radius:, segments:)
    (0...segments).map do |index|
      angle = 2.0 * Math::PI * index / segments
      [radius * Math.cos(angle), radius * Math.sin(angle), 0.0]
    end
  end

  def test_closed_circle_128_edge_loop_is_collected
    model, edges, chain = Timeout.timeout(5) do
      fixture_model = Sketchup::Model.new
      points = circle_points(radius: 300.0, segments: 128)
      fixture_edges, = closed_loop(points, fixture_model)
      collected = LinesToArcs3::SketchUpCollector.collect_selection(fixture_edges, model: fixture_model).first
      [fixture_model, fixture_edges, collected]
    end
    assert chain[:accepted], chain.inspect
    assert_equal :closed, chain[:topology]
    assert_equal 128, chain[:source_edges].length
    assert_equal 129, chain[:points].length
  end

  def test_equal_chord_fit_accepts_128_point_closed_circle
    points = circle_points(radius: 300.0, segments: 128)
    fit = LinesToArcs3::EqualChordArcFit.fit(points + [points.first], tolerance_mm: 0.10)
    assert fit && fit[:accepted], fit.inspect
    assert_equal :closed_circle, fit[:model_type]
    assert_operator fit[:max_error], :<=, 0.10
  end

  def test_face_boundary_96_edge_circle_is_classified_copy_only
    model, edges, face, chain = Timeout.timeout(5) do
      fixture_model = Sketchup::Model.new
      points = circle_points(radius: 150.0, segments: 96)
      fixture_edges, = closed_loop(points, fixture_model)
      fixture_face = Sketchup::Face.new
      fixture_edges.each { |edge| edge.faces << fixture_face }
      collected = LinesToArcs3::SketchUpCollector.collect_selection(fixture_edges, model: fixture_model).first
      [fixture_model, fixture_edges, fixture_face, collected]
    end
    assert chain[:accepted], chain.inspect
    assert chain[:copy_only], chain.inspect
    assert_includes chain[:copy_only_reasons], :face_boundary_protected
    assert_equal 96, chain[:source_edges].length
    assert edges.all?(&:valid?)
    assert edges.all? { |edge| edge.faces.include?(face) }
  end

  def test_face_boundary_96_point_circle_fit_is_certified
    points = circle_points(radius: 150.0, segments: 96)
    fit = LinesToArcs3::EqualChordArcFit.fit(points + [points.first], tolerance_mm: 0.10)
    assert fit && fit[:accepted], fit.inspect
    assert_equal :closed_circle, fit[:model_type]
    assert_operator fit[:max_error], :<=, 0.10
  end

  def test_closed_loop_with_selected_branch_spur_recovers_only_cycle_as_copy
    model = Sketchup::Model.new
    edges, vertices = closed_loop(rectangle_points, model)
    spur_end = Sketchup::Vertex.new(Sketchup::Point.new(-100.0, 0.0, 0.0))
    spur = model.entities.add(Sketchup::Edge.new(vertices.first, spur_end, model))
    chains = LinesToArcs3::SketchUpCollector.collect_selection(edges + [spur], model: model)
    cycle = chains.find { |entry| entry[:accepted] }
    branch = chains.find { |entry| !entry[:accepted] }
    assert cycle, chains.inspect
    assert_equal :closed, cycle[:topology]
    assert cycle[:copy_only], cycle.inspect
    assert_equal edges.length, cycle[:source_edges].length
    assert branch, chains.inspect
    assert_equal :branch_topology, branch[:reason]
    assert_equal [spur], branch[:source_edges]
    assert_match(/度数=3/, branch[:diagnostic_detail])
    assert_match(/顶点#/, branch[:diagnostic_detail])
  end

  def test_real_t_branch_is_rejected_with_vertex_and_edge_diagnostics
    model = Sketchup::Model.new
    center = Sketchup::Vertex.new(Sketchup::Point.new(0.0, 0.0, 0.0))
    leaves = [[10.0,0.0,0.0],[-10.0,0.0,0.0],[0.0,10.0,0.0]].map do |coords|
      Sketchup::Vertex.new(Sketchup::Point.new(*coords))
    end
    edges = leaves.map { |leaf| model.entities.add(Sketchup::Edge.new(center, leaf, model)) }
    chain = LinesToArcs3::SketchUpCollector.collect_selection(edges, model: model).first
    refute chain[:accepted]
    assert_equal :branch_topology, chain[:reason]
    assert_match(/度数=3/, chain[:diagnostic_detail])
    assert_match(/关联边=/, chain[:diagnostic_detail])
    assert_equal 1, chain[:diagnostic_points].length
  end

  def test_disconnected_closed_loop_is_not_poisoned_by_separate_branch_component
    model = Sketchup::Model.new
    loop_edges, = closed_loop(rectangle_points, model)
    center = Sketchup::Vertex.new(Sketchup::Point.new(3000.0, 0.0, 0.0))
    leaves = [[3010.0,0.0,0.0],[2990.0,0.0,0.0],[3000.0,10.0,0.0]].map do |coords|
      Sketchup::Vertex.new(Sketchup::Point.new(*coords))
    end
    branch_edges = leaves.map { |leaf| model.entities.add(Sketchup::Edge.new(center, leaf, model)) }
    chains = LinesToArcs3::SketchUpCollector.collect_selection(loop_edges + branch_edges, model: model)
    assert chains.any? { |entry| entry[:accepted] && entry[:topology] == :closed }
    assert chains.any? { |entry| !entry[:accepted] && entry[:reason] == :branch_topology }
  end

  def test_invalid_nan_coordinate_remains_json_serializable_and_identifies_point
    probe = LinesToArcs3::SketchUpCollector.point_diagnostics([[0.0, 0.0, 0.0], [1.0, Float::NAN, 0.0]])
    refute probe[:valid]
    assert_equal 1, probe[:invalid_point_count]
    assert_equal 1, probe[:invalid_points].first[:index]
    assert JSON.generate(probe)
  end
end
