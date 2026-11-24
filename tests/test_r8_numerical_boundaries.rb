# frozen_string_literal: true
require 'minitest/autorun'
$LOAD_PATH.unshift(File.expand_path('stubs', __dir__))
require_relative '../lines_to_arcs_3_vectorp1_round3_geom_test/integration/sketchup_builder'
require_relative '../lines_to_arcs_3_vectorp1_round3_geom_test/lib/lines_to_arcs3/topology_review_session'

class R8NumericalBoundaryReviewTest < Minitest::Test
  T=LinesToArcs3::TopologyReview
  def stroke(*points)
    {points:points.map { |p| [p[0].to_f,p[1].to_f,(p[2] || 0.0).to_f] },
     fit:{accepted:false},vector_flatness_bound_mm:0.0}
  end

  def test_gap_limit_bisection_near_010mm
    a=stroke([0,0],[10,0])
    inside=stroke([10.09999999,0],[20,0])
    outside=stroke([10.10000001,0],[20,0])
    assert_equal 1,T.analyze([a,inside])[:counts]['endpoint_gap']
    assert_equal 0,T.analyze([a,outside])[:counts]['endpoint_gap']
  end

  def test_translation_does_not_alter_crossing_classification
    base=[stroke([0,0],[10,10]),stroke([0,10],[10,0])]
    shifted=base.map do |r|
      stroke(*r[:points].map { |p| [p[0]+5000,p[1]-2000,0] })
    end
    assert_equal T.analyze(base)[:counts],T.analyze(shifted)[:counts]
  end

  def test_reverse_segment_does_not_change_collinear_overlap
    a=stroke([0,0],[10,0])
    b=stroke([5,0],[15,0])
    reverse=stroke([15,0],[5,0])
    assert_equal T.analyze([a,b])[:counts],T.analyze([a,reverse])[:counts]
  end

  def test_mixed_parallel_z_planes_cannot_be_misread_as_junction
    a=stroke([0,0,0],[10,10,0])
    b=stroke([0,10,5],[10,0,5])
    error=assert_raises(ArgumentError){T.analyze([a,b])}
    assert_match(/mixed Z elevations/,error.message)
  end

  def test_single_nonplanar_source_refused
    a=stroke([0,0,0],[10,10,1])
    assert_raises(ArgumentError){T.analyze([a])}
  end

  def test_range_overflow_refused_before_grid
    a=stroke([-1.0e308,0],[1.0e308,0])
    assert_raises(ArgumentError){T.analyze([a])}
  end

  def test_reference_baseline_is_not_erasable_by_external_caller
    session=LinesToArcs3::TopologyReviewSession.new([
      stroke([0,0],[10,0]),stroke([10.05,0],[20,0])
    ])
    baseline=session.instance_variable_get(:@baseline)
    assert_raises(FrozenError) { baseline[0][:points][1][0] = 50 }
    assert_raises(FrozenError) { baseline[0][:points] << [999,0,0] }
    assert_raises(FrozenError) { baseline << stroke([0,0],[1,1]) }
    assert_raises(FrozenError) { session.edits << {spoof:true} }
  end

  def test_failed_snap_does_not_consume_history
    session=LinesToArcs3::TopologyReviewSession.new([
      stroke([0,0],[10,0]),stroke([10.2,0],[20,0])
    ])
    assert_raises(ArgumentError) do
      session.snap!(from_stroke:0,from_side:'end',to_stroke:1,to_side:'start')
    end
    refute session.undo!
    assert_equal 0,session.edits.length
  end
end
