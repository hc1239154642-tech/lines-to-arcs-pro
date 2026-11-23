# frozen_string_literal: true
require 'minitest/autorun'
require 'digest'
$LOAD_PATH.unshift(File.expand_path('stubs',__dir__))
require_relative '../lines_to_arcs_3_vectorp1_round3_geom_test/integration/vector_pdf_command'

class VectorPDFCommandMockTest < Minitest::Test
  def test_direct_pdf_extraction_through_command_adapter
    pdf=File.expand_path('../fixtures/vector_known_circle.pdf',__dir__)
    data=LinesToArcs3::VectorPDFCommands.extract_pdf(pdf,1)
    assert_equal 2,data['strokes'].size
    assert_equal Digest::SHA256.file(pdf).hexdigest,data['pdf_sha256']
    assert_equal 'lta-vector-paths-v1',data['schema']
  end
  def test_bad_page_refused_before_returning_any_geometry
    pdf=File.expand_path('../fixtures/vector_known_circle.pdf',__dir__)
    assert_raises(RuntimeError) { LinesToArcs3::VectorPDFCommands.extract_pdf(pdf,99) }
  end
  def test_pdf_helper_files_present
    assert File.file?(LinesToArcs3::VectorPDFCommands.extraction_script)
  end
end
