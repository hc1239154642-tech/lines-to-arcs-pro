# frozen_string_literal: true
require 'minitest/autorun'
require 'json'
require_relative '../r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test/lib/lines_to_arcs3/vector_paths'

class VectorPathsTest < Minitest::Test
  def setup
    @data=JSON.parse(File.read(File.join(__dir__,'../fixtures/vector_known_circle.paths.json')))
    @cal=LinesToArcs3::VectorPaths.calibration(@data,mode: :page_width_mm,page_width_mm:200)
  end
  def test_fitted_native_closed_circle_and_line
    result=LinesToArcs3::VectorPaths.fit_strokes(@data,@cal)
    assert_equal 2,result.size
    assert_equal [:closed_circle,:line],result.map { |r| r[:fit][:model_type] }
    assert result.all? { |r| r[:fit][:accepted] }
    assert_in_delta 30,result[0][:fit][:radius],0.02
    assert_operator result[0][:vector_flatness_bound_mm],:<,0.0021
    assert_equal 0.0,result[1][:vector_flatness_bound_mm]
    assert_equal 2,result[1][:points].size
  end
  def test_native_open_arc_from_real_vector_pdf
    source=JSON.parse(File.read(File.join(__dir__,'../fixtures/vector_known_open_arc.paths.json')))
    cal=LinesToArcs3::VectorPaths.calibration(source,mode: :page_width_mm,page_width_mm:200)
    results=LinesToArcs3::VectorPaths.fit_strokes(source,cal)
    assert_equal 1,results.size
    arc=results[0]
    assert arc[:fit][:accepted]
    assert_equal :arc,arc[:fit][:model_type]
    assert_in_delta 20.0,arc[:fit][:radius],0.03
    assert_operator arc[:vector_flatness_bound_mm],:<,0.00201
    assert_operator arc[:fit][:max_error]+arc[:vector_flatness_bound_mm],:<,0.10
  end
  def test_adaptive_bezier_chord_bounds_against_dense_independent_sampling
    rng=Random.new(1147)
    30.times do
      controls=Array.new(4) { [rng.rand(-30.0..30.0),rng.rand(-30.0..30.0)] }
      out=[[controls[0][0],controls[0][1],0.0]]
      stats={max_bound_mm:0.0}
      LinesToArcs3::VectorPaths.flatten_cubic!(controls,out,0.005,0,stats)
      # Independent Bernstein evaluation: each cubic point must lie within
      # the conservative geometric envelope of the flattened chord chain.
      101.times do |i|
        t=i/100.0;u=1-t
        p=[0,1].map { |axis| u**3*controls[0][axis]+3*u*u*t*controls[1][axis]+3*u*t*t*controls[2][axis]+t**3*controls[3][axis] }
        d=out.each_cons(2).map { |a,b| LinesToArcs3::VectorPaths.point_segment_distance(p,a,b) }.min
        assert_operator d,:<=,stats[:max_bound_mm]+1e-8
      end
    end
  end
  def test_twolabeledpoints_and_orientation_consistent
    c=LinesToArcs3::VectorPaths.calibration(@data,mode: :two_point_mm,point_a:[0,0],
      point_b:[@data['page_width_pt'],0],reference_distance_mm:200)
    assert_in_delta @cal['mm_per_pt'],c['mm_per_pt'],1e-10
    a=LinesToArcs3::VectorPaths.model_point([0,0],c)
    b=LinesToArcs3::VectorPaths.model_point([0,@data['page_height_pt']],c)
    assert_in_delta 200,a[1],1e-7
    assert_in_delta 0,b[1],1e-7
  end
  def test_calibration_rejections
    assert_raises(ArgumentError) { LinesToArcs3::VectorPaths.calibration(@data,mode: :two_point_mm,point_a:[1,1],point_b:[1,1],reference_distance_mm:10) }
    assert_raises(ArgumentError) { LinesToArcs3::VectorPaths.calibration(@data,mode: :page_width_mm,page_width_mm:0) }
    assert_raises(ArgumentError) { LinesToArcs3::VectorPaths.calibration(@data,mode: :page_width_mm,page_width_mm:-10) }
    assert_raises(ArgumentError) { LinesToArcs3::VectorPaths.calibration(@data,mode: :two_point_mm,point_a:[0,0],point_b:[1,0],reference_distance_mm:-1) }
    assert_raises(ArgumentError) { LinesToArcs3::VectorPaths.calibration(@data,mode: :page_width_mm,page_width_mm:100,uncertainty_mm:-1) }
  end
  def test_uncalibrated_never_claims_physical_accuracy
    c=LinesToArcs3::VectorPaths.calibration(@data,mode: :pdf_points_only)
    refute c['physically_calibrated']
    assert_equal 'arbitrary_pdf_point',c['units']
  end
  def test_bad_payload_and_disconnected_path
    assert_raises(ArgumentError) { LinesToArcs3::VectorPaths.validate_payload!({}) }
    broken=Marshal.load(Marshal.dump(@data))
    broken['strokes'][1]['segments'] << {'type'=>'line','p'=>[[100,100],[150,150]]}
    assert_raises(ArgumentError) { LinesToArcs3::VectorPaths.fit_strokes(broken,@cal) }
  end
  def test_no_fictitious_circle_for_polyline_square
    data=Marshal.load(Marshal.dump(@data))
    data['strokes']=[{'segments'=>[{'type'=>'line','p'=>[[1,1],[5,1]]},
      {'type'=>'line','p'=>[[5,1],[5,5]]},
      {'type'=>'line','p'=>[[5,5],[1,5]]},
      {'type'=>'line','p'=>[[1,5],[1,1]]}], 'closed'=>true,'source_path'=>0,'subpath'=>0}]
    fit=LinesToArcs3::VectorPaths.fit_strokes(data,@cal)[0][:fit]
    refute fit[:accepted] && fit[:model_type]==:closed_circle
  end
  def test_cubic_bound_refuses_outlier_recursion
    out=[];stats={max_bound_mm:0.0}
    assert_raises(ArgumentError) do
      LinesToArcs3::VectorPaths.flatten_cubic!([[0,0],[100,100],[-100,100],[0,0]],out,1e-20,18,stats)
    end
  end
  def test_extreme_scale_fails
    assert_raises(ArgumentError) { LinesToArcs3::VectorPaths.calibration(@data,mode: :page_width_mm,page_width_mm:1e20) }
  end
end
