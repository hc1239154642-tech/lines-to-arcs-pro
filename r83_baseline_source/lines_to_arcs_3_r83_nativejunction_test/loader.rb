# frozen_string_literal: true
require 'sketchup.rb'
require_relative 'lib/lines_to_arcs3'
require_relative 'integration/sketchup_tool'
require_relative 'integration/image_trace_command'
require_relative 'integration/vector_pdf_command'
require_relative 'integration/vector_p1_command'
require_relative 'integration/vector_diagnostics'

unless file_loaded?(__FILE__)
  menu = UI.menu('Plugins')
  toolbar = UI::Toolbar.new('Lines To Arcs · 线转弧')
  commands = [
    ['预览并转换', '拟合所选边链，预览后确认转换', 'convert', LinesToArcs3::Commands, :preview_selection],
    ['恢复已导入群组曲线', '在选定群组/组件内恢复原生圆弧，保留原有容器与变换', 'convert', LinesToArcs3::Commands, :preview_imported_groups],
    ['诊断所选边（只读）', '查看边链保护和拟合失败原因', 'diagnose', LinesToArcs3::Commands, :diagnose_selection],
    ['图像线稿转曲线', '标定比例并提取线稿中心线', 'image_trace', LinesToArcs3::ImageTraceCommands, :trace_image],
    ['导入矢量 PDF', '读取 PDF 描边路径，可标定比例', 'vector_pdf', LinesToArcs3::VectorPDFCommands, :import_pdf],
    ['导入 PDF／SVG／DXF', '导入矢量路径，支持筛选及审核连接', 'vector_import', LinesToArcs3::VectorImportP1Commands, :import_vectors],
    ['导出矢量诊断日志', '将上一次矢量导入的诊断结果保存为 JSON', 'export_log', LinesToArcs3::VectorDiagnostics, :export_dialog]
  ]
  commands.each do |name, help, icon, handler, method|
    command = UI::Command.new(name) { handler.public_send(method) }
    command.tooltip = name
    command.status_bar_text = help
    command.small_icon = File.join(__dir__, 'assets', "#{icon}_24.png")
    command.large_icon = File.join(__dir__, 'assets', "#{icon}_32.png")
    menu.add_item(command)
    toolbar.add_item(command)
  end
  toolbar.restore
  file_loaded(__FILE__)
end
