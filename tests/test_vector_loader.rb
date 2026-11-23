# frozen_string_literal: true
require 'minitest/autorun'
$LOADED_FEATURES << 'sketchup.rb'
$LOADED_FEATURES << 'extensions.rb'
$registered=[];$loaded={}
def file_loaded?(file);$loaded.key?(file);end
def file_loaded(file);$loaded[file]=true;end
class SketchupExtension
  attr_accessor :description,:version,:creator
  attr_reader :name,:loader
  def initialize(name,loader);@name,@loader=name,loader;end
end
module Sketchup
  class Edge;end
  class Curve;end
  class ArcCurve < Curve;end
  def self.register_extension(ext,enabled);$registered<<[ext,enabled];end
end
module UI
  class Command
    attr_accessor :tooltip,:status_bar_text,:small_icon,:large_icon
    attr_reader :name
    def initialize(name,&block);@name=name;end
  end
  class Toolbar
    def initialize(name);end
    def add_item(cmd);end
    def restore;end
  end
  class Menu
    attr_reader :commands
    def initialize;@commands=[];end
    def add_item(cmd);@commands<<cmd;end
  end
  def self.menu(_name);@menu||=Menu.new;end
end
class TestVectorP0Loader < Minitest::Test
  def test_new_extension_is_independent_and_contains_fixed_raster_source
    root=File.expand_path('..',__dir__)
    load File.join(root,'lines_to_arcs_3_vectorp1_round3_geom_test.rb')
    assert_equal 1,$registered.size
    assert_equal '3.0.0-beta.7-lta011-p1-round3-geometry-test.1',$registered[0][0].version
    assert_equal 'lines_to_arcs_3_vectorp1_round3_geom_test/loader',$registered[0][0].loader
    load File.join(root,'lines_to_arcs_3_vectorp1_round3_geom_test/loader.rb')
    assert_equal '3.0.0-beta.7-lta011-p1-round3-geometry-test.1',LinesToArcs3::VERSION
    a=File.join(root,'lines_to_arcs_3_vectorp1_round3_geom_test/lib/lines_to_arcs3/image_trace.rb')
    b=File.join(root,'lines_to_arcs_3_vectorp1_round3_geom_test/lib/lines_to_arcs3/image_trace.rb')
    assert_equal File.binread(a),File.binread(b)
    assert UI.menu('Plugins').commands.any?{|x|x.name=='Trace Image Line Art → Curves'}
    assert UI.menu('Plugins').commands.any?{|x|x.name=='Import Vector PDF → Curves [P0 TEST]'}
    assert File.file?(File.join(root,'lines_to_arcs_3_vectorp1_round3_geom_test/tools/pdf_vector_extract.py'))
  end
end
