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
    attr_reader :position,:edges
    def initialize(position); @position,@edges=position,[]; end
  end
  class Edge
    attr_reader :start,:end,:parent
    def initialize(a,b,parent); @start,@end,@parent=a,b,parent; a.edges<<self; b.edges<<self; end
    def valid?; true; end
    def faces; []; end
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
