# frozen_string_literal: true
require 'minitest/autorun'
require 'json'
require_relative 'test_r82_preview_mock'
require_relative '../lines_to_arcs_3_vectorp1_round3_geom_test/lib/lines_to_arcs3/r83_native_topology'

module R83FakeHost
  Vertex=Struct.new(:position,:edges)
  class Edge < Sketchup::Edge
    attr_reader :start,:end
    def initialize(a,b);@start=a;@end=b;end
    def valid?;true;end
  end
  class Entities < FakeEntities
    attr_accessor :break_vertex_identity
    def initialize
      super
      @vertices={}
      @break_vertex_identity=false
    end
    def add_group
      group=Group.new
      @items << group
      group
    end
    def add_line(a,b)
      vertex=->(p) do
        if @break_vertex_identity
          Vertex.new(p,[])
        else
          @vertices[[p.x,p.y,p.z]] ||= Vertex.new(p,[])
        end
      end
      left=vertex.call(a)
      right=vertex.call(b)
      edge=Edge.new(left,right)
      left.edges << edge
      right.edges << edge
      @items << edge
      edge
    end
  end
  class Group < FakeGroup
    def initialize
      super
      @entities=Entities.new
    end
  end
  class Model < FakeModel
    def initialize
      super
      @entities=Entities.new
    end
  end
end

class R83NativeTopologyTest < Minitest::Test
  G=LinesToArcs3::R83NativeTopology
  def path(*points,fit:{accepted:false})
    {points:points.map { |p| [p[0].to_f,p[1].to_f,(p[2]||0).to_f] },
     fit:fit,vector_flatness_bound_mm:0.0}
  end
  def approve(type,a=0,b=1)
    {id:'J0001',type:type,stroke_a:a,stroke_b:b,segment_a:0,segment_b:0}
  end
  def crossing
    [path([0,0],[10,10]),path([0,10],[10,0])]
  end
  def tee
    [path([0,0],[10,0]),path([5,0],[5,7])]
  end
  def test_crossing_prepare_produces_four_segments_in_one_context
    plan=G.prepare(crossing,approve(:crossing))
    assert_equal 4,plan[:expected_edge_count]
    assert_equal 4,plan[:expected_degree]
    assert_in_delta 5,plan[:junction_mm][0],1e-9
    assert_in_delta 5,plan[:junction_mm][1],1e-9
  end
  def test_t_junction_prepare_splits_through_edge
    plan=G.prepare(tee,approve(:t_junction))
    assert_equal 3,plan[:expected_edge_count]
    assert_equal 3,plan[:expected_degree]
    assert_equal [0,1],plan[:connected_source_indices]
  end
  def test_native_write_and_readback_prove_shared_vertex_identity
    plan=G.prepare(tee,approve(:t_junction))
    root=R83FakeHost::Entities.new
    group,proof=G.write!(root,plan)
    assert_equal 3,proof[:shared_vertex_degree]
    assert_equal true,proof[:shared_native_vertex]
    assert_equal 3,group.entities.grep(Sketchup::Edge).length
    assert_equal true,group.attributes[['LinesToArcs3 VectorImport','topology_connection_certified']]
    assert_equal 1,root.count
  end
  def test_crossing_readback_is_four_way_shared_vertex
    group,proof=G.write!(R83FakeHost::Entities.new,G.prepare(crossing,approve(:crossing)))
    assert_equal 4,proof[:shared_vertex_degree]
    assert_equal 4,group.entities.grep(Sketchup::Edge).length
  end
  def test_split_with_separate_vertices_must_fail_even_if_coordinates_identical
    plan=G.prepare(tee,approve(:t_junction))
    root=R83FakeHost::Entities.new
    group=root.add_group
    group.entities.break_vertex_identity=true
    plan[:edges].each do |part|
      a=part[:a];b=part[:b]
      group.entities.add_line(Geom::Point3d.new(*a.map(&:mm)),Geom::Point3d.new(*b.map(&:mm)))
    end
    assert_raises(ArgumentError){G.verify_group!(group,plan)}
  end
  def test_refuse_if_second_contact_could_autoweld_without_choice
    other={id:'J0002',type: :crossing,stroke_a:0,stroke_b:1,segment_a:1,segment_b:1}
    assert_raises(ArgumentError){G.prepare(crossing,approve(:crossing),other_issues:[other])}
  end
  def test_refuse_arc_circle_or_closure_in_join_component
    records=tee;records[0][:fit]={accepted:true,model_type: :arc}
    assert_raises(ArgumentError){G.prepare(records,approve(:t_junction))}
    records=tee;records[0][:closed]=true
    assert_raises(ArgumentError){G.prepare(records,approve(:t_junction))}
  end
  def test_refuse_different_z_and_collinear_wrong_relation
    records=tee;records[1][:points].each { |p| p[2]=10.0 }
    assert_raises(ArgumentError){G.prepare(records,approve(:t_junction))}
    assert_raises(ArgumentError) do
      G.prepare([path([0,0],[10,0]),path([5,0],[15,0])],approve(:crossing))
    end
  end
  def test_tiny_split_edge_is_fail_closed
    records=[path([0,0],[10,0]),path([0.03,0],[0.03,5])]
    assert_raises(ArgumentError){G.prepare(records,approve(:t_junction))}
  end
  def test_source_budget_must_reserve_host_numeric_error
    records=tee
    records[0][:vector_flatness_bound_mm]=0.099999999
    assert_raises(ArgumentError){G.prepare(records,approve(:t_junction))}
  end
  def test_aligned_endpoints_without_false_weld
    records=[path([0,0],[10,0]),path([10,0],[20,0])]
    plan=G.prepare(records,approve(:aligned_endpoints_not_welded))
    assert_equal 2,plan[:expected_degree]
    group,proof=G.write!(R83FakeHost::Entities.new,plan)
    assert_equal 2,proof[:shared_vertex_degree]
  end
end

class R83PreviewTransactionTest < Minitest::Test
  def setup
    @source=File.expand_path('../fixtures/p1_layers.svg',__dir__)
    @data=LinesToArcs3::VectorImportP1Commands.extract(@source)
    @cal=LinesToArcs3::VectorPaths.calibration(@data,mode: :page_width_mm,page_width_mm:200)
    @model=R83FakeHost::Model.new
    Thread.current[:lta_mock_model]=@model
    UI.answer=IDYES;UI.messages=[]
    @records=[
      {fit:{accepted:false},points:[[0.0,0.0,0.0],[10.0,0.0,0.0]],
       source_path:0,subpath:0,source_page:1,source_layer:'Contours',
       source_color_hex:'#ff0000',vector_flatness_bound_mm:0.0},
      {fit:{accepted:false},points:[[5.0,0.0,0.0],[5.0,7.0,0.0]],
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
    v=Object.new
    def v.invalidate;end
    @tool.onKeyDown(n,0,0,v)
  end
  def test_approved_t_junction_generates_shared_group_and_readback_metadata
    assert key(67) # C request native connection
    assert_equal 0,@model.starts
    assert @tool.commit
    assert_equal 1,@model.commits
    assert_equal 0,@model.aborts
    outer=@model.entities.to_a.first
    assert_equal true,outer.attributes[['LinesToArcs3 VectorImport','native_selected_junction_verified']]
    assert_equal false,outer.attributes[['LinesToArcs3 VectorImport','topology_connectivity_certified']]
    proof=JSON.parse(outer.attributes[['LinesToArcs3 VectorImport','native_selected_junction_readback_json']])
    assert_equal true,proof.fetch('shared_native_vertex')
    assert_equal 3,proof.fetch('shared_vertex_degree')
    assert_equal 1,outer.entities.count
    assert_equal 3,outer.entities.to_a.first.entities.grep(Sketchup::Edge).length
  end
  def test_unreviewed_t_cannot_start_transaction
    refute @tool.commit
    assert_equal 0,@model.starts
    assert_equal 0,@model.entities.count
  end
end
