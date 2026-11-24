# frozen_string_literal: true
require 'minitest/autorun'
require_relative 'test_vector_p1_preview_transaction'

module UI
  class << self
    attr_accessor :r8_values
    def inputbox(*_args)
      r8_values
    end
  end
end

class R8P1ManualPreviewMockTest < Minitest::Test
  def setup
    @source=File.expand_path('../fixtures/p1_layers.svg',__dir__)
    @data=LinesToArcs3::VectorImportP1Commands.extract(@source)
    @cal=LinesToArcs3::VectorPaths.calibration(@data,mode: :page_width_mm,page_width_mm:200)
    @model=FakeModel.new
    Thread.current[:lta_mock_model]=@model
    UI.answer=IDYES;UI.messages=[];UI.r8_values=[1,'end',2,'start']
    @records=[
      {fit:{accepted:false},points:[[0.0,0.0,0.0],[5.0,0.0,0.0],[10.0,0.0,0.0]],
       source_path:0,subpath:0,source_page:1,source_layer:'Contours',
       source_color_hex:'#ff0000',vector_flatness_bound_mm:0.0},
      {fit:{accepted:false},points:[[10.05,0.0,0.0],[15.0,0.0,0.0],[20.0,0.0,0.0]],
       source_path:1,subpath:0,source_page:1,source_layer:'Contours',
       source_color_hex:'#0000ff',vector_flatness_bound_mm:0.0}
    ]
    LinesToArcs3::VectorDiagnostics.reset!(source:@source,pages:'1',filters:{layers:[],colors:[]})
    LinesToArcs3::VectorDiagnostics.extraction!(@data,@cal,@records)
    snapshot=LinesToArcs3::GeometryIntegrity.snapshot_context(@model.entities,[])
    @tool=LinesToArcs3::VectorImportP1PreviewTool.new(
      @model,@model.entities,@source,'1',@data,@cal,@records,snapshot,[])
  end
  def key(n)
    view=Object.new
    def view.invalidate;end
    @tool.onKeyDown(n,0,0,view)
  end

  def test_preview_align_undo_does_not_write_sketchup_model
    original=Marshal.dump(@records)
    assert key(74)
    assert_equal 0,@model.starts
    assert_equal 0,@model.entities.count
    assert_equal 10.05,@tool.instance_variable_get(:@records)[0][:points].last[0]
    assert_equal original,Marshal.dump(@records)
    assert_equal 1,LinesToArcs3::VectorDiagnostics.report.dig('topology','manual_edits').length
    assert key(85)
    assert_equal 10.0,@tool.instance_variable_get(:@records)[0][:points].last[0]
    assert_equal 0,LinesToArcs3::VectorDiagnostics.report.dig('topology','manual_edits').length
    assert_equal 0,@model.entities.count
  end

  def test_commit_edited_fallback_includes_recertified_topology_and_bound
    assert key(74)
    key(70) # force source chain (Mock cannot create native ArcCurve/Edge)
    assert @tool.commit
    assert_equal 1,@model.starts
    assert_equal 1,@model.commits
    assert_equal 0,@model.aborts
    root=@model.entities.to_a.first
    dict='LinesToArcs3 VectorImport'
    edits=JSON.parse(root.attributes[[dict,'manual_topology_edits_json']])
    assert_equal 1,edits.length
    assert_equal false,root.attributes[[dict,'topology_connectivity_certified']]
    review=JSON.parse(root.attributes[[dict,'topology_review_json']])
    assert_equal true,review.fetch('separate_groups_not_welded')
    first=root.entities.to_a.first
    cert=JSON.parse(first.attributes[[dict,'precision_certificate_json']])
    assert_operator cert['geometry_only_bound_mm'],:>=,0.049
    assert_operator cert['geometry_only_bound_mm'],:<=,0.10
    assert_equal true,first.attributes[[dict,'manual_recertified']]
    assert_equal false,first.attributes[[dict,'topology_connection_certified']]
    assert_equal true,first.attributes[[dict,'geometry_only_gate_passed']]
  end

  def test_manual_aligned_target_excluded_refuses_before_transaction
    assert key(74)
    key(9)
    key(88) # exclude second, which is manual snap's target
    refute @tool.commit
    assert_equal 0,@model.starts
    assert_equal 0,@model.commits
    assert_equal 0,@model.entities.count
  end

  def test_out_of_tolerance_manual_input_does_not_mutate_model_or_preview
    UI.r8_values=[1,'end',2,'start']
    @tool.instance_variable_get(:@records)[1][:points][0][0]=10.5
    before=Marshal.dump(@tool.instance_variable_get(:@records))
    refute key(74)
    assert_equal 0,@model.entities.count
    assert_equal before,Marshal.dump(@tool.instance_variable_get(:@records))
    assert UI.messages.any? { |msg| msg.to_s.include?('rejected') }
  end

  def test_invalid_index_rejected_no_implicit_clamping
    UI.r8_values=[999,'end',2,'start']
    refute key(74)
    assert_equal 0,@model.starts
    assert_equal 0,@model.entities.count
  end
end
