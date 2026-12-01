# frozen_string_literal: true
require 'minitest/autorun'
require_relative '../lines_to_arcs_3_vectorp1_round3_geom_test/lib/lines_to_arcs3/hybrid_engine'

class HybridEnginePointInputTest < Minitest::Test
  Point3D = Struct.new(:x, :y, :z)
  LengthCoordinate = Struct.new(:inches) do
    def to_mm
      inches * 25.4
    end
  end

  def setup
    @engine = LinesToArcs3::HybridEngine.new(enable_helix: false, enable_spline: false)
  end

  def test_accepts_twenty_five_plain_coordinate_arrays
    points = Array.new(25) { |i| [i.to_f, 0.0, 0.0] }
    result = @engine.fit(points)
    assert result[:accepted], result.inspect
    assert_equal :line, result[:model_type]
    assert_equal 25, result[:source_point_count]
  end

  def test_normalizes_twenty_five_point3d_like_values
    points = Array.new(25) { |i| Point3D.new(i.to_f, 0.0, 0.0) }
    result = @engine.fit(points)
    assert result[:accepted], result.inspect
    assert_equal :line, result[:model_type]
    assert_equal 25, result[:source_point_count]
  end

  def test_mixed_array_and_point3d_inputs_are_normalized
    points = Array.new(25) do |i|
      i.even? ? [i.to_f, 0.0, 0.0] : Point3D.new(i.to_f, 0.0, 0.0)
    end
    result = @engine.fit(points)
    assert result[:accepted], result.inspect
    assert_equal 25, result[:source_point_count]
  end

  def test_point3d_length_coordinates_are_converted_from_inches_to_mm
    points = Array.new(25) do |i|
      inches = i.to_f
      Point3D.new(LengthCoordinate.new(inches), LengthCoordinate.new(0.0),
                  LengthCoordinate.new(0.0))
    end
    result = @engine.fit(points)
    assert result[:accepted], result.inspect
    assert_equal 25, result[:source_point_count]
    assert_in_delta 24.0 * 25.4, result[:end_point][0] - result[:start_point][0], 1.0e-8
  end

  def test_invalid_point_reports_exact_index_and_count
    points = Array.new(25) { |i| [i.to_f, 0.0, 0.0] }
    points[17] = Object.new
    result = @engine.fit(points)
    refute result[:accepted]
    assert_equal :invalid_input, result[:reason]
    assert_equal 25, result[:point_count]
    assert_match(/point\[17\]/, result[:detail])
  end

  def test_non_finite_coordinate_is_rejected_with_index
    points = Array.new(25) { |i| [i.to_f, 0.0, 0.0] }
    points[8] = [8.0, Float::NAN, 0.0]
    result = @engine.fit(points)
    refute result[:accepted]
    assert_equal :invalid_input, result[:reason]
    assert_match(/point\[8\]/, result[:detail])
  end
end
