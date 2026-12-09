# frozen_string_literal: true
require 'minitest/autorun'
require 'lines_to_arcs3/topology_review_session'
require 'lines_to_arcs3/r83_native_topology'
require 'lines_to_arcs3/junction_decisions'

class R83TopologyReviewSessionTest < Minitest::Test
  include LinesToArcs3

  def crossing_records
    [
      {points:[[0.0,0.0,0.0],[10.0,10.0,0.0]],source_path:1,source_entity_handles:['A']},
      {points:[[0.0,10.0,0.0],[10.0,0.0,0.0]],source_path:2,source_entity_handles:['B']}
    ]
  end

  def test_recovery_defers_contact_and_nearby_chains_without_blocking_independent_chain
    records = crossing_records + [
      {points: [[10.25, 0.0, 0.0], [20.0, 0.0, 0.0]]},
      {points: [[20.25, 0.0, 0.0], [30.0, 0.0, 0.0]]},
      {points: [[100.0, 0.0, 0.0], [110.0, 0.0, 0.0]]}
    ]
    unresolved = [{stroke_a: 0, stroke_b: 1}]

    assert_equal [0, 1, 2, 3],
      TopologyReviewSession.deferred_recovery_indices(records, unresolved, tolerance_mm: 0.10)
    assert_empty TopologyReviewSession.deferred_recovery_indices(records, [], tolerance_mm: 0.10)
  end

  def test_legacy_mutable_session_constructor_and_issue_api_remain_available
    records=[
      {points:[[0.0,0.0,0.0],[10.0,0.0,0.0]],fit:{accepted:false}},
      {points:[[0.0,10.0,0.0],[10.0,10.0,0.0]],fit:{accepted:false}}
    ]
    session=TopologyReviewSession.new(records)
    assert_equal 2,session.records.length
    assert_equal true,session.issues[:complete]
    assert_equal [],session.edits
    assert_raises(ArgumentError) do
      session.snap!(from_stroke:0,from_side:'start',to_stroke:0,to_side:'end')
    end
    assert_equal [],session.edits
  end

  def test_planar_crossing_has_stable_issue_id_and_does_not_weld
    first=TopologyReviewSession.capture(crossing_records,source: :vector_import)
    second=TopologyReviewSession.capture(crossing_records,source: :vector_import)
    assert_equal :reviewed,first[:status]
    assert_equal 1,first[:issues].length
    assert_equal first[:issues].first[:issue_id],second[:issues].first[:issue_id]
    assert_equal false,first[:group_geometry_welded]
    assert_equal true,first[:requires_explicit_review]
  end

  def test_session_detects_source_geometry_change
    records=crossing_records
    session=TopologyReviewSession.capture(records,source: :group_recovery)
    assert TopologyReviewSession.verify!(session,records)
    records[0][:points][1][0]=11.0
    assert_raises(ArgumentError) { TopologyReviewSession.verify!(session,records) }
  end

  def native_crossing_records
    [
      {points:[[0.0,0.0,0.0],[10.0,10.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0,
       source_entity_handles:['NATIVE-A']},
      {points:[[0.0,10.0,0.0],[10.0,0.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0,
       source_entity_handles:['NATIVE-B']}
    ]
  end

  def test_native_topology_requires_explicit_shared_session_approval
    records=native_crossing_records
    session=TopologyReviewSession.capture(records,source: :vector_import)
    issue_id=session[:issues].first[:issue_id]
    assert_raises(ArgumentError) do
      R83NativeTopology.prepare_reviewed(records,session,issue_id)
    end
    approved=TopologyReviewSession.approve(session,[issue_id],actor:'operator')
    plan=R83NativeTopology.prepare_reviewed(records,approved,issue_id)
    assert_equal issue_id,plan[:issue_id]
    assert_equal [0,1],plan[:connected_source_indices]
    assert_equal 4,plan[:expected_degree]
  end

  def test_native_reviewed_prepare_rejects_stale_or_unknown_decision
    records=native_crossing_records
    session=TopologyReviewSession.capture(records,source: :vector_import)
    issue_id=session[:issues].first[:issue_id]
    approved=TopologyReviewSession.approve(session,[issue_id])
    records[0][:points][1][0]=11.0
    assert_raises(ArgumentError) do
      R83NativeTopology.prepare_reviewed(records,approved,issue_id)
    end
    assert_raises(ArgumentError) do
      R83NativeTopology.prepare_reviewed(native_crossing_records,approved,'not-an-issue')
    end
  end

  def test_stable_issue_id_survives_excluding_unrelated_strokes
    extra={points:[[100.0,100.0,0.0],[110.0,100.0,0.0]],
           source_path:99,source_entity_handles:['UNRELATED']}
    records=[extra]+crossing_records
    full=TopologyReviewSession.capture(records,source: :vector_import)
    subset=TopologyReviewSession.capture(records.drop(1),source: :vector_import)
    assert_equal full[:issues].first[:issue_id],subset[:issues].first[:issue_id]
  end

  def test_endpoint_issue_records_both_endpoint_sides
    records=[
      {points:[[0.0,0.0,0.0],[10.0,0.0,0.0]],source_path:1},
      {points:[[10.0,0.0,0.0],[20.0,0.0,0.0]],source_path:2}
    ]
    session=TopologyReviewSession.capture(records,source: :vector_import)
    issue=session[:issues].find { |item| item[:type]=='aligned_endpoints_not_welded' }
    assert issue
    assert_equal 'end',issue[:endpoint_a]
    assert_equal 'start',issue[:endpoint_b]
    assert issue[:issue_id]
  end

  def test_aligned_endpoints_default_to_separate_but_connect_requires_explicit_approval
    records=[
      {points:[[0.0,0.0,0.0],[10.0,0.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0},
      {points:[[10.0,0.0,0.0],[20.0,0.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0}
    ]
    session=TopologyReviewSession.capture(records,source: :vector_import)
    issue=session[:issues].find { |item| item[:type]=='aligned_endpoints_not_welded' }
    assert issue
    assert_equal false,session[:requires_explicit_review]
    decisions=JunctionDecisions.new(TopologyReviewSession.analysis(records),stable_issues:session[:issues])
    assert_equal :undecided,decisions.validate!(allow_native_connections:true).first[:choice]
    assert_empty decisions.connect_requests
    assert_raises(ArgumentError) do
      R83NativeTopology.prepare_reviewed(records,session,issue[:issue_id])
    end
    decisions.choose!(1,:connect)
    replayed=TopologyReviewSession.apply_decisions(session,decisions.snapshot)
    plan=R83NativeTopology.prepare_reviewed(records,replayed,issue[:issue_id])
    assert_equal 2,plan[:expected_degree]
    separate=JunctionDecisions.new(TopologyReviewSession.analysis(records),stable_issues:session[:issues])
    separate.choose!(1,:keep_separate)
    assert_equal :keep_separate,separate.validate!(allow_native_connections:true).first[:choice]
  end

  def test_junction_decisions_carries_shared_stable_issue_id
    records=crossing_records
    session=TopologyReviewSession.capture(records,source: :vector_import)
    analysis=TopologyReview.analyze(records)
    decisions=JunctionDecisions.new(analysis,stable_issues:session[:issues])
    decision=decisions.choose!(1,:keep_separate)
    assert_equal session[:issues].first[:issue_id],decision[:issue_id]
    assert_equal session[:issues].first[:issue_id],decisions.snapshot[:issues].first[:issue_id]
  end

  def test_single_reviewed_prepare_refuses_other_contacts_on_connected_strokes
    records=[
      {points:[[0.0,0.0,0.0],[20.0,0.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0},
      {points:[[5.0,-5.0,0.0],[5.0,5.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0},
      {points:[[15.0,-5.0,0.0],[15.0,5.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0}
    ]
    session=TopologyReviewSession.capture(records,source: :vector_import)
    assert_equal 2,session[:issues].length
    id=session[:issues].first[:issue_id]
    approved=TopologyReviewSession.approve(session,[id])
    assert_raises(ArgumentError) do
      R83NativeTopology.prepare_reviewed(records,approved,id)
    end
  end

  def test_single_reviewed_prepare_allows_other_contact_only_when_kept_separate
    records=[
      {points:[[0.0,0.0,0.0],[20.0,0.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0},
      {points:[[5.0,-5.0,0.0],[5.0,5.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0},
      {points:[[15.0,-5.0,0.0],[15.0,5.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0}
    ]
    session=TopologyReviewSession.capture(records,source: :vector_import)
    first,second=session[:issues].map { |item| item[:issue_id] }
    decided=TopologyReviewSession.keep_separate(session,[second],actor:'operator')
    approved=TopologyReviewSession.approve(decided,[first],actor:'operator')
    plan=R83NativeTopology.prepare_reviewed(records,approved,first)
    assert_equal [0,1],plan[:connected_source_indices]
  end

  def test_keep_separate_decision_is_audited_and_unknown_issue_rejected
    session=TopologyReviewSession.capture(crossing_records,source: :vector_import)
    id=session[:issues].first[:issue_id]
    kept=TopologyReviewSession.keep_separate(session,[id],actor:'operator')
    assert_equal 'keep_separate',kept[:decisions].first[:decision]
    assert_equal false,kept[:decisions].first[:geometry_changed]
    assert_raises(ArgumentError) do
      TopologyReviewSession.keep_separate(session,['unknown'])
    end
  end

  def test_reviewed_batch_allows_explicitly_kept_separate_other_contact
    records=[
      {points:[[0.0,0.0,0.0],[30.0,0.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0},
      {points:[[5.0,-5.0,0.0],[5.0,5.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0},
      {points:[[15.0,-5.0,0.0],[15.0,5.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0},
      {points:[[25.0,-5.0,0.0],[25.0,5.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0}
    ]
    session=TopologyReviewSession.capture(records,source: :vector_import)
    ids=session[:issues].map { |item| item[:issue_id] }
    assert_equal 3,ids.length
    approved_only=TopologyReviewSession.approve(session,ids.first(2),actor:'operator')
    assert_raises(ArgumentError) do
      R83NativeTopology.prepare_batch_reviewed(records,approved_only,ids.first(2))
    end
    decided=TopologyReviewSession.keep_separate(approved_only,[ids[2]],actor:'operator')
    plan=R83NativeTopology.prepare_batch_reviewed(records,decided,ids.first(2))
    assert_equal 2,plan[:junctions].length
    assert_equal [0,1,2],plan[:connected_source_indices]
  end

  def test_rebased_review_replays_keep_separate_before_single_native_prepare
    records=[
      {points:[[100.0,100.0,0.0],[110.0,100.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0},
      {points:[[0.0,0.0,0.0],[20.0,0.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0},
      {points:[[5.0,-5.0,0.0],[5.0,5.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0},
      {points:[[15.0,-5.0,0.0],[15.0,5.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0}
    ]
    original=TopologyReviewSession.capture(records,source: :vector_import)
    ids=original[:issues].map { |item| item[:issue_id] }
    assert_equal 2,ids.length
    selected_records=records.drop(1) # unrelated path is excluded at commit
    rebased=TopologyReviewSession.capture(selected_records,source: :vector_import)
    assert_equal ids,rebased[:issues].map { |item| item[:issue_id] }
    replayed=TopologyReviewSession.apply_decisions(rebased,[
      {issue_id:ids[0],choice: :connect},
      {issue_id:ids[1],choice: :keep_separate}
    ],actor:'SketchUp user')
    decisions=replayed[:decisions].to_h { |item| [item[:issue_id],item[:decision]] }
    assert_equal 'explicitly_approved_for_followup',decisions[ids[0]]
    assert_equal 'keep_separate',decisions[ids[1]]
    plan=R83NativeTopology.prepare_reviewed(selected_records,replayed,ids[0])
    assert_equal [0,1],plan[:connected_source_indices]
  end

  def test_rebased_review_replays_batch_connections_and_separations
    records=[
      {points:[[100.0,100.0,0.0],[110.0,100.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0},
      {points:[[0.0,0.0,0.0],[30.0,0.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0},
      {points:[[5.0,-5.0,0.0],[5.0,5.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0},
      {points:[[15.0,-5.0,0.0],[15.0,5.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0},
      {points:[[25.0,-5.0,0.0],[25.0,5.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0}
    ]
    original=TopologyReviewSession.capture(records,source: :vector_import)
    ids=original[:issues].map { |item| item[:issue_id] }
    assert_equal 3,ids.length
    selected_records=records.drop(1)
    rebased=TopologyReviewSession.capture(selected_records,source: :vector_import)
    assert_equal ids,rebased[:issues].map { |item| item[:issue_id] }
    replayed=TopologyReviewSession.apply_decisions(rebased,[
      {issue_id:ids[0],choice: :connect},
      {issue_id:ids[1],choice: :connect},
      {issue_id:ids[2],choice: :keep_separate}
    ])
    plan=R83NativeTopology.prepare_batch_reviewed(selected_records,replayed,ids.first(2))
    assert_equal 2,plan[:junctions].length
    assert_equal [0,1,2],plan[:connected_source_indices]
    assert_equal 'keep_separate',replayed[:decisions].find { |item| item[:issue_id]==ids[2] }[:decision]
  end

  def test_replayed_decisions_accept_junction_snapshot_shape
    records=crossing_records
    session=TopologyReviewSession.capture(records,source: :vector_import)
    junctions=JunctionDecisions.new(TopologyReviewSession.analysis(records),
      stable_issues:session[:issues])
    junctions.choose!(1,:keep_separate)
    replayed=TopologyReviewSession.apply_decisions(session,junctions.snapshot)
    assert_equal 'keep_separate',replayed[:decisions].first[:decision]
  end

  def test_replayed_decisions_cannot_approve_3d_spatial_connections
    session=TopologyReviewSession.capture(spatial_crossing_records,source: :vector_import)
    id=session[:issues].first[:issue_id]
    assert_raises(ArgumentError) do
      TopologyReviewSession.apply_decisions(session,[{issue_id:id,choice: :connect}])
    end
  end

  def test_replayed_decisions_reject_conflicts_and_unknown_ids
    records=crossing_records
    session=TopologyReviewSession.capture(records,source: :vector_import)
    id=session[:issues].first[:issue_id]
    assert_raises(ArgumentError) do
      TopologyReviewSession.apply_decisions(session,[
        {issue_id:id,choice: :connect},{issue_id:id,choice: :keep_separate}
      ])
    end
    assert_raises(ArgumentError) do
      TopologyReviewSession.apply_decisions(session,[{issue_id:'unknown',choice: :keep_separate}])
    end
  end

  def test_reviewed_batch_prepare_requires_each_issue_approved
    records=[
      {points:[[0.0,0.0,0.0],[20.0,0.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0,
       source_entity_handles:['BATCH-A']},
      {points:[[5.0,-5.0,0.0],[5.0,5.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0,
       source_entity_handles:['BATCH-B']},
      {points:[[15.0,-5.0,0.0],[15.0,5.0,0.0]],fit:{accepted:true,model_type: :line},
       vector_flatness_bound_mm:0.0,manual_topology_displacement_mm:0.0,
       source_entity_handles:['BATCH-C']}
    ]
    session=TopologyReviewSession.capture(records,source: :vector_import)
    ids=session[:issues].map { |item| item[:issue_id] }
    assert_equal 2,ids.length
    assert_raises(ArgumentError) do
      R83NativeTopology.prepare_batch_reviewed(records,session,ids)
    end
    approved=TopologyReviewSession.approve(session,ids,actor:'operator')
    plan=R83NativeTopology.prepare_batch_reviewed(records,approved,ids)
    assert_equal 2,plan[:junctions].length
    assert_equal [0,1,2],plan[:connected_source_indices]
  end

  def test_source_identity_metadata_change_invalidates_review
    records=crossing_records
    session=TopologyReviewSession.capture(records,source: :vector_import)
    records[0][:source_entity_types]=['LWPOLYLINE']
    assert_raises(ArgumentError) { TopologyReviewSession.verify!(session,records) }
  end

  def spatial_crossing_records
    [
      {points:[[0.0,0.0,0.0],[10.0,10.0,10.0]],source_path:1,fit:{accepted:false}},
      {points:[[0.0,10.0,10.0],[10.0,0.0,0.0]],source_path:2,fit:{accepted:false}}
    ]
  end

  def test_3d_review_session_preserves_all_segment_pairs_for_one_vertex_issue
    records=[
      {points:[[-10.0,0.0,0.0],[0.0,0.0,0.0],[10.0,0.0,0.0]]},
      {points:[[0.0,-10.0,0.0],[0.0,0.0,0.0],[0.0,10.0,1.0]]}
    ]
    session=TopologyReviewSession.capture(records,source: :vector_import)
    assert_equal 1,session[:issues].length
    issue=session[:issues].first
    assert_equal 4,issue[:related_segment_pairs].length
    assert_equal [0,1],issue[:segment_a_indices]
    assert_equal [0,1],issue[:segment_b_indices]
    report=TopologyReviewSession.report(session)
    assert_equal 4,report['issues'].first['related_segment_pairs'].length
  end

  def test_nonplanar_records_use_3d_review_and_never_offer_native_weld
    records=spatial_crossing_records
    session=TopologyReviewSession.capture(records,source: :group_recovery)
    assert_equal :reviewed_3d,session[:status]
    assert session[:complete]
    assert_equal 'world_mm_3d',session[:coordinate_space]
    assert_equal false,session[:native_connection_supported]
    assert_equal 1,session[:issues].length
    assert_equal 'spatial_crossing',session[:issues].first[:type]
    assert_equal false,session[:group_geometry_welded]
    assert_raises(ArgumentError) do
      TopologyReviewSession.approve(session,[session[:issues].first[:issue_id]])
    end
  end

  def test_legacy_mutable_session_routes_3d_analysis_and_refuses_planar_snap
    records=spatial_crossing_records
    session=TopologyReviewSession.new(records)
    assert_equal :reviewed_3d,session.issues[:status]
    assert_raises(ArgumentError) do
      session.snap!(from_stroke:0,from_side:'start',to_stroke:1,to_side:'start')
    end
    assert_empty session.edits
  end

  def test_spatial_endpoint_to_segment_gap_requires_keep_separate_and_never_connect
    records=[
      {points:[[5.0,0.05,0.0],[5.0,5.0,0.0]]},
      {points:[[0.0,0.0,0.0],[10.0,0.0,0.0],[10.0,0.0,1.0]]}
    ]
    review=TopologyReviewSession.capture(records,source: :vector_import)
    assert_equal :reviewed_3d,review[:status]
    assert_equal 1,review[:issues].length,review[:issues].inspect
    assert_equal 'spatial_endpoint_to_segment_gap',review[:issues].first[:type]
    analysis=TopologyReviewSession.analysis(records)
    decisions=JunctionDecisions.new(analysis,stable_issues:review[:issues])
    assert_raises(ArgumentError) { decisions.validate!(allow_native_connections:true) }
    assert_raises(ArgumentError) { decisions.choose!(1,:connect) }
    decision=decisions.choose!(1,:keep_separate)
    assert_equal :keep_separate,decision[:choice]
    assert_equal :keep_separate,decisions.validate!(allow_native_connections:true).first[:choice]
    replayed=TopologyReviewSession.apply_decisions(review,decisions.snapshot)
    assert_equal 'keep_separate',replayed[:decisions].first[:decision]
  end

  def test_spatial_issues_require_keep_separate_and_reject_connect
    records=spatial_crossing_records
    review=TopologyReviewSession.capture(records,source: :vector_import)
    analysis=TopologyReviewSession.analysis(records)
    decisions=JunctionDecisions.new(analysis,stable_issues:review[:issues])
    assert_raises(ArgumentError) { decisions.choose!(1,:connect) }
    decision=decisions.choose!(1,:keep_separate)
    assert_equal review[:issues].first[:issue_id],decision[:issue_id]
    assert_equal :keep_separate,decisions.validate!(allow_native_connections:true).first[:choice]
  end

  def test_explicit_decision_is_audited_and_unknown_issue_is_rejected
    session=TopologyReviewSession.capture(crossing_records,source: :vector_import)
    id=session[:issues].first[:issue_id]
    approved=TopologyReviewSession.approve(session,[id],actor:'operator')
    assert_equal 'explicitly_approved_for_followup',approved[:decisions].first[:decision]
    assert_equal false,approved[:decisions].first[:geometry_changed]
    assert_raises(ArgumentError) { TopologyReviewSession.approve(session,['missing']) }
  end

  def test_planar_adjacent_backtrack_is_reported_as_self_intersection
    records=[{points:[[0.0,0.0,0.0],[10.0,0.0,0.0],[5.0,0.0,0.0]]}]
    result=TopologyReview.analyze(records)
    assert_equal 1,result[:issues].length
    assert_equal :self_intersection,result[:issues].first[:type]
  end

  def test_planar_long_near_parallel_segments_do_not_fake_collinear_overlap
    records=[
      {points:[[0.0,0.0,0.0],[1_000_000_000_000.0,0.0,0.0]]},
      {points:[[0.0,0.0,0.0],[1_000_000_000_000.0,0.5,0.0]]}
    ]
    result=TopologyReview.analyze(records)
    refute result[:issues].any? { |issue| issue[:type]==:collinear_overlap }
    assert_equal :aligned_endpoints_not_welded,result[:issues].first[:type]
  end

  def test_planar_long_near_parallel_segments_still_detect_interior_crossing
    records=[
      {points:[[0.0,0.0,0.0],[1_000_000_000.0,0.0,0.0]]},
      {points:[[0.0,1.0,0.0],[1_000_000_000.0,-1.0,0.0]]}
    ]
    result=TopologyReview.analyze(records)
    assert_equal 1,result[:issues].length
    assert_equal :crossing,result[:issues].first[:type]
  end

  def test_planar_adjacent_forward_segments_are_not_a_self_intersection
    records=[{points:[[0.0,0.0,0.0],[10.0,0.0,0.0],[20.0,0.0,0.0]]}]
    result=TopologyReview.analyze(records)
    assert_empty result[:issues]
  end

  def test_invalid_or_empty_inputs_never_claim_complete_review
    empty=TopologyReviewSession.capture([],source: :vector_import)
    assert_equal :empty,empty[:status]
    refute empty[:complete]
    malformed=TopologyReviewSession.capture([{points:[[0,0,0]]}],source: :vector_import)
    assert_equal :blocked,malformed[:status]
    refute malformed[:complete]
  end
end
