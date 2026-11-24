# frozen_string_literal: true
require 'minitest/autorun'
require 'json'

module Sketchup
  class Group; end
  class Edge; end
  class ArcCurve; end
end
require_relative 'r7_host_geometry'
require_relative 'sketchup_2026_r7_acceptance'

class R7HostGeometryStrictMockTest < Minitest::Test
  Gate = LinesToArcs3::R7HostGeometry
  Point = Struct.new(:x, :y, :z)
  Vertex = Struct.new(:position)
  class FakeEntities
    include Enumerable
    def initialize(items); @items=items; end
    def each(&block); @items.each(&block); end
    def to_a; @items; end
  end
  class FakeGroup < Sketchup::Group
    attr_reader :entities, :attributes
    def initialize(items=[], attrs={})
      @entities=FakeEntities.new(items)
      @attributes=attrs
    end
    def get_attribute(dict,key)
      @attributes[[dict,key]]
    end
  end
  class FakeCurve < Sketchup::ArcCurve
    attr_accessor :radius, :center, :normal, :edges, :circular
    def initialize
      @radius=30.0/25.4
      @center=Point.new(100.0/25.4,100.0/25.4,0.0)
      @normal=Point.new(0.0,0.0,1.0)
      @circular=true
      @edges=[]
    end
    def circular?; @circular; end
  end
  class FakeEdge < Sketchup::Edge
    attr_accessor :curve, :start, :end, :alive
    def initialize(a,b,curve=nil)
      @start=Vertex.new(a); @end=Vertex.new(b); @curve=curve; @alive=true
    end
    def valid?; @alive; end
  end
  class FakeModel
    attr_accessor :entities, :active_entities, :active_path
    def initialize(group)
      @entities=FakeEntities.new([group])
      @active_entities=@entities
      @active_path=[]
    end
    def valid?;true;end
    def materials; @materials ||= []; end
    def layers; @layers ||= []; end
    def definitions; @definitions ||= []; end
  end
  def to_inches(x,y)
    Point.new(x/25.4,y/25.4,0.0)
  end
  def good_model
    curve=FakeCurve.new
    edges=12.times.map do |i|
      start=2.0*Math::PI*i/12.0; finish=2.0*Math::PI*(i+1)/12.0
      a=to_inches(100+30*Math.cos(start),100+30*Math.sin(start))
      b=to_inches(100+30*Math.cos(finish),100+30*Math.sin(finish))
      FakeEdge.new(a,b,curve)
    end
    curve.edges=edges
    line_points=Gate::EXPECTED_LINE_MM
    line=FakeEdge.new(to_inches(*line_points[0].first(2)),to_inches(*line_points[1].first(2)))
    dict=Gate::DICT
    child_1=FakeGroup.new(edges,{[dict,'model_type']=>'closed_circle'})
    child_2=FakeGroup.new([line],{[dict,'model_type']=>'line'})
    attrs={
      [dict,'page']=>1,
      [dict,'source_filename']=>'vector_known_circle.pdf',
      [dict,'source_sha256_metadata']=>'sha-not-used',
      [dict,'source_sha256']=>'a'*64,
      [dict,'physical_total_error_certified']=>false,
      [dict,'calibration_json']=>JSON.generate({'physically_calibrated'=>true,'mm_per_pt'=>Gate::EXPECTED_SCALE})
    }
    root=FakeGroup.new([child_1,child_2],attrs)
    [FakeModel.new(root),curve,edges,line,root,child_1,child_2]
  end

  def test_known_truth_exactly_one_arc_and_one_line
    model=good_model.first
    s=Gate.verify!(model)
    assert_equal 1,s['native_arc_count']
    assert_in_delta 30.0,s['native_circle_radius_mm'],1e-7
    assert_equal 12,s['native_circle_edge_count']
    assert_equal 'a'*64,s['source_sha256_metadata']
  end

  def test_plain_edge_only_with_zero_native_arcs_must_fail
    model,curve,edges=good_model
    edges.each { |e| e.curve=nil }
    assert_raises(RuntimeError){ Gate.verify!(model) }
  end

  def test_generic_curve_not_arccurve_must_fail
    model,curve,edges=good_model
    fake=Object.new
    edges.each { |e| e.curve=fake }
    assert_raises(RuntimeError){ Gate.verify!(model) }
  end

  def test_wrong_radius_center_normal_are_all_rejected
    [[:radius,20.0/25.4],[:center,Point.new(110.0/25.4,100.0/25.4,0)],
      [:normal,Point.new(0.0,0.0,-1.0)]].each do |attribute,value|
      model,curve=good_model
      curve.public_send(attribute.to_s+'=',value)
      assert_raises(RuntimeError) { Gate.verify!(model) }
    end
  end

  def test_open_arc_cannot_pass_full_circle_fixture
    model,curve=good_model
    curve.circular=false
    assert_raises(RuntimeError){Gate.verify!(model)}
  end

  def test_missing_or_foreign_arc_edge_rejected
    model,curve,edges=good_model
    edges.last.curve=nil
    assert_raises(RuntimeError){Gate.verify!(model)}
    model,curve,edges=good_model
    curve.edges=edges[0...-1]
    assert_raises(RuntimeError){Gate.verify!(model)}
  end

  def test_wrong_line_endpoint_rejected
    model,curve,edges,line=good_model
    line.start.position=to_inches(999,999)
    assert_raises(RuntimeError){Gate.verify!(model)}
  end

  def test_extra_loose_root_or_child_entity_is_not_ignored
    model=good_model.first
    model.entities.to_a << FakeEdge.new(to_inches(0,0),to_inches(1,0))
    assert_raises(RuntimeError){Gate.verify!(model)}
    model,curve,edges,line,root=good_model
    root.entities.to_a << FakeEdge.new(to_inches(0,0),to_inches(1,0))
    assert_raises(RuntimeError){Gate.verify!(model)}
  end

  def test_wrong_calibration_or_false_physical_certification_rejected
    model,curve,edges,line,root=good_model
    root.attributes[[Gate::DICT,'calibration_json']]=JSON.generate({'physically_calibrated'=>false,'mm_per_pt'=>Gate::EXPECTED_SCALE})
    assert_raises(RuntimeError){Gate.verify!(model)}
    model,curve,edges,line,root=good_model
    root.attributes[[Gate::DICT,'physical_total_error_certified']]=true
    assert_raises(RuntimeError){Gate.verify!(model)}
  end

  class NamedItem
    attr_reader :name
    def initialize(name); @name=name; end
  end
  class FakeLayer < NamedItem
    def initialize(name,visible=true); super(name); @visible=visible; end
    def visible?; @visible; end
  end

  def test_blank_inventory_detects_hidden_layer_material_and_definition_mutations
    model=good_model.first
    model.entities.to_a.clear
    model.layers << FakeLayer.new('Layer0',true)
    before=LTAR7HostAcceptance.baseline_inventory(model)
    assert_equal 0,before['root_entity_count']
    model.materials << NamedItem.new('Unexpected Material')
    refute_equal before,LTAR7HostAcceptance.baseline_inventory(model)
    model.materials.clear
    model.layers << FakeLayer.new('Hidden Imported Tag',false)
    refute_equal before,LTAR7HostAcceptance.baseline_inventory(model)
    model.layers.pop
    model.definitions << NamedItem.new('Orphan Definition')
    refute_equal before,LTAR7HostAcceptance.baseline_inventory(model)
  end

  def test_manually_unverified_stage_cannot_be_marked_pass
    assert_raises(RuntimeError) { LTAR7HostAcceptance.verify_undo! }
    assert_raises(RuntimeError) { LTAR7HostAcceptance.verify_redo! }
    assert_raises(RuntimeError) { LTAR7HostAcceptance.save_copy!(output_skp_path:'/tmp/any.skp') }
    assert_raises(RuntimeError) { LTAR7HostAcceptance.export_evidence!(json_path:'/tmp/r7-evidence.json') }
  end
end
