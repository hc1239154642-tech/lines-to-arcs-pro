# frozen_string_literal: true
require 'minitest/autorun'
require 'lines_to_arcs3/vector_paths'

class R83VectorPathsAnalyticTest < Minitest::Test
  include LinesToArcs3

  def payload(segments, closed: false)
    {
      'schema' => 'lta-vector-paths-v1',
      'pdf_sha256' => 'a' * 64,
      'page_width_pt' => 20.0,
      'page_height_pt' => 20.0,
      'source_format' => 'dxf',
      'strokes' => [{
        'source_path' => 1, 'source_handle' => '2A',
        'source_entity_type' => 'CIRCLE', 'closed' => closed,
        'segments' => segments
      }]
    }
  end

  def arc(center: [0.0, 10.0], radius: 10.0, start_point: [10.0, 10.0],
          end_point: [0.0, 0.0], sweep: -Math::PI / 2.0, handle: '2A',
          entity: 'ARC', index: 0)
    {
      'type' => 'circular_arc', 'center' => center,
      'rx' => radius, 'ry' => radius, 'rotation_rad' => 0.0,
      'start_rad' => Math.atan2(start_point[1]-center[1], start_point[0]-center[0]), 'sweep_rad' => sweep,
      'p' => [start_point, end_point],
      'source_entity_handle' => handle,
      'source_entity_type' => entity,
      'source_entity_segment_index' => index,
      'source_geometry' => {
        'source_segment_type' => 'circular_arc', 'p' => [start_point, end_point],
        'center' => center, 'rx' => radius, 'ry' => radius,
        'rotation_rad' => 0.0, 'start_rad' => Math.atan2(start_point[1]-center[1],start_point[0]-center[0]),
        'sweep_rad' => sweep
      }
    }
  end

  def calibration(data)
    VectorPaths.calibration(data, mode: :source_unit_mm, source_unit: 'mm')
  end

  def test_dxf_arc_keeps_exact_analytic_parameters_without_hybrid_refit
    data = payload([arc])
    record = VectorPaths.fit_strokes(data, calibration(data)).first
    fit = record.fetch(:fit)
    assert fit[:accepted], fit.inspect
    assert_equal :arc, fit[:model_type]
    assert_equal :dxf_analytic_circle_exact, fit[:algorithm]
    assert_in_delta 10.0, fit[:radius], 1.0e-10
    assert_in_delta Math::PI / 2.0, fit[:sweep], 1.0e-10
    assert_equal [0.0, 0.0, 1.0], fit[:normal]
    assert_in_delta 0.0, fit[:max_error], 0.0
    assert_in_delta 0.0, record[:vector_flatness_bound_mm], 0.0
    assert_operator record[:preview_sampling_bound_mm], :>, 0.0
    assert_equal ['2A'], fit[:source_entity_handles]
  end

  def test_clockwise_bulge_arc_reverses_normal_but_preserves_endpoint_lock
    segment = arc(start_point: [10.0, 10.0], end_point: [0.0, 20.0],
                  sweep: Math::PI / 2.0, handle: '2B', entity: 'LWPOLYLINE')
    data = payload([segment])
    fit = VectorPaths.fit_strokes(data, calibration(data)).first.fetch(:fit)
    assert fit[:accepted], fit.inspect
    assert_equal :arc, fit[:model_type]
    assert_equal [0.0, 0.0, -1.0], fit[:normal]
    assert_in_delta Math::PI / 2.0, fit[:sweep], 1.0e-10
    assert fit[:endpoint_locked]
  end

  def test_four_quadrant_circle_is_one_exact_native_circle_candidate
    segments = [
      arc(start_point: [10.0, 10.0], end_point: [0.0, 0.0], sweep: -Math::PI / 2.0, handle: '30', entity: 'CIRCLE', index: 0),
      arc(start_point: [0.0, 0.0], end_point: [-10.0, 10.0], sweep: -Math::PI / 2.0, handle: '30', entity: 'CIRCLE', index: 1),
      arc(start_point: [-10.0, 10.0], end_point: [0.0, 20.0], sweep: -Math::PI / 2.0, handle: '30', entity: 'CIRCLE', index: 2),
      arc(start_point: [0.0, 20.0], end_point: [10.0, 10.0], sweep: -Math::PI / 2.0, handle: '30', entity: 'CIRCLE', index: 3)
    ]
    data = payload(segments, closed: true)
    record = VectorPaths.fit_strokes(data, calibration(data)).first
    fit = record.fetch(:fit)
    assert fit[:accepted], fit.inspect
    assert_equal :closed_circle, fit[:model_type]
    assert_equal :dxf_analytic_circle_exact, fit[:algorithm]
    assert_in_delta 2.0 * Math::PI, fit[:sweep], 1.0e-10
    assert_equal ['30'], fit[:source_entity_handles]
    assert_in_delta 0.0, record[:vector_flatness_bound_mm], 0.0
  end

  def test_disconnected_analytic_segments_are_rejected_not_re_fitted
    segments = [arc, arc(start_point: [0.0, 1.0], end_point: [-10.0, 10.0],
                         sweep: -Math::PI / 2.0, handle: '2B')]
    data = payload(segments)
    assert_raises(ArgumentError) { VectorPaths.fit_strokes(data, calibration(data)) }
  end

  def test_mixed_center_or_non_circular_parameters_are_rejected
    bad = arc(center: [1.0, 10.0])
    data = payload([arc, bad])
    assert_raises(ArgumentError) { VectorPaths.fit_strokes(data, calibration(data)) }

    bad_radius = arc(radius: 9.0)
    data = payload([bad_radius])
    assert_raises(ArgumentError) { VectorPaths.fit_strokes(data, calibration(data)) }
  end


  def test_mixed_dxf_line_and_bulge_path_preserves_native_segments
    line = {
      'type' => 'line', 'p' => [[0.0, 10.0], [10.0, 10.0]],
      'source_entity_handle' => '40', 'source_entity_type' => 'LWPOLYLINE',
      'source_entity_segment_index' => 0,
      'source_geometry' => {'source_segment_type'=>'line','p'=>[[0.0,10.0],[10.0,10.0]],'source_vertex_index'=>0}
    }
    arc_segment = arc(center: [0.0, 10.0], radius: 10.0,
                      start_point: [10.0, 10.0], end_point: [0.0, 0.0],
                      sweep: -Math::PI / 2.0, handle: '40', entity: 'LWPOLYLINE', index: 1)
    data = payload([line, arc_segment])
    record = VectorPaths.fit_strokes(data, calibration(data)).first
    fit = record.fetch(:fit)
    assert fit[:accepted], fit.inspect
    assert_equal :composite, fit[:model_type]
    assert_equal :dxf_analytic_composite_exact, fit[:algorithm]
    assert_equal [:line, :arc], fit[:segments].map { |part| part[:model_type] }
    assert_equal ['40'], fit[:source_entity_handles]
    assert_in_delta 0.0, record[:vector_flatness_bound_mm], 0.0
    assert_operator record[:preview_sampling_bound_mm], :>, 0.0
    assert_in_delta 10.0, fit[:segments][1][:radius], 1.0e-10
  end

  def test_mixed_dxf_path_with_two_circle_runs_preserves_each_arc
    line_a = { 'type' => 'line', 'p' => [[0.0, 10.0], [10.0, 10.0]],
               'source_entity_handle' => '41', 'source_entity_type' => 'LWPOLYLINE',
               'source_entity_segment_index' => 0,
               'source_geometry' => {'source_segment_type'=>'line','p'=>[[0.0,10.0],[10.0,10.0]]} }
    arc_a = arc(center: [0.0, 10.0], start_point: [10.0, 10.0],
                end_point: [0.0, 0.0], sweep: -Math::PI / 2.0,
                handle: '41', entity: 'LWPOLYLINE', index: 1)
    line_b = { 'type' => 'line', 'p' => [[0.0, 0.0], [-10.0, 0.0]],
               'source_entity_handle' => '41', 'source_entity_type' => 'LWPOLYLINE',
               'source_entity_segment_index' => 2,
               'source_geometry' => {'source_segment_type'=>'line','p'=>[[0.0,0.0],[-10.0,0.0]]} }
    arc_b = arc(center: [-10.0, 10.0], start_point: [-10.0, 0.0],
                end_point: [-20.0, 10.0], sweep: -Math::PI / 2.0,
                handle: '41', entity: 'LWPOLYLINE', index: 3)
    data = payload([line_a, arc_a, line_b, arc_b])
    fit = VectorPaths.fit_strokes(data, calibration(data)).first.fetch(:fit)
    assert fit[:accepted], fit.inspect
    assert_equal :composite, fit[:model_type]
    assert_equal [:line, :arc, :line, :arc], fit[:segments].map { |part| part[:model_type] }
    assert_equal 2, fit[:segments].count { |part| part[:model_type] == :arc }
  end

  def test_mixed_dxf_disconnected_segments_fail_closed
    line = { 'type' => 'line', 'p' => [[0.0, 10.0], [10.0, 10.0]] }
    bad_arc = arc(center: [0.0, 10.0], start_point: [11.0, 10.0],
                  end_point: [0.0, 0.0], sweep: -Math::PI / 2.0)
    data = payload([line, bad_arc])
    assert_raises(ArgumentError) { VectorPaths.fit_strokes(data, calibration(data)) }
  end


  def test_dxf_single_line_keeps_exact_source_segment_to_edge_mapping
    segment={'type'=>'line','p'=>[[0.0,0.0],[20.0,0.0]],
      'source_entity_handle'=>'50','source_entity_type'=>'LINE',
      'source_entity_segment_index'=>0,
      'source_geometry'=>{'source_segment_type'=>'line','p'=>[[100.0,200.0],[120.0,200.0]]}}
    data=payload([segment])
    record=VectorPaths.fit_strokes(data,calibration(data)).first
    fit=record.fetch(:fit)
    assert fit[:accepted],fit.inspect
    assert_equal :line,fit[:model_type]
    assert_equal :dxf_analytic_line_exact,fit[:algorithm]
    refs=fit.fetch(:source_entity_segments)
    assert_equal 1,refs.length
    assert_equal '50',refs.first[:source_entity_handle]
    assert_equal [[100.0,200.0],[120.0,200.0]],refs.first[:source_geometry]['p']
    mapping=VectorPaths.source_segment_output_map(fit,[[501]])
    assert_equal 1,mapping.length
    assert_equal [501],mapping.first[:output_edge_persistent_ids]
    assert_equal 'exact_dxf_line_segment',mapping.first[:mapping_scope]
  end

  def test_all_line_lwpolyline_preserves_each_source_segment_as_native_composite
    segments=[
      {'type'=>'line','p'=>[[0.0,0.0],[10.0,0.0]],'source_entity_handle'=>'51',
       'source_entity_type'=>'LWPOLYLINE','source_entity_segment_index'=>0,
       'source_geometry'=>{'source_segment_type'=>'line','p'=>[[0.0,0.0],[10.0,0.0]]}},
      {'type'=>'line','p'=>[[10.0,0.0],[10.0,10.0]],'source_entity_handle'=>'51',
       'source_entity_type'=>'LWPOLYLINE','source_entity_segment_index'=>1,
       'source_geometry'=>{'source_segment_type'=>'line','p'=>[[10.0,0.0],[10.0,10.0]]}}
    ]
    data=payload(segments)
    fit=VectorPaths.fit_strokes(data,calibration(data)).first.fetch(:fit)
    assert fit[:accepted],fit.inspect
    assert_equal :composite,fit[:model_type]
    assert_equal [:line,:line],fit[:segments].map { |item| item[:model_type] }
    assert_equal [0,1],fit[:source_entity_segments].map { |item| item[:source_entity_segment_index] }
    mapping=VectorPaths.source_segment_output_map(fit,[[601],[602]])
    assert_equal [[601],[602]],mapping.map { |item| item[:output_edge_persistent_ids] }
    assert mapping.all? { |item| item[:mapping_scope]=='exact_dxf_line_segment' }
  end

  def test_mixed_composite_maps_each_source_segment_to_its_own_native_component
    line={ 'type'=>'line','p'=>[[0.0,10.0],[10.0,10.0]],
      'source_entity_handle'=>'52','source_entity_type'=>'LWPOLYLINE',
      'source_entity_segment_index'=>0,
      'source_geometry'=>{'source_segment_type'=>'line','p'=>[[0.0,10.0],[10.0,10.0]]} }
    arc_segment=arc(center:[0.0,10.0],radius:10.0,start_point:[10.0,10.0],
      end_point:[0.0,0.0],sweep:-Math::PI/2.0,handle:'52',entity:'LWPOLYLINE',index:1)
    data=payload([line,arc_segment])
    fit=VectorPaths.fit_strokes(data,calibration(data)).first.fetch(:fit)
    mapping=VectorPaths.source_segment_output_map(fit,[[701],[702,703,704]])
    assert_equal [0,1],mapping.map { |item| item[:source_entity_segment_index] }
    assert_equal [[701],[702,703,704]],mapping.map { |item| item[:output_edge_persistent_ids] }
    assert_equal 'exact_dxf_line_segment',mapping[0][:mapping_scope]
    assert_equal 'analytic_curve_component',mapping[1][:mapping_scope]
  end

  def test_circle_quadrant_source_segments_share_one_arc_component_mapping
    segments=[
      arc(start_point:[10.0,10.0],end_point:[0.0,0.0],sweep:-Math::PI/2.0,handle:'53',entity:'CIRCLE',index:0),
      arc(start_point:[0.0,0.0],end_point:[-10.0,10.0],sweep:-Math::PI/2.0,handle:'53',entity:'CIRCLE',index:1),
      arc(start_point:[-10.0,10.0],end_point:[0.0,20.0],sweep:-Math::PI/2.0,handle:'53',entity:'CIRCLE',index:2),
      arc(start_point:[0.0,20.0],end_point:[10.0,10.0],sweep:-Math::PI/2.0,handle:'53',entity:'CIRCLE',index:3)
    ]
    data=payload(segments,closed:true)
    fit=VectorPaths.fit_strokes(data,calibration(data)).first.fetch(:fit)
    ids=(801..812).to_a
    mapping=VectorPaths.source_segment_output_map(fit,[ids])
    assert_equal [0,1,2,3],mapping.map { |item| item[:source_entity_segment_index] }
    assert mapping.all? { |item| item[:output_edge_persistent_ids]==ids }
    assert mapping.all? { |item| item[:mapping_scope]=='analytic_curve_component' }
  end

  def test_same_dxf_handle_in_different_documents_does_not_collide
    first={model_type: :line,source_entity_segments:[{
      source_document_sha256:'a'*64,source_entity_handle:'60',source_entity_type:'LINE',
      source_entity_segment_index:0,source_geometry:{'p'=>[[0,0],[10,0]]}}]}
    second={model_type: :line,source_entity_segments:[{
      source_document_sha256:'b'*64,source_entity_handle:'60',source_entity_type:'LINE',
      source_entity_segment_index:0,source_geometry:{'p'=>[[0,0],[10,0]]}}]}
    fit={model_type: :composite,segments:[first,second]}
    mapping=VectorPaths.source_segment_output_map(fit,[[1001],[1002]])
    assert_equal 2,mapping.length
    assert_equal ['a'*64,'b'*64],mapping.map { |item| item[:source_document_sha256] }
    assert_equal [[1001],[1002]],mapping.map { |item| item[:output_edge_persistent_ids] }
  end

  def test_nonanalytic_dxf_fallback_is_explicitly_stroke_level_many_to_many
    ref={source_entity_handle:'55',source_entity_type:'LWPOLYLINE',
      source_entity_segment_index:2,source_geometry:{'source_segment_type'=>'cubic','p'=>[[0,0],[1,1]]}}
    fit={accepted:false,model_type: :freeform}
    mapping=VectorPaths.source_segment_output_map(fit,[[901,902,903]],fallback_refs:[ref])
    assert_equal 1,mapping.length
    assert_equal [901,902,903],mapping.first[:output_edge_persistent_ids]
    assert_equal 'source_stroke_fallback',mapping.first[:mapping_scope]
  end

  def test_source_segment_mapping_rejects_missing_or_invalid_output_ids
    segment={'type'=>'line','p'=>[[0.0,0.0],[10.0,0.0]],
      'source_entity_handle'=>'54','source_entity_type'=>'LINE','source_entity_segment_index'=>0,
      'source_geometry'=>{'source_segment_type'=>'line','p'=>[[0.0,0.0],[10.0,0.0]]}}
    data=payload([segment])
    fit=VectorPaths.fit_strokes(data,calibration(data)).first.fetch(:fit)
    assert_raises(ArgumentError) { VectorPaths.source_segment_output_map(fit,[[]]) }
    assert_raises(ArgumentError) { VectorPaths.source_segment_output_map(fit,[[-1]]) }
  end

  def test_legacy_elliptical_arc_still_uses_certified_sampling_path
    ellipse = {
      'type' => 'elliptical_arc', 'center' => [0.0, 10.0],
      'rx' => 10.0, 'ry' => 5.0, 'rotation_rad' => 0.0,
      'start_rad' => 0.0, 'sweep_rad' => -Math::PI / 2.0,
      'p' => [[10.0, 10.0], [0.0, 5.0]]
    }
    data = payload([ellipse])
    record = VectorPaths.fit_strokes(data, calibration(data)).first
    refute_equal :dxf_analytic_circle_exact, record[:fit][:algorithm]
    assert_operator record[:preview_sampling_bound_mm], :>, 0.0
  end
end
