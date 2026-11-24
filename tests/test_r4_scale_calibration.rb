# frozen_string_literal: true
require 'minitest/autorun'
$LOAD_PATH.unshift(File.expand_path('../lines_to_arcs_3_vectorp1_round3_geom_test/lib', __dir__))
require 'lines_to_arcs3/image_trace'
require 'lines_to_arcs3/vector_paths'

class R4ScaleCalibrationTest < Minitest::Test
  def test_a4_paper_calibration_isotropic_and_uncertainty_is_explicit
    c=LinesToArcs3::ImageTrace.calibration_metadata(source_width:2480,source_height:3508,mode: :paper_size_mm,paper_width_mm:210,paper_height_mm:297,uncertainty_mm:0.2)
    sx=210.0/2480; sy=297.0/3508
    assert_in_delta Math.sqrt(sx*sy),c[:model_units_per_pixel],1e-12
    assert_in_delta sx,c[:paper_scale_x_mm_per_pixel],1e-12
    assert_in_delta sy,c[:paper_scale_y_mm_per_pixel],1e-12
    assert c[:physically_calibrated]
    assert_operator c[:paper_aspect_error_ratio],:<=,0.005
    assert_in_delta 0.2/2480.0,c[:scale_uncertainty_mm_per_pixel],1e-12
  end

  def test_a3_landscape_custom_and_aspect_rejection
    c=LinesToArcs3::ImageTrace.calibration_metadata(source_width:4200,source_height:2970,mode: :paper_size_mm,paper_width_mm:420,paper_height_mm:297)
    assert_in_delta 0.1,c[:model_units_per_pixel],1e-12
    assert_raises(ArgumentError){LinesToArcs3::ImageTrace.calibration_metadata(source_width:2480,source_height:3300,mode: :paper_size_mm,paper_width_mm:210,paper_height_mm:297)}
    assert_raises(ArgumentError){LinesToArcs3::ImageTrace.calibration_metadata(source_width:2480,mode: :paper_size_mm,paper_width_mm:210,paper_height_mm:297)}
    assert_raises(ArgumentError){LinesToArcs3::ImageTrace.calibration_metadata(source_width:2480,source_height:3508,mode: :paper_size_mm,paper_width_mm:210)}
  end

  def test_two_point_bounds_and_positive_distance
    c=LinesToArcs3::ImageTrace.calibration_metadata(source_width:1000,source_height:800,mode: :two_point_mm,point_a:[10,20],point_b:[110,20],distance_mm:50)
    assert_in_delta 0.5,c[:model_units_per_pixel],1e-12
    assert_raises(ArgumentError){LinesToArcs3::ImageTrace.calibration_metadata(source_width:1000,source_height:800,mode: :two_point_mm,point_a:[10,20],point_b:[110,820],distance_mm:50)}
    assert_raises(ArgumentError){LinesToArcs3::ImageTrace.calibration_metadata(source_width:1000,source_height:800,mode: :two_point_mm,point_a:[10,20],point_b:[10,20],distance_mm:50)}
  end

  def test_width_mode_has_no_implicit_physical_default
    assert_raises(ArgumentError){LinesToArcs3::ImageTrace.calibration_metadata(source_width:1000,mode: :image_width_mm,real_width_mm:nil)}
    c=LinesToArcs3::ImageTrace.calibration_metadata(source_width:1000,mode: :image_width_mm,real_width_mm:200)
    assert_in_delta 0.2,c[:model_units_per_pixel],1e-12
  end

  def test_pixel_only_is_not_physical
    c=LinesToArcs3::ImageTrace.calibration_metadata(source_width:1000,mode: :pixel_only)
    refute c[:physically_calibrated]
    assert_equal :uncalibrated_pixel,c[:units]
    assert_raises(ArgumentError){LinesToArcs3::ImageTrace.calibration_metadata(source_width:1000,mode: :pixel_only,uncertainty_mm:0.0)}
  end

  def test_model_points_use_isotropic_scale_and_pixel_centers
    c=LinesToArcs3::ImageTrace.calibration_metadata(source_width:4200,source_height:2970,mode: :paper_size_mm,paper_width_mm:420,paper_height_mm:297)
    pts=LinesToArcs3::ImageTrace.model_points({pixels:[[0,0],[4199,2969]]},source_width:4200,source_height:2970,sampled_width:4200,sampled_height:2970,calibration:c)
    assert_in_delta 0.05,pts[0][0],1e-12
    assert_in_delta 296.95,pts[0][1],1e-12
    assert_in_delta 419.95,pts[1][0],1e-12
    assert_in_delta 0.05,pts[1][1],1e-12
  end

  def test_explicit_vector_source_units_and_plot_scale_are_separate
    expected={'mm'=>1.0,'cm'=>10.0,'m'=>1000.0,'inch'=>25.4,'foot'=>304.8,'pdf_pt'=>25.4/72.0,'css_px'=>25.4/96.0}
    expected.each do |unit,factor|
      c=LinesToArcs3::VectorPaths.calibration({'page_width_pt'=>100.0,'page_height_pt'=>80.0},mode: :source_unit_mm,source_unit:unit)
      assert_in_delta factor,c['mm_per_pt'],1e-12,unit
      assert_in_delta factor,c['mm_per_source_unit'],1e-12,unit
      assert c['physically_calibrated']
      refute c['drawing_scale_verified']
      assert_equal unit,c['source_unit']
    end
    p={'page_width_pt'=>100.0,'page_height_pt'=>80.0}
    assert_raises(ArgumentError){LinesToArcs3::VectorPaths.calibration(p,mode: :source_unit_mm,source_unit:nil)}
    assert_raises(ArgumentError){LinesToArcs3::VectorPaths.calibration(p,mode: :source_unit_mm,source_unit:'furlong')}
  end

  def test_vector_reference_calibration_remains_compatible
    p={'page_width_pt'=>100.0,'page_height_pt'=>80.0}
    c1=LinesToArcs3::VectorPaths.calibration(p,mode: :page_width_mm,page_width_mm:200)
    c2=LinesToArcs3::VectorPaths.calibration(p,mode: :two_point_mm,point_a:[0,0],point_b:[100,0],reference_distance_mm:200)
    assert_in_delta 2.0,c1['mm_per_pt'],1e-12
    assert_in_delta 2.0,c2['mm_per_pt'],1e-12
    assert_raises(ArgumentError){LinesToArcs3::VectorPaths.calibration(p,mode: :page_width_mm,page_width_mm:'')}
  end
end

  def test_all_iso_presets_portrait_landscape_use_exact_shared_mm_definitions
    presets=LinesToArcs3::ScaleCalibration::PAPER_FORMATS_MM
    assert_equal 13,presets.length
    assert_nil presets['Custom']
    ('A0'..'A5').each do |series|
      portrait=presets.fetch(series+' portrait')
      landscape=presets.fetch(series+' landscape')
      assert_equal portrait.reverse,landscape
      [portrait,landscape].each do |w,h|
        cal=LinesToArcs3::ImageTrace.calibration_metadata(
          source_width:(w*10).to_i,source_height:(h*10).to_i,mode: :paper_size_mm,
          paper_width_mm:w,paper_height_mm:h)
        assert_in_delta 0.1,cal[:model_units_per_pixel],1e-12
        assert_in_delta 0.0,cal[:paper_aspect_error_ratio],1e-12
      end
    end
  end

  def test_aspect_tolerance_bisect_just_inside_and_outside
    # Binary boundary around the default 0.5% tolerance, not just a broad mismatch.
    epsilon=0.00001
    [99.5+epsilon,99.501,100.0].each do |paper_h|
      cal=LinesToArcs3::ScaleCalibration.paper_size(
        source_width:10000,source_height:10000,paper_width_mm:100.0,paper_height_mm:paper_h)
      assert_operator cal[:aspect_error_ratio],:<=,0.005
    end
    [99.5-epsilon,99.49,99.0].each do |paper_h|
      assert_raises(ArgumentError) do
        LinesToArcs3::ScaleCalibration.paper_size(
          source_width:10000,source_height:10000,paper_width_mm:100.0,paper_height_mm:paper_h)
      end
    end
  end

  def test_invalid_paper_and_uncertainty_does_not_silently_calibrate
    [nil,0,-1,Float::NAN,Float::INFINITY,'invalid'].each do |bad|
      assert_raises(ArgumentError) do
        LinesToArcs3::ScaleCalibration.paper_size(
          source_width:1000,source_height:1000,paper_width_mm:bad,paper_height_mm:100)
      end
      assert_raises(ArgumentError) do
        LinesToArcs3::ImageTrace.calibration_metadata(
          source_width:1000,source_height:1000,mode: :image_width_mm,real_width_mm:bad)
      end
    end
    assert_raises(ArgumentError) do
      LinesToArcs3::ImageTrace.calibration_metadata(
        source_width:1000,source_height:1000,mode: :paper_size_mm,
        paper_width_mm:100,paper_height_mm:100,uncertainty_mm:-1)
    end
  end

  def test_both_point_orders_and_diagonal_scale_agree
    a=[25,50];b=[325,450]
    first=LinesToArcs3::ImageTrace.calibration_metadata(
      source_width:600,source_height:600,mode: :two_point_mm,
      point_a:a,point_b:b,distance_mm:50)
    swapped=LinesToArcs3::ImageTrace.calibration_metadata(
      source_width:600,source_height:600,mode: :two_point_mm,
      point_a:b,point_b:a,distance_mm:50)
    assert_in_delta 0.1,first[:model_units_per_pixel],1e-12
    assert_in_delta first[:model_units_per_pixel],swapped[:model_units_per_pixel],1e-12
  end

class R4RasterSafetyTest < Minitest::Test
  Color=Struct.new(:red,:green,:blue,:alpha)
  class HorizontalLineImage
    attr_reader :width,:height,:reads
    def initialize(width,height,y);@width,@height,@y,@reads=width,height,y,0;end
    def color_at_uv(u,v,_smooth)
      @reads+=1
      x=(u*@width).floor
      y=((1.0-v)*@height).floor
      y==@y ? Color.new(0,0,0,255) : Color.new(255,255,255,255)
    end
  end
  class OversizeImage
    attr_reader :width,:height,:reads
    def initialize(width,height);@width,@height,@reads=width,height,0;end
    def color_at_uv(*);@reads+=1;nil;end
  end

  def test_sparse_full_resolution_line_survives_tile_seams
    image=HorizontalLineImage.new(1101,1100,256)
    r=LinesToArcs3::ImageTrace.from_image_rep(image,min_pixels:10)
    assert_equal 1_211_100,r[:source_scan_pixels]
    assert_equal 25,r[:source_scan_tiles]
    assert_equal 1,r[:pixel_stride]
    assert_equal true,r[:all_source_pixels_scanned]
    assert_equal 0,r[:discarded_strokes]
    assert_equal 1,r[:paths].length
    assert_equal 1101,r[:paths].first[:pixel_count]
    assert_equal 1_211_100,image.reads
  end

  def test_tile_partition_has_no_gaps_or_overlaps
    [[255,257],[256,256],[257,513]].each do |w,h|
      coverage=Hash.new(0)
      LinesToArcs3::ImageTrace.each_source_tile(w,h,tile_edge:256) do |x0,y0,x1,y1|
        (y0...y1).each{|y|(x0...x1).each{|x|coverage[[x,y]]+=1}}
      end
      assert_equal w*h,coverage.length
      assert coverage.values.all?{|n|n==1}
    end
  end

  def test_over_scan_limit_refuses_before_reading_any_pixel
    image=OversizeImage.new(8001,8000)
    assert_raises(ArgumentError){LinesToArcs3::ImageTrace.from_image_rep(image)}
    assert_equal 0,image.reads
  end
end
