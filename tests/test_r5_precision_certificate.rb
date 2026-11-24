# frozen_string_literal: true
require 'minitest/autorun'
$LOAD_PATH.unshift(File.expand_path('../lines_to_arcs_3_vectorp1_round3_geom_test/lib', __dir__))
require 'lines_to_arcs3/precision_certificate'

class R5PrecisionCertificateTest < Minitest::Test
  P = LinesToArcs3::PrecisionCertificate
  def cal(ref:100.0, uncertain:0.2, mode:'two_point_mm')
    {'mode'=>mode, 'reference'=>{'known_distance_mm'=>ref}, 'scale_uncertainty_mm'=>uncertain}
  end

  def test_reference_uncertainty_is_accumulated_and_exceeds_geometry_budget
    c=P.build(calibration:cal,points_mm:[[200,0,0]],geometry_bound_mm:0.02)
    assert_in_delta 0.4,c['reference_scale_error_bound_mm'],1e-12
    assert_in_delta 0.42,c['known_combined_error_bound_mm'],1e-12
    assert c['geometry_gate_passed']
    refute c['known_combined_gate_passed']
    refute c['physical_total_error_certified']
  end

  def test_unknown_reference_uncertainty_does_not_become_zero
    c=P.build(calibration:cal(uncertain:nil),points_mm:[[200,0,0]],geometry_bound_mm:0.02)
    assert_nil c['reference_scale_error_bound_mm']
    assert_nil c['known_combined_gate_passed']
    assert_includes c['incomplete_evidence'],'scale_reference_bound_unknown'
  end

  def test_zero_reference_uncertainty_still_does_not_certify_physical_source
    c=P.build(calibration:cal(uncertain:0.0),points_mm:[[200,0,0]],geometry_bound_mm:0.02)
    assert_in_delta 0.0,c['reference_scale_error_bound_mm'],1e-12
    assert c['known_combined_gate_passed']
    refute c['physical_total_error_certified']
  end

  def test_declared_source_units_do_not_verify_plotting_scale
    c=P.build(calibration:{'mode'=>'source_unit_mm','source_unit'=>'mm','scale_uncertainty_mm'=>0.0},
              points_mm:[[20,10,0]],geometry_bound_mm:0.03)
    assert_nil c['reference_scale_error_bound_mm']
    assert_nil c['known_combined_gate_passed']
  end

  def test_uncalibrated_pixel_is_never_physical
    c=P.build(calibration:{mode: :pixel_only},points_mm:[[100,80,0]],geometry_bound_mm:nil,source_kind: :raster)
    refute c['geometry_gate_passed']
    assert_nil c['known_combined_error_bound_mm']
    assert_includes c['incomplete_evidence'],'raster_localization_uncertainty_unknown'
  end

  def test_page_width_uncertainty_propagates_at_far_coordinate
    c=P.build(calibration:{'mode'=>'page_width_mm','reference'=>{'page_width_mm'=>200.0},'scale_uncertainty_mm'=>0.1},
              points_mm:[[-300.0,-400.0,0]],geometry_bound_mm:0.07)
    assert_in_delta 0.25,c['reference_scale_error_bound_mm'],1e-12
    assert_in_delta 0.32,c['known_combined_error_bound_mm'],1e-12
  end

  def test_use_diagonal_distance_not_single_coordinate
    c=P.build(calibration:cal(ref:100,uncertain:1),points_mm:[[30,40,0],[-90,120,0]],geometry_bound_mm:0.0)
    assert_in_delta 150,c['maximum_source_coordinate_radius_mm'],1e-12
    assert_in_delta 1.5,c['reference_scale_error_bound_mm'],1e-12
  end

  def test_symbol_image_calibration_fields
    c=P.build(calibration:{mode: :image_width_mm,reference_width_mm:250.0,uncertainty_mm:0.5},
              points_mm:[[100,0,0]],geometry_bound_mm:0.05,source_kind: :raster)
    assert_in_delta 0.2,c['reference_scale_error_bound_mm'],1e-12
    assert_in_delta 0.25,c['known_combined_error_bound_mm'],1e-12
  end

  def test_fixed_010mm_gate_is_not_relaxed
    c=P.build(calibration:cal(ref:100,uncertain:0),points_mm:[[10,10]],geometry_bound_mm:0.10)
    assert c['geometry_gate_passed']
    assert c['known_combined_gate_passed']
    d=P.build(calibration:cal(ref:100,uncertain:0),points_mm:[[10,10]],geometry_bound_mm:0.10000001)
    refute d['geometry_gate_passed']
  end

  def test_invalid_bounds_and_uncertainties_are_rejected
    [-1,Float::NAN,Float::INFINITY,'0.0',true].each do |bad|
      assert_raises(ArgumentError){P.build(calibration:cal,points_mm:[[1,2]],geometry_bound_mm:bad)}
      assert_raises(ArgumentError){P.build(calibration:cal(uncertain:bad),points_mm:[[1,2]],geometry_bound_mm:0.01)}
    end
  end

  def test_nonfinite_coordinates_or_empty_geometry_are_rejected
    assert_raises(ArgumentError){P.build(calibration:cal,points_mm:[[Float::INFINITY,3]],geometry_bound_mm:0.0)}
    assert_raises(ArgumentError){P.build(calibration:cal,points_mm:[[1.0e308,1.0e308]],geometry_bound_mm:0.0)}
    assert_raises(ArgumentError){P.build(calibration:cal,points_mm:[],geometry_bound_mm:0.0)}
  end
end
