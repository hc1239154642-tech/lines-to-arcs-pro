# frozen_string_literal: true
require 'minitest/autorun'
$LOAD_PATH.unshift(File.expand_path('stubs', __dir__))
require_relative '../lines_to_arcs_3_vectorp1_round3_geom_test/integration/sketchup_builder'
require_relative '../lines_to_arcs_3_vectorp1_round3_geom_test/lib/lines_to_arcs3/topology_review_session'

class R8TopologyReviewTest < Minitest::Test
  Topo=LinesToArcs3::TopologyReview
  def path(*xy,closed:false)
    {points:xy.map { |p| [p[0].to_f,p[1].to_f,0.0] },
     closed:closed,fit:{accepted:false},vector_flatness_bound_mm:0.0}
  end
  def issues(*paths)
    Topo.analyze(paths)
  end

  def test_proper_crossing_does_not_fake_junction
    report=issues(path([0,0],[10,10]),path([0,10],[10,0]))
    assert_equal 1,report[:counts]['crossing']
    assert report[:requires_explicit_review]
    refute report[:group_geometry_welded]
    assert report[:complete]
  end

  def test_endpoint_on_other_segment_is_t_junction_not_assumed_connected
    report=issues(path([0,0],[10,0]),path([5,0],[5,5]))
    assert_equal 1,report[:counts]['t_junction']
    assert report[:requires_explicit_review]
    refute report[:group_geometry_welded]
  end

  def test_collinear_overlap_is_not_merged
    report=issues(path([0,0],[10,0]),path([5,0],[15,0]))
    assert_equal 1,report[:counts]['collinear_overlap']
    assert report[:requires_explicit_review]
  end

  def test_near_endpoints_are_gaps_not_auto_snapped
    report=issues(path([0,0],[10,0]),path([10.05,0],[20,0]))
    assert_equal 1,report[:counts]['endpoint_gap']
    assert_in_delta 0.05,report[:issues].find{|e|e[:type]==:endpoint_gap}[:distance_mm],1e-8
  end

  def test_identical_endpoints_are_aligned_but_not_native_welded
    report=issues(path([0,0],[10,0]),path([10,0],[20,0]))
    assert_equal 1,report[:counts]['aligned_endpoints_not_welded']
    refute report[:group_geometry_welded]
  end

  def test_self_intersection_rejected_as_independent_problem
    report=issues(path([0,0],[10,10],[0,10],[10,0]))
    assert_equal 1,report[:counts]['self_intersection']
  end

  def test_distant_segments_and_parallel_are_not_false_intersections
    report=issues(path([0,0],[10,0]),path([0,5],[10,5]))
    assert_equal 0,report[:issues].length
  end

  def test_invalid_coordinate_and_zero_length_refused
    assert_raises(ArgumentError){issues(path([0,0],[0,0]))}
    assert_raises(ArgumentError){issues(path([0,0],[Float::NAN,2]))}
    assert_raises(ArgumentError){issues(path([0,0],[Float::INFINITY,2]))}
  end

  def test_segment_ceiling_refuses_incomplete_review
    long=path(*Array.new(20_002){|i|[i,0]})
    assert_raises(ArgumentError){issues(long)}
  end

  def test_manual_endpoint_snap_creates_private_candidate_and_recertifies
    originals=[path([0,0],[5,0],[10,0]),path([10.05,0],[15,0],[20,0])]
    original_json=Marshal.dump(originals)
    session=LinesToArcs3::TopologyReviewSession.new(originals)
    edit=session.snap!(from_stroke:0,from_side:'end',to_stroke:1,to_side:'start')
    assert_in_delta 0.05,edit[:movement_mm],1e-9
    assert_equal 0,edit[:stroke_from]-1
    assert_equal false,edit[:physical_connection_certified]
    assert_equal 10.05,session.records[0][:points].last[0]
    assert_equal original_json,Marshal.dump(originals),'input records must remain immutable'
    assert session.records[0][:manual_recertified]
    assert_operator session.records[0][:manual_topology_displacement_mm],:<=,0.10
    assert_equal 1,session.edits.length
    assert_equal 1,session.issues[:counts]['aligned_endpoints_not_welded']
    assert session.undo!
    assert_equal 10.0,session.records[0][:points].last[0]
    refute session.edited?
    refute session.undo!
  end

  def test_out_of_tolerance_join_does_not_change_preview
    session=LinesToArcs3::TopologyReviewSession.new([path([0,0],[10,0]),path([10.101,0],[20,0])])
    before=Marshal.dump(session.records)
    assert_raises(ArgumentError){session.snap!(from_stroke:0,from_side:'end',to_stroke:1,to_side:'start')}
    assert_equal before,Marshal.dump(session.records)
    assert_empty session.edits
  end

  def test_cumulative_original_displacement_is_limited_and_undo_restores_state
    session=LinesToArcs3::TopologyReviewSession.new([
      path([0,0],[10,0]),path([10.06,0],[20,0]),path([10.15,0],[22,0])
    ])
    session.snap!(from_stroke:0,from_side:'end',to_stroke:1,to_side:'start')
    before=Marshal.dump(session.records)
    assert_raises(ArgumentError) do
      session.snap!(from_stroke:0,from_side:'end',to_stroke:2,to_side:'start')
    end
    assert_equal before,Marshal.dump(session.records)
    assert_equal 1,session.edits.length
  end

  def test_closed_stroke_endpoint_cannot_be_snapped_as_open
    session=LinesToArcs3::TopologyReviewSession.new([
      path([0,0],[10,0],[10,10],[0,0],closed:true),path([0.05,0],[20,0])
    ])
    assert_raises(ArgumentError){session.snap!(from_stroke:0,from_side:'end',to_stroke:1,to_side:'start')}
  end

  def test_cannot_snap_same_stroke_or_bad_index
    session=LinesToArcs3::TopologyReviewSession.new([path([0,0],[10,0]),path([10.04,0],[20,0])])
    assert_raises(ArgumentError){session.snap!(from_stroke:0,from_side:'end',to_stroke:0,to_side:'start')}
    assert_raises(ArgumentError){session.snap!(from_stroke:2,from_side:'end',to_stroke:1,to_side:'start')}
    assert_raises(ArgumentError){session.snap!(from_stroke:0,from_side:'outside',to_stroke:1,to_side:'start')}
  end
end
