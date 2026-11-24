# frozen_string_literal: true
require 'minitest/autorun'
require_relative 'test_r8_p1_preview_mock'

class R82PreviewChoiceIntegrationTest < Minitest::Test
  def setup
    # Independent R8.2 fixture; inherited R8.1 cases keep their own geometry.
    @source=File.expand_path('../fixtures/p1_layers.svg',__dir__)
    @data=LinesToArcs3::VectorImportP1Commands.extract(@source)
    @cal=LinesToArcs3::VectorPaths.calibration(@data,mode: :page_width_mm,page_width_mm:200)
    @model=FakeModel.new
    Thread.current[:lta_mock_model]=@model
    UI.answer=IDYES
    UI.messages=[]
    UI.r8_values=[1,'end',2,'start']
    @records=[
      {fit:{accepted:false},points:[[0.0,0.0,0.0],[10.0,0.0,0.0]],
       source_path:0,subpath:0,source_page:1,source_layer:'Contours',
       source_color_hex:'#ff0000',vector_flatness_bound_mm:0.0},
      {fit:{accepted:false},points:[[0.0,10.0,0.0],[10.0,10.0,0.0]],
       source_path:1,subpath:0,source_page:1,source_layer:'Contours',
       source_color_hex:'#0000ff',vector_flatness_bound_mm:0.0}
    ]
    LinesToArcs3::VectorDiagnostics.reset!(source:@source,pages:'1',filters:{layers:[],colors:[]})
    LinesToArcs3::VectorDiagnostics.extraction!(@data,@cal,@records)
    @records[0][:points]=[[0.0,0.0,0.0],[10.0,10.0,0.0]]
    @records[1][:points]=[[0.0,10.0,0.0],[10.0,0.0,0.0]]
    snap=LinesToArcs3::GeometryIntegrity.snapshot_context(@model.entities,[])
    @tool=LinesToArcs3::VectorImportP1PreviewTool.new(
      @model,@model.entities,@source,'1',@data,@cal,@records,snap,[])
  end

  def key(n)
    view=Object.new
    def view.invalidate;end
    @tool.onKeyDown(n,0,0,view)
  end

  def test_crossing_requires_choice_before_any_sketchup_transaction
    refute @tool.commit
    assert_equal 0,@model.starts
    assert_equal 0,@model.entities.count
    assert UI.messages.any?{|msg| msg.to_s.include?('unreviewed topology')}
  end

  def test_keep_separate_records_auditable_choice_and_commits_independent_groups
    assert key(75) # K: explicit keep separate
    assert_equal 0,@model.starts
    report=LinesToArcs3::VectorDiagnostics.report
    assert_equal 'keep_separate',report.dig('junction_review','issues',0,'choice') ||
                                report.dig('junction_review',:issues,0,:choice)
    assert @tool.commit
    assert_equal 1,@model.starts
    assert_equal 1,@model.commits
    root=@model.entities.to_a.first
    data=JSON.parse(root.attributes[['LinesToArcs3 VectorImport','junction_decisions_json']])
    assert_equal 'keep_separate',data.fetch('issues').first.fetch('choice')
    assert_equal 2,root.entities.count
  end

  def test_connect_request_without_real_vertex_host_aborts_and_cannot_false_pass
    assert key(67) # C: request native connect
    assert_equal 0,@model.entities.count
    refute @tool.commit
    # In R8.3 the plan reaches the transaction, but this older FakeModel
    # intentionally has no native add_line/Vertex support. It MUST abort.
    assert_equal 1,@model.starts
    assert_equal 1,@model.aborts
    assert_equal 0,@model.commits
    assert_equal 0,@model.entities.count
    assert UI.messages.any?{|msg| msg.to_s.include?('transaction aborted')}
  end

  def test_undo_choice_reopens_required_review
    assert key(75)
    assert key(66) # B: undo
    refute @tool.commit
    assert_equal 0,@model.starts
  end
end
