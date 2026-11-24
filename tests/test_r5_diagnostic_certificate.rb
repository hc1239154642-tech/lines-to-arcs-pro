# frozen_string_literal: true
require 'minitest/autorun'
$LOAD_PATH.unshift(File.expand_path('../lines_to_arcs_3_vectorp1_round3_geom_test/lib', __dir__))
require_relative '../lines_to_arcs_3_vectorp1_round3_geom_test/integration/vector_diagnostics'

class R5PrecisionLogTest < Minitest::Test
  D = LinesToArcs3::VectorDiagnostics
  def setup
    D.reset!(source: '/home/user/private_project/annotated.dxf',pages: '1',filters:{layers:'CIRCLES',colors:'#ff0000'})
  end

  def test_preview_log_reports_known_precision_without_leaking_source_coordinates
    data={'pdf_sha256'=>'a'*64,'source_format'=>'dxf','selected_pages'=>[1]}
    cal={'mode'=>'two_point_mm','reference'=>{'known_distance_mm'=>100.0},
         'scale_uncertainty_mm'=>0.2,'mm_per_pt'=>1.0,'units'=>'mm','physically_calibrated'=>true}
    records=[{fit:{accepted:false,reason: :fallback},points:[[0,0,0],[200,0,0]],
              vector_flatness_bound_mm:0.02,source_page:1,source_path:1,subpath:0,source_layer:'CIRCLES',
              source_color_hex:'#ff0000'}]
    assert D.extraction!(data,cal,records)
    report=D.report
    row=report.fetch('strokes').first
    assert_in_delta 0.4,row['reference_scale_error_bound_mm'],1e-12
    assert_in_delta 0.42,row['known_combined_error_bound_mm'],1e-12
    assert_equal false,row['known_combined_gate_passed']
    assert_equal true,row['geometry_only_gate_passed']
    assert_equal false,row['physical_total_error_certified']
    assert_equal '[REDACTED]',report['source']['path']
    refute_includes JSON.generate(report),'/home/user/private_project'
    refute_includes JSON.generate(report),'"points"'
  end

  def test_unknown_scale_preserves_null_and_is_not_false_pass
    data={'pdf_sha256'=>'a'*64,'source_format'=>'svg','selected_pages'=>[1]}
    cal={'mode'=>'pdf_points_only','mm_per_pt'=>1.0,'scale_uncertainty_mm'=>nil,
         'physically_calibrated'=>false,'units'=>'arbitrary_pdf_point'}
    records=[{fit:{accepted:false},points:[[10.0,20.0,0]],
              vector_flatness_bound_mm:0.0,source_path:1,subpath:0}]
    assert D.extraction!(data,cal,records)
    row=D.report['strokes'].first
    assert_nil row['reference_scale_error_bound_mm']
    assert_nil row['known_combined_gate_passed']
    assert_equal false,row['physical_total_error_certified']
  end
end
