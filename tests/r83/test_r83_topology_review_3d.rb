# frozen_string_literal: true
require 'minitest/autorun'
require 'lines_to_arcs3/topology_review_3d'

class R83TopologyReview3DTest < Minitest::Test
  include LinesToArcs3

  def test_xy_projection_crossing_at_different_z_is_not_a_3d_intersection
    records=[
      {points:[[0.0,0.0,0.0],[10.0,10.0,0.0]]},
      {points:[[0.0,10.0,5.0],[10.0,0.0,5.0]]}
    ]
    result=TopologyReview3D.analyze(records)
    assert_equal :reviewed_3d,result[:status]
    assert_empty result[:issues]
    assert_equal false,result[:spatial_projection_used]
  end

  def test_true_spatial_crossing_is_detected
    records=[
      {points:[[0.0,0.0,0.0],[10.0,10.0,10.0]]},
      {points:[[0.0,10.0,10.0],[10.0,0.0,0.0]]}
    ]
    result=TopologyReview3D.analyze(records)
    assert_equal 1,result[:issues].length
    assert_equal :spatial_crossing,result[:issues].first[:type]
    assert_in_delta 5.0,result[:issues].first[:point_mm][2],1.0e-8
    assert_equal false,result[:native_connection_supported]
    assert_equal false,result[:group_geometry_welded]
  end

  def test_skew_segments_with_crossing_projection_are_not_connected
    records=[
      {points:[[0.0,0.0,0.0],[10.0,10.0,0.0]]},
      {points:[[0.0,10.0,2.0],[10.0,0.0,2.0]]}
    ]
    result=TopologyReview3D.analyze(records)
    assert_empty result[:issues]
  end

  def test_3d_collinear_overlap_is_not_misclassified_as_a_t_junction
    records=[
      {points:[[0.0,0.0,0.0],[10.0,0.0,0.0]]},
      {points:[[5.0,0.0,0.0],[15.0,0.0,0.0]]}
    ]
    result=TopologyReview3D.analyze(records)
    assert_equal 1,result[:issues].length
    assert_equal :spatial_collinear_overlap,result[:issues].first[:type]
  end

  def test_spatial_t_junction_is_distinguished
    records=[
      {points:[[0.0,0.0,0.0],[10.0,0.0,0.0]]},
      {points:[[5.0,0.0,0.0],[5.0,5.0,0.0]]}
    ]
    result=TopologyReview3D.analyze(records)
    assert_equal 1,result[:issues].length
    assert_equal :spatial_t_junction,result[:issues].first[:type]
  end

  def test_spatial_endpoint_gap_reports_endpoint_sides_without_welding
    records=[
      {points:[[0.0,0.0,0.0],[10.0,0.0,0.0]]},
      {points:[[10.0,0.0,0.05],[20.0,0.0,0.05]]}
    ]
    result=TopologyReview3D.analyze(records,gap_mm:0.1)
    issue=result[:issues].find { |item| item[:type]==:spatial_endpoint_gap }
    assert issue
    assert_equal 'end',issue[:endpoint_a]
    assert_equal 'start',issue[:endpoint_b]
    assert_in_delta 0.05,issue[:distance_mm],1.0e-9
    assert_equal false,result[:group_geometry_welded]
  end

  def test_open_endpoint_near_another_stroke_segment_interior_is_reported
    records=[
      {points:[[5.0,0.05,0.0],[5.0,-5.0,0.0]]},
      {points:[[0.0,0.0,0.0],[10.0,0.0,0.0]]}
    ]
    result=TopologyReview3D.analyze(records,gap_mm:0.1)
    issue=result[:issues].find { |item| item[:type]==:spatial_endpoint_to_segment_gap }
    assert issue,result[:issues].inspect
    assert_equal 0,issue[:stroke_a]
    assert_equal 1,issue[:stroke_b]
    assert_equal 'start',issue[:endpoint_a]
    assert_equal 'interior',issue[:endpoint_b]
    assert_in_delta 0.05,issue[:distance_mm],1.0e-9
    assert_equal false,result[:native_connection_supported]
  end

  def test_endpoint_near_internal_vertex_is_reported_once_with_both_segments
    records=[
      {points:[[5.0,0.05,0.0],[5.0,-5.0,0.0]]},
      {points:[[0.0,0.0,0.0],[5.0,0.0,0.0],[10.0,0.0,0.0]]}
    ]
    result=TopologyReview3D.analyze(records,gap_mm:0.1)
    issues=result[:issues].select { |item| item[:type]==:spatial_endpoint_to_segment_gap }
    assert_equal 1,issues.length,result[:issues].inspect
    assert_equal 'vertex',issues.first[:endpoint_b]
    assert_equal [0,1],issues.first[:segment_b_indices]
  end

  def test_endpoint_near_outer_endpoint_is_not_duplicated_as_segment_gap
    records=[
      {points:[[10.0,0.05,0.0],[10.0,5.0,0.0]]},
      {points:[[0.0,0.0,0.0],[10.0,0.0,0.0]]}
    ]
    result=TopologyReview3D.analyze(records,gap_mm:0.1)
    assert_equal 1,result[:issues].length,result[:issues].inspect
    assert_equal :spatial_endpoint_gap,result[:issues].first[:type]
  end

  def test_zero_length_segment_fails_closed
    records=[{points:[[0.0,0.0,0.0],[0.0,0.0,0.0]]}]
    assert_raises(ArgumentError) { TopologyReview3D.analyze(records) }
  end

  def test_adjacent_collinear_backtrack_is_a_self_intersection
    records=[{points:[[0.0,0.0,0.0],[10.0,0.0,0.0],[5.0,0.0,0.0]]}]
    result=TopologyReview3D.analyze(records)
    assert_equal 1,result[:issues].length
    assert_equal :spatial_self_intersection,result[:issues].first[:type]
  end

  def test_adjacent_collinear_forward_segments_remain_normal
    records=[{points:[[0.0,0.0,0.0],[10.0,0.0,0.0],[20.0,0.0,0.0]]}]
    result=TopologyReview3D.analyze(records)
    assert_empty result[:issues]
  end

  def test_long_slightly_divergent_segments_are_not_misclassified_as_collinear
    records=[
      {points:[[0.0,0.0,0.0],[1_000_000_000.0,0.0,0.0]]},
      {points:[[0.0,0.0,0.0],[1_000_000_000.0,0.5,0.0]]}
    ]
    result=TopologyReview3D.analyze(records)
    refute result[:issues].any? { |issue| issue[:type]==:spatial_collinear_overlap }
    assert_equal 1,result[:issues].length
    assert_equal :spatial_aligned_endpoints_not_welded,result[:issues].first[:type]
  end

  def test_long_near_parallel_3d_segments_still_detect_interior_crossing
    records=[
      {points:[[0.0,0.0,0.0],[1_000_000_000.0,0.0,0.0]]},
      {points:[[0.0,1.0,0.0],[1_000_000_000.0,-1.0,0.0]]}
    ]
    result=TopologyReview3D.analyze(records)
    assert_equal 1,result[:issues].length
    assert_equal :spatial_crossing,result[:issues].first[:type]
  end

  def test_internal_vertex_crossing_is_one_review_issue_not_four_segment_pairs
    records=[
      {points:[[-10.0,0.0,0.0],[0.0,0.0,0.0],[10.0,0.0,0.0]]},
      {points:[[0.0,-10.0,0.0],[0.0,0.0,0.0],[0.0,10.0,0.0]]}
    ]
    result=TopologyReview3D.analyze(records)
    assert_equal 1,result[:issues].length,result[:issues].inspect
    issue=result[:issues].first
    assert_equal :spatial_vertex_crossing,issue[:type]
    assert_equal [0,1],issue[:segment_a_indices]
    assert_equal [0,1],issue[:segment_b_indices]
    assert_equal 4,issue[:related_segment_pairs].length
  end

  def test_internal_vertex_against_segment_is_one_spatial_t_junction
    records=[
      {points:[[-10.0,0.0,0.0],[0.0,0.0,0.0],[10.0,0.0,0.0]]},
      {points:[[0.0,-10.0,0.0],[0.0,10.0,0.0]]}
    ]
    result=TopologyReview3D.analyze(records)
    assert_equal 1,result[:issues].length,result[:issues].inspect
    issue=result[:issues].first
    assert_equal :spatial_vertex_t_junction,issue[:type]
    assert_equal [0,1],issue[:segment_a_indices]
    assert_equal [0],issue[:segment_b_indices]
    assert_equal 2,issue[:related_segment_pairs].length
  end

  def test_distinct_contacts_on_same_stroke_pair_are_not_deduplicated
    records=[
      {points:[[0.0,0.0,0.0],[20.0,0.0,0.0]]},
      {points:[[5.0,-5.0,0.0],[5.0,5.0,0.0],[15.0,-5.0,0.0],[15.0,5.0,0.0]]}
    ]
    result=TopologyReview3D.analyze(records)
    crossings=result[:issues].select { |issue| issue[:type]==:spatial_crossing }
    assert_equal 3,crossings.length,result[:issues].inspect
    xs=crossings.map { |issue| issue[:point_mm][0] }.sort
    assert_in_delta 5.0,xs[0],1.0e-8
    assert_in_delta 10.0,xs[1],1.0e-8
    assert_in_delta 15.0,xs[2],1.0e-8
  end

  def test_segment_ceiling_fails_closed
    points=(0..(TopologyReview3D::MAX_SEGMENTS+1)).map { |i| [i.to_f,0.0,0.0] }
    assert_raises(ArgumentError) { TopologyReview3D.analyze([{points:points}]) }
  end
end
