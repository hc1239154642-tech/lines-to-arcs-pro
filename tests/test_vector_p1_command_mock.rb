# frozen_string_literal: true
require 'minitest/autorun'
require 'json'
require 'digest'
$LOAD_PATH.unshift(File.expand_path('stubs',__dir__))
require_relative '../lines_to_arcs_3_vectorp1_round3_geom_test/integration/vector_p1_command'

class VectorP1CommandMockTest < Minitest::Test
  ROOT=File.expand_path('..',__dir__)
  def test_real_svg_import_and_filter
    path=File.join(ROOT,'fixtures/p1_layers.svg')
    data=LinesToArcs3::VectorImportP1Commands.extract(path,layers:'Contours',colors:'#ff0000')
    assert_equal 1,data['strokes'].size
    assert_equal 'svg',data['source_format']
    assert_equal Digest::SHA256.file(path).hexdigest,data['pdf_sha256']
    assert_equal 1,data['excluded_by_filter_count']
    cal=LinesToArcs3::VectorPaths.calibration(data,mode: :page_width_mm,page_width_mm:200)
    results=LinesToArcs3::VectorPaths.fit_strokes(data,cal)
    assert results[0][:fit][:accepted]
    assert_equal :closed_circle,results[0][:fit][:model_type]
  end
  def test_real_dxf_import
    path=File.join(ROOT,'fixtures/p1_dxf_arcs.dxf')
    data=LinesToArcs3::VectorImportP1Commands.extract(path)
    assert_equal 'dxf',data['source_format']
    assert data['strokes'].size >= 2
    cal=LinesToArcs3::VectorPaths.calibration(data,mode: :page_width_mm,page_width_mm:data['suggested_page_width_mm'])
    results=LinesToArcs3::VectorPaths.fit_strokes(data,cal)
    assert_includes results.map{|r|r[:fit][:model_type]},:arc
    assert_includes results.map{|r|r[:fit][:model_type]},:closed_circle
  end
  def test_real_pdf_batch
    path=File.join(ROOT,'fixtures/p1_two_page.pdf')
    data=LinesToArcs3::VectorImportP1Commands.extract(path,pages:'1-2')
    assert_equal [1,2],data['selected_pages']
    assert_equal 2,data['strokes'].size
    assert_equal [1,2],data['strokes'].map{|s|s['page']}
  end
  def test_malformed_page_and_filter_fail_closed
    path=File.join(ROOT,'fixtures/p1_two_page.pdf')
    assert_raises(RuntimeError){LinesToArcs3::VectorImportP1Commands.extract(path,pages:'1,1')}
    assert_raises(RuntimeError){LinesToArcs3::VectorImportP1Commands.extract(path,colors:'#0000zz')}
  end
end
