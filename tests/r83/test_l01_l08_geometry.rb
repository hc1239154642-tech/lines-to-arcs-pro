# frozen_string_literal: true
require 'minitest/autorun'
require 'lines_to_arcs3/hybrid_engine'

class L01L08GeometryTest < Minitest::Test
  include LinesToArcs3

  def engine
    @engine ||= HybridEngine.new(enable_helix: false, enable_spline: false)
  end

  def circle_points(radius:, sweep:, segments:, closed: false, tilted: false, noise: 0.0, uneven: false)
    count = closed ? segments : segments + 1
    points = (0...count).map do |i|
      t = i.to_f / segments
      t += 0.18 * Math.sin(Math::PI * t) / segments if uneven
      angle = sweep * t
      x = radius * Math.cos(angle)
      y = radius * Math.sin(angle)
      z = 0.0
      if tilted
        y, z = y * Math.cos(0.63), y * Math.sin(0.63)
      end
      [x + noise * Math.sin(angle * 7.3), y + noise * Math.cos(angle * 5.1), z]
    end
    points << points.first.dup if closed
    points
  end

  def test_l01_equal_chord_perpendicular_bisector_finds_open_arc
    result = engine.fit(circle_points(radius: 1000, sweep: Math::PI / 2, segments: 64))
    assert result[:accepted], result.inspect
    assert_equal :arc, result[:model_type]
    assert_equal :equal_chord_bidirectional_perpendicular_bisectors, result[:algorithm]
    assert_in_delta 1000.0, result[:radius], 1.0e-5
    assert_operator result[:max_error], :<=, 0.10
  end

  def test_l02_bidirectional_trace_has_stable_center_consensus
    points = circle_points(radius: 1000, sweep: 3 * Math::PI / 2, segments: 192)
    result = EqualChordArcFit.fit(points)
    assert result && result[:accepted]
    assert_operator result[:local_center_spread_mm], :<=, 1.0e-6
    assert_in_delta result[:sweep], result[:accumulated_turn_rad], 1.0e-5
  end

  def test_l03_unequal_chords_fall_through_to_general_circle_fitter
    points = circle_points(radius: 1000, sweep: Math::PI, segments: 160, uneven: true)
    refute EqualChordArcFit.fit(points)
    result = engine.fit(points)
    assert result[:accepted], result.inspect
    assert_equal :arc, result[:model_type]
    assert_operator result[:max_error], :<=, 0.10
  end

  def test_l04_turn_direction_and_total_sweep_are_consistent
    points = circle_points(radius: 1000, sweep: 3 * Math::PI / 2, segments: 192)
    result = EqualChordArcFit.fit(points)
    assert result && result[:accepted]
    assert_in_delta 3 * Math::PI / 2, result[:sweep], 1.0e-5
    assert_in_delta result[:sweep], result[:accumulated_turn_rad], 1.0e-5
  end

  def test_l05_open_arc_endpoints_are_locked_to_source_vertices
    points = circle_points(radius: 1000, sweep: 2 * Math::PI / 3, segments: 96)
    result = EqualChordArcFit.fit(points)
    assert result && result[:accepted]
    assert_equal points.first, result[:start_point]
    assert_equal points.last, result[:end_point]
    assert result[:endpoint_locked]
  end

  def test_l06_full_circle_and_independent_arc_samples
    circle = engine.fit(circle_points(radius: 1000, sweep: 2 * Math::PI, segments: 256, closed: true))
    assert circle[:accepted], circle.inspect
    assert_equal :closed_circle, circle[:model_type]
    arc_a = engine.fit(circle_points(radius: 800, sweep: Math::PI / 2, segments: 64))
    arc_b = engine.fit(circle_points(radius: 1200, sweep: Math::PI, segments: 128))
    assert arc_a[:accepted] && arc_b[:accepted]
    refute_in_delta arc_a[:radius], arc_b[:radius], 10.0
  end

  def test_l06_tilted_plane_circle_is_recognized_as_spatial_arc
    result = engine.fit(circle_points(radius: 1000, sweep: Math::PI, segments: 128, tilted: true))
    assert result[:accepted], result.inspect
    assert_equal :arc, result[:model_type]
    assert_operator result[:max_error], :<=, 0.10
  end

  def test_l07_native_builder_retains_total_budget_and_readback_gates
    root = File.expand_path('../../r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test/integration', __dir__)
    builder = File.read(File.join(root, 'sketchup_builder.rb'), encoding: 'UTF-8')
    integrity = File.read(File.join(root, 'geometry_integrity.rb'), encoding: 'UTF-8')
    assert_includes builder, 'validate_total_error_budget!'
    assert_includes builder, 'validate_native_arc_parameters!'
    assert_includes builder, 'assert_curve_chain_topology!'
    assert_includes builder, 'replace_batch_transactionally'
    assert_includes integrity, 'verify_protected!'
    assert_includes integrity, 'snapshot_context'
  end

  def test_l08_25_point_input_and_strict_tolerance_rejection
    line = Array.new(25) { |i| [i * 10.0, 0.0, 0.0] }
    line_result = engine.fit(line)
    assert line_result[:accepted], line_result.inspect
    assert_equal :line, line_result[:model_type]
    assert_equal 25, line_result[:source_point_count]
    under_sampled = circle_points(radius: 1000, sweep: Math::PI / 2, segments: 32)
    rejected = engine.fit(under_sampled)
    refute rejected[:accepted], '0.10 mm gate must not be relaxed to force an under-sampled arc through'
  end

  def test_noise_never_bypasses_the_shared_precision_certificate
    points = circle_points(radius: 1000, sweep: Math::PI / 2, segments: 128, noise: 0.02)
    result = engine.fit(points)
    if result[:accepted]
      assert result[:source_fit_certificate]
      assert_operator result[:source_fit_certificate][:max_bound_mm], :<=, 0.10
    else
      refute_equal :invalid_input, result[:reason]
    end
  end
end
