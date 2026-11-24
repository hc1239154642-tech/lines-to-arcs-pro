# frozen_string_literal: true
require 'minitest/autorun'
require_relative '../lines_to_arcs_3_vectorp1_round3_geom_test/lib/lines_to_arcs3/junction_decisions'

class R82JunctionDecisionsTest < Minitest::Test
  Manager=LinesToArcs3::JunctionDecisions
  def report(*issues)
    {complete:true,issues:issues}
  end
  def issue(type,a,b,seg_a=0,seg_b=0,gap=nil)
    {type:type,stroke_a:a,stroke_b:b,segment_a:seg_a,segment_b:seg_b,
     distance_mm:gap}
  end

  def test_crossing_requires_human_choice
    manager=Manager.new(report(issue(:crossing,0,1)))
    assert_equal 'J0001',manager.issue_at(1)[:id]
    assert_raises(ArgumentError){manager.validate!}
    manager.choose!(1,:keep_separate)
    assert_equal :keep_separate,manager.validate!.first[:choice]
    refute manager.chosen?(:connect)
  end

  def test_connect_is_a_request_not_a_successful_r82_weld
    manager=Manager.new(report(issue(:t_junction,0,1)))
    manager.choose!(1,:connect)
    assert manager.chosen?(:connect)
    assert_equal 1,manager.connect_requests.length
    assert_raises(ArgumentError){manager.validate!}
    assert_equal :connect,manager.validate!(allow_native_connections:true).first[:choice]
    refute manager.snapshot[:native_connection_verified]
  end

  def test_collinear_overlap_and_self_crossing_refuse_connect
    [:collinear_overlap,:self_intersection].each do |type|
      manager=Manager.new(report(issue(type,0,type==:self_intersection ? 0 : 1)))
      assert_raises(ArgumentError){manager.choose!(1,:connect)}
      manager.choose!(1,:keep_separate)
      assert_equal :keep_separate,manager.validate!.first[:choice]
    end
  end

  def test_unsnapped_gap_refuses_connect_and_requires_explicit_decision
    manager=Manager.new(report(issue(:endpoint_gap,0,1,nil,nil,0.04)))
    assert_raises(ArgumentError){manager.choose!(1,:connect)}
    assert_raises(ArgumentError){manager.validate!}
    manager.choose!(1,:keep_separate)
    assert_equal 1,manager.validate!.size
  end

  def test_aligned_endpoints_are_not_welded_by_default
    manager=Manager.new(report(issue(:aligned_endpoints_not_welded,0,1,nil,nil,0.0)))
    assert_equal :undecided,manager.validate!.first[:choice]
    assert_equal false,manager.snapshot[:native_connection_verified]
  end

  def test_undo_decision_and_reset_bump_revision
    manager=Manager.new(report(issue(:crossing,0,1)))
    manager.choose!(1,:keep_separate)
    assert manager.undo!
    assert_equal :undecided,manager.issue_at(1)[:choice]
    refute manager.undo!
    manager.choose!(1,:connect)
    manager.reset!(report(issue(:t_junction,0,1)))
    assert_equal 1,manager.revision
    assert_equal :undecided,manager.issue_at(1)[:choice]
    assert_empty manager.connect_requests
  end

  def test_stroke_exclusion_removes_only_unrelated_review_requirement
    manager=Manager.new(report(issue(:crossing,0,1),issue(:t_junction,2,3)))
    manager.choose!(2,:keep_separate)
    rows=manager.validate!(excluded_indices:[0])
    assert_equal 1,rows.size
    assert_equal 2,rows.first[:stroke_a]
  end

  def test_excluding_a_connected_stroke_is_fatal
    manager=Manager.new(report(issue(:t_junction,0,1)))
    manager.choose!(1,:connect)
    assert_raises(ArgumentError){manager.validate!(excluded_indices:[1],allow_native_connections:true)}
  end

  def test_invalid_input_and_out_of_bounds_refused
    manager=Manager.new(report(issue(:crossing,0,1)))
    assert_raises(ArgumentError){manager.issue_at(0)}
    assert_raises(ArgumentError){manager.choose!(2,:connect)}
    assert_raises(ArgumentError){manager.choose!(1,:not_a_real_decision)}
    assert_raises(ArgumentError){Manager.new({complete:false,issues:[]})}
    assert_raises(ArgumentError){manager.validate!(excluded_indices:[-1])}
  end

  def test_export_contains_no_point_coordinates
    manager=Manager.new(report(issue(:t_junction,0,1)))
    manager.choose!(1,:keep_separate)
    data=manager.snapshot
    assert_equal 'lta-r82-human-junction-review-v1',data[:schema]
    assert_equal 'keep_separate',data[:issues][0][:choice]
    refute_includes data.inspect, 'point_mm'
    refute_includes data.inspect, 'C:\\'
  end
end
