# encoding: UTF-8
require 'sketchup.rb'
require 'extensions.rb'

unless file_loaded?(__FILE__)
  extension = SketchupExtension.new('Lines To Arcs 3.0 · 线转弧', 'lines_to_arcs_3_r83_nativejunction_test/loader')
  extension.description = '线稿与矢量曲线转换，支持误差检查和原生顶点连接审核。'
  extension.version = '3.0.0-beta.12-r8-test.9'
  extension.creator = 'Lines To Arcs project'
  Sketchup.register_extension(extension, true)
  file_loaded(__FILE__)
end
