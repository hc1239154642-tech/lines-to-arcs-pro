# frozen_string_literal: true
require 'minitest/autorun'
require 'json'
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

  def test_invalid_nan_coordinate_remains_json_serializable_and_identifies_point
    probe = LinesToArcs3::SketchUpCollector.point_diagnostics([[0.0, 0.0, 0.0], [1.0, Float::NAN, 0.0]])
    refute probe[:valid]
    assert_equal 1, probe[:invalid_point_count]
    assert_equal 1, probe[:invalid_points].first[:index]
    assert JSON.generate(probe)
  end
end
