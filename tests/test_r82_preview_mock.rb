# frozen_string_literal: true
require 'minitest/autorun'
require_relative 'test_r8_p1_preview_mock'

class R82PreviewChoiceIntegrationTest < Minitest::Test
  def setup
    # Reuse fixture setup without inheriting unrelated R8.1 test methods.
    R8P1ManualPreviewMockTest.instance_method(:setup).bind(self).call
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

  def test_connect_request_cannot_fake_real_weld_in_r82
    assert key(67) # C: record connect request
    assert_equal 0,@model.entities.count
    refute @tool.commit
    assert_equal 0,@model.starts
    assert_equal 0,@model.entities.count
    assert UI.messages.any?{|msg| msg.to_s.include?('cannot create native welded topology')}
  end

  def test_undo_choice_reopens_required_review
    assert key(75)
    assert key(66) # B: undo
    refute @tool.commit
    assert_equal 0,@model.starts
  end
end
