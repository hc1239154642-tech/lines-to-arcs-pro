# frozen_string_literal: true
require 'minitest/autorun'
require 'json'
require_relative '../r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test/lib/lines_to_arcs3/vector_paths'

class P1VectorMathTest < Minitest::Test
  V=LinesToArcs3::VectorPaths
  def arc(center,r,start,sweep)
    p=lambda {|t| [center[0]+r*Math.cos(t),center[1]+r*Math.sin(t)] }
    {'type'=>'elliptical_arc','center'=>center,'rx'=>r,'ry'=>r,'rotation_rad'=>0.0,
      'start_rad'=>start,'sweep_rad'=>sweep,'p'=>[p.call(start),p.call(start+sweep)]}
  end
  def payload(strokes,width=200,height=200)
    {'schema'=>'lta-vector-paths-v1','pdf_sha256'=>'a'*64,'page_width_pt'=>width,'page_height_pt'=>height,
     'strokes'=>strokes.map.with_index {|segments,i| {'source_path'=>i,'subpath'=>0,'closed'=>
       V.distance(segments[0]['p'][0],segments[-1]['p'][-1])<1e-5,'segments'=>segments,'layer'=>'Cut','color_hex'=>'#ff0000'}}}
  end
  def cal(data);V.calibration(data,mode: :page_width_mm,page_width_mm:200);end
  def test_analytic_svg_dxf_circle_arc_line_fit
    full=Array.new(4) { |i|arc([80,80],30,i*Math::PI/2,Math::PI/2) }
    qtr=[arc([140,140],20,0,Math::PI/2)]
    line=[{'type'=>'line','p'=>[[5,180],[45,180]]}]
    data=payload([full,qtr,line]);results=V.fit_strokes(data,cal(data))
    assert_equal [:closed_circle,:arc,:line],results.map { |r|r[:fit][:model_type] }
    assert results.all?{|r|r[:fit][:accepted]}
    assert_in_delta 30.0,results[0][:fit][:radius],0.01
    assert_in_delta 20.0,results[1][:fit][:radius],0.01
    assert results.all?{|r|r[:vector_flatness_bound_mm]<=0.002+1e-10}
    assert_equal 'Cut',results[0][:source_layer]
    assert_equal '#ff0000',results[0][:source_color_hex]
  end
  def test_ellipse_approximant_never_claims_native_circle_if_not_circle
    data=payload([[{'type'=>'elliptical_arc','center'=>[100,100],'rx'=>70,'ry'=>25,'rotation_rad'=>0,
      'start_rad'=>0,'sweep_rad'=>2*Math::PI,'p'=>[[170,100],[170,100]]}]])
    r=V.fit_strokes(data,cal(data))[0]
    refute r[:fit][:accepted] && r[:fit][:model_type]==:closed_circle
    assert_operator r[:vector_flatness_bound_mm],:<=,0.0020001
  end
  def test_conservative_ellipse_flatness_against_dense_analytic_truth
    rng=Random.new(3167)
    20.times do
      rx=rng.rand(2.0..100.0);ry=rng.rand(2.0..100.0);theta=rng.rand(-3.0..3.0)
      start=rng.rand(-Math::PI..Math::PI);sweep=rng.rand(0.2..2.0)
      c=[101,77];cos=Math.cos(theta);sin=Math.sin(theta)
      exact=lambda do |t|
        [c[0]+rx*cos*Math.cos(t)-ry*sin*Math.sin(t), c[1]+rx*sin*Math.cos(t)+ry*cos*Math.sin(t)]
      end
      segment={'type'=>'elliptical_arc','center'=>c,'rx'=>rx,'ry'=>ry,'rotation_rad'=>theta,
        'start_rad'=>start,'sweep_rad'=>sweep,'p'=>[exact.call(start),exact.call(start+sweep)]}
      data=payload([[segment]],300,300)
      calibration=V.calibration(data,mode: :page_width_mm,page_width_mm:300)
      pts,closed,stats=V.vector_points(data['strokes'][0],calibration)
      max_error=(0..600).map do |j|
        pt=exact.call(start+sweep*j/600.0);mapped=V.model_point(pt,calibration)
        pts.each_cons(2).map {|a,b|V.point_segment_distance(mapped,a,b)}.min
      end.max
      assert_operator max_error,:<=,stats[:max_bound_mm]+1e-8
    end
  end
  def test_arc_endpoint_mismatch_is_rejected
    segment=arc([80,80],30,0,Math::PI/2)
    segment['p'][1][0]+=1.0
    data=payload([[segment]])
    assert_raises(ArgumentError){V.fit_strokes(data,cal(data))}
  end
end
