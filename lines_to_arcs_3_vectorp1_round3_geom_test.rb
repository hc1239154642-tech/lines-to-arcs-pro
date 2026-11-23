# encoding: UTF-8
require 'sketchup.rb'
require 'extensions.rb'

unless file_loaded?(__FILE__)
  extension = SketchupExtension.new('Lines To Arcs 3.0 Vector Import P1 Round3 Geometry TEST', 'lines_to_arcs_3_vectorp1_round3_geom_test/loader')
  extension.description = 'LTA-011 P1 geometry transform and boundary guards, separate TEST candidate; real SketchUp host unverified.'
  extension.version = '3.0.0-beta.7-lta011-p1-round3-geometry-test.1'
  extension.creator = 'Lines To Arcs project'
  Sketchup.register_extension(extension, true)
  file_loaded(__FILE__)
end
