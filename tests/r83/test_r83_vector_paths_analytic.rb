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
          entity: 'ARC')
    {
      'type' => 'circular_arc', 'center' => center,
      'rx' => radius, 'ry' => radius, 'rotation_rad' => 0.0,
      'start_rad' => Math.atan2(start_point[1]-center[1], start_point[0]-center[0]), 'sweep_rad' => sweep,
      'p' => [start_point, end_point],
      'source_entity_handle' => handle,
      'source_entity_type' => entity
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
      arc(start_point: [10.0, 10.0], end_point: [0.0, 0.0], sweep: -Math::PI / 2.0, handle: '30', entity: 'CIRCLE'),
      arc(start_point: [0.0, 0.0], end_point: [-10.0, 10.0], sweep: -Math::PI / 2.0, handle: '30', entity: 'CIRCLE'),
      arc(start_point: [-10.0, 10.0], end_point: [0.0, 20.0], sweep: -Math::PI / 2.0, handle: '30', entity: 'CIRCLE'),
      arc(start_point: [0.0, 20.0], end_point: [10.0, 10.0], sweep: -Math::PI / 2.0, handle: '30', entity: 'CIRCLE')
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
      'source_entity_handle' => '40', 'source_entity_type' => 'LWPOLYLINE'
    }
    arc_segment = arc(center: [0.0, 10.0], radius: 10.0,
                      start_point: [10.0, 10.0], end_point: [0.0, 0.0],
                      sweep: -Math::PI / 2.0, handle: '40', entity: 'LWPOLYLINE')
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
               'source_entity_handle' => '41', 'source_entity_type' => 'LWPOLYLINE' }
    arc_a = arc(center: [0.0, 10.0], start_point: [10.0, 10.0],
                end_point: [0.0, 0.0], sweep: -Math::PI / 2.0,
                handle: '41', entity: 'LWPOLYLINE')
    line_b = { 'type' => 'line', 'p' => [[0.0, 0.0], [-10.0, 0.0]],
               'source_entity_handle' => '41', 'source_entity_type' => 'LWPOLYLINE' }
    arc_b = arc(center: [-10.0, 10.0], start_point: [-10.0, 0.0],
                end_point: [-20.0, 10.0], sweep: -Math::PI / 2.0,
                handle: '41', entity: 'LWPOLYLINE')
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
