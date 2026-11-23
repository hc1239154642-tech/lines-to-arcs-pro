# frozen_string_literal: true
require 'minitest/autorun'
require 'json'
$LOAD_PATH.unshift(File.expand_path('stubs',__dir__))
require_relative '../lines_to_arcs_3_vectorp1_round3_geom_test/integration/vector_pdf_command'

MB_YESNO=6 unless defined?(MB_YESNO)
IDYES=6 unless defined?(IDYES)
class Numeric
  def mm; self / 25.4; end
end
module Geom
  class Point3d
    attr_reader :x,:y,:z
    def initialize(x,y,z); @x,@y,@z=x,y,z; end
    def distance(b); Math.sqrt((x-b.x)**2+(y-b.y)**2+(z-b.z)**2); end
  end
end
module Sketchup
  class Face; end
  class Edge; end
  class ArcCurve; end
end
module UI
  class << self
    attr_accessor :answer, :messages
    def messagebox(message,*); self.messages||=[];messages << message;answer||IDYES;end
  end
end

class FakeEdge < Sketchup::Edge
  attr_reader :start,:end
  def initialize(a,b)
    @start=Struct.new(:position).new(a)
    @end=Struct.new(:position).new(b)
  end
  def valid?;true;end
end
class FakeGroup
  attr_accessor :name
  attr_reader :entities,:attributes
  def initialize
    @entities=FakeEntities.new
    @attributes={}
  end
  def set_attribute(dict,key,value);@attributes[[dict,key]]=value;end
end
class FakeEntities
  include Enumerable
  attr_accessor :drop_last_edge
  def initialize;@items=[];end
  def each(&block);@items.each(&block);end
  def grep(type);@items.grep(type);end
  def add_group
    group=FakeGroup.new
    @items<<group
    group
  end
  def add_curve(points)
    array=points.each_cons(2).map { |a,b| FakeEdge.new(a,b) }
    array.pop if @drop_last_edge
    @items.concat(array)
    array
  end
  def clear;@items.clear;end
  def count;@items.length;end
end
class FakeModel
  attr_reader :entities,:commits,:aborts,:starts
  def initialize
    @entities=FakeEntities.new
    @commits=@aborts=@starts=0
  end
  def valid?;true;end
  def active_entities;@entities;end
  def active_path;[];end
  def start_operation(*);@starts+=1;true;end
  def commit_operation;@commits+=1;true;end
  def abort_operation;@aborts+=1;@entities.clear;end
  def select_tool(*);end
end
module Sketchup
  def self.active_model;Thread.current[:lta_mock_model];end
end

class VectorPDFTransactionMockTest < Minitest::Test
  def setup
    @pdf=File.expand_path('../fixtures/vector_known_circle.pdf',__dir__)
    @data=JSON.parse(File.read(File.expand_path('../fixtures/vector_known_circle.paths.json',__dir__)))
    @cal=LinesToArcs3::VectorPaths.calibration(@data,mode: :page_width_mm,page_width_mm:200)
    @model=FakeModel.new
    Thread.current[:lta_mock_model]=@model
    UI.messages=[]
    UI.answer=IDYES
    @records=[{fit:{accepted:false},points:[[0,0,0],[10,0,0],[20,0,0]],source_path:1,subpath:0,
      vector_flatness_bound_mm:0.0}]
    @root_snap=LinesToArcs3::GeometryIntegrity.snapshot_context(@model.entities,[])
    @tool=LinesToArcs3::VectorPDFPreviewTool.new(@model,@model.entities,@pdf,1,@data,@cal,@records,@root_snap,[])
  end
  def test_isolated_group_and_one_transaction
    assert @tool.commit
    assert_equal 1,@model.starts
    assert_equal 1,@model.commits
    assert_equal 0,@model.aborts
    assert_equal 1,@model.entities.count
    outer=@model.entities.to_a.first
    assert_equal false,outer.attributes[['LinesToArcs3 VectorImport','physical_total_error_certified']]
    assert_equal @data['pdf_sha256'],outer.attributes[['LinesToArcs3 VectorImport','source_sha256']]
  end
  def test_source_pdf_mutation_refuses_before_operation
    @data['pdf_sha256']='0'*64
    refute @tool.commit
    assert_equal 0,@model.starts
    assert_equal 0,@model.commits
    assert_equal 0,@model.entities.count
  end
  def test_fallback_missing_edge_aborts_operation
    # Fallback returns one Edge instead of two -> reject and roll back.
    class << @model.entities
      alias original_add_group add_group
      def add_group
        g=original_add_group
        class << g.entities
          def add_group
            s=super
            s.entities.drop_last_edge=true
            s
          end
        end
        g
      end
    end
    refute @tool.commit
    assert_equal 1,@model.starts
    assert_equal 1,@model.aborts
    assert_equal 0,@model.commits
    assert_equal 0,@model.entities.count
  end
  def test_user_cancel_does_not_open_operation
    UI.answer=0
    refute @tool.commit
    assert_equal 0,@model.starts
    assert_equal 0,@model.entities.count
  end
  def test_root_changes_during_preview_rejected
    @model.entities.add_group
    refute @tool.commit
    assert_equal 0,@model.starts
    assert_equal 1,@model.entities.count
  end

  def test_native_arc_gate_rejects_zero_arcs
    invalid=[FakeEdge.new(Geom::Point3d.new(0,0,0),Geom::Point3d.new(1,1,0))]
    assert_raises(RuntimeError) { @tool.send(:assert_native_result!,invalid,{model_type: :arc}) }
    assert_raises(RuntimeError) { @tool.send(:assert_native_result!,[],{model_type: :arc}) }
  end
  def test_native_arc_gate_accepts_exact_curve_membership
    klass=Class.new(FakeEdge) { attr_accessor :curve }
    curve=Sketchup::ArcCurve.new
    a=klass.new(Geom::Point3d.new(0,0,0),Geom::Point3d.new(1,1,0));a.curve=curve
    b=klass.new(Geom::Point3d.new(1,1,0),Geom::Point3d.new(0,2,0));b.curve=curve
    assert @tool.send(:assert_native_result!,[a,b],{model_type: :arc})
    b.curve=Sketchup::ArcCurve.new
    assert_raises(RuntimeError) { @tool.send(:assert_native_result!,[a,b],{model_type: :arc}) }
  end

end
