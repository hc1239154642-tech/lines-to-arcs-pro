# frozen_string_literal: true
module Geom
  class Transformation
    def *(other); self; end
  end
end
class Numeric
  def to_mm; self; end unless method_defined?(:to_mm)
end
module Sketchup
  class Point
    attr_reader :x, :y, :z
    def initialize(x,y,z); @x,@y,@z=x,y,z; end
    def transform(_t); self; end
  end
  class Vertex
    @@next_id = 1
    attr_reader :position,:edges,:persistent_id
    def initialize(position); @position,@edges=position,[]; @persistent_id=(@@next_id+=1); end
  end
  class Face
    @@next_id = 100_000
    attr_reader :persistent_id
    def initialize; @persistent_id=(@@next_id+=1); end
    def valid?; true; end
  end
  class Edge
    @@next_id = 200_000
    attr_reader :start,:end,:parent,:persistent_id,:faces
    def initialize(a,b,parent)
      @start,@end,@parent=a,b,parent
      @persistent_id=(@@next_id+=1)
      @faces=[]
      a.edges<<self
      b.edges<<self
    end
    def valid?; true; end
    def curve; nil; end
  end
  class Group; end
  class ComponentInstance; end
  class Entities
    include Enumerable
    attr_reader :parent
    def initialize(parent); @parent,@items=parent,[]; end
    def add(item); @items<<item; item; end
    def each(&block); @items.each(&block); end
  end
  class Model
    attr_reader :entities
    def initialize; @entities=Entities.new(self); end
    def edit_transform; Geom::Transformation.new; end
  end
  def self.active_model; @active_model ||= Model.new; end
end
