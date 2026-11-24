# frozen_string_literal: true
# Reuse the existing isolated geometry Mock; this does NOT verify real SketchUp.
require_relative 'test_vector_pdf_transaction_mock'
require_relative '../lines_to_arcs_3_vectorp1_round3_geom_test/integration/vector_p1_command'

# The real Sketchup module supports status_text= (official SketchUp Ruby API).
# The pre-existing FakeModel harness did not; this is a Mock adapter correction.
module Sketchup
  def self.status_text=(value)
    @p1_status_text=value
  end
end

class VectorP1PreviewTransactionTest < Minitest::Test
  def setup
    @source=File.expand_path('../fixtures/p1_layers.svg',__dir__)
    @data=LinesToArcs3::VectorImportP1Commands.extract(@source)
    @model=FakeModel.new
    Thread.current[:lta_mock_model]=@model
    UI.messages=[];UI.answer=IDYES
    @cal=LinesToArcs3::VectorPaths.calibration(@data,mode: :page_width_mm,page_width_mm:200)
    @records=[
      {fit:{accepted:false},points:[[0,0,0],[10,0,0],[20,0,0]],source_path:0,subpath:0,
       source_page:1,source_layer:'Contours',source_color_hex:'#ff0000',vector_flatness_bound_mm:0.0},
      {fit:{accepted:false},points:[[20,20,0],[30,20,0],[40,20,0]],source_path:1,subpath:0,
       source_page:1,source_layer:'Contours',source_color_hex:'#0000ff',vector_flatness_bound_mm:0.0}]
    @root_snap=LinesToArcs3::GeometryIntegrity.snapshot_context(@model.entities,[])
    @tool=LinesToArcs3::VectorImportP1PreviewTool.new(@model,@model.entities,@source,'1',@data,@cal,@records,@root_snap,[])
  end
  def key(code)
    view=Object.new;def view.invalidate;end
    @tool.onKeyDown(code,0,0,view)
  end
  def test_select_and_explicit_omit_creates_one_path_with_audit_metadata
    key(9) # tab -> second stroke
    key(88) # X -> exclude second stroke
    assert @tool.commit
    assert_equal 1,@model.starts
    assert_equal 1,@model.commits
    assert_equal 0,@model.aborts
    parent=@model.entities.to_a[0]
    assert_equal 1,parent.entities.count
    meta=parent.attributes
    assert_equal 'svg',meta[['LinesToArcs3 VectorImport','source_format']]
    excluded=JSON.parse(meta[['LinesToArcs3 VectorImport','manual_exclusions_json']])
    assert_equal 1,excluded.length
    assert_equal 2,excluded[0]['index']
    assert_equal 'Contours',parent.entities.to_a.first.attributes[['LinesToArcs3 VectorImport','source_layer']]
    precision_json=parent.entities.to_a.first.attributes[['LinesToArcs3 VectorImport','precision_certificate_json']]
    certificate=JSON.parse(precision_json)
    assert_equal 'lta-r5-error-certificate-v1',certificate['schema']
    assert_equal false,certificate['physical_total_error_certified']
    assert_equal 'UNKNOWN',parent.entities.to_a.first.attributes[['LinesToArcs3 VectorImport','known_combined_gate_status']]
  end
  def test_omit_all_refuses_before_start_operation
    key(88);key(9);key(88)
    refute @tool.commit
    assert_equal 0,@model.starts
    assert_equal 0,@model.entities.count
  end
  def test_user_cancel_after_manual_change_keeps_original_model
    key(70);UI.answer=0
    refute @tool.commit
    assert_equal 0,@model.starts
    assert_equal 0,@model.entities.count
  end
  def test_model_mutation_after_preview_rejected
    @model.entities.add_group
    refute @tool.commit
    assert_equal 0,@model.starts
    assert_equal 1,@model.entities.count
  end
  def test_forced_fallback_cannot_turn_plain_curve_into_arc
    key(70) # force source chain; no fake ArcCurve generated
    assert @tool.commit
    parent=@model.entities.to_a[0]
    first=parent.entities.to_a[0]
    assert_equal 'sampled_pdf_path',first.attributes[['LinesToArcs3 VectorImport','model_type']]
  end
end
