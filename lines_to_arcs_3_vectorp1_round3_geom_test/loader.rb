# frozen_string_literal: true
require 'sketchup.rb'
require_relative 'lib/lines_to_arcs3'
require_relative 'integration/sketchup_tool'
require_relative 'integration/image_trace_command'
require_relative 'integration/vector_pdf_command'
require_relative 'integration/vector_p1_command'
require_relative 'integration/vector_diagnostics'

unless file_loaded?(__FILE__)
  cmd = UI::Command.new('Preview & Convert') { LinesToArcs3::Commands.preview_selection }
  cmd.tooltip = 'Lines To Arcs 3.0 Vector Import P1 TEST — Preview and Convert'
  cmd.status_bar_text = 'Strict 0.10 mm certified line, arc, helix and B-Spline fits'
  UI.menu('Plugins').add_item(cmd)
  tb = UI::Toolbar.new('Lines To Arcs 3 Vector Import P1 Round3 TEST')
  tb.add_item(cmd)
  diagnose = UI::Command.new('Diagnose Selection (read-only)') { LinesToArcs3::Commands.diagnose_selection }
  diagnose.tooltip = 'Identify rejected chains and minimize isolated spike failures without changing geometry'
  diagnose.status_bar_text = 'Read-only failure diagnosis; prints details to Ruby Console'
  UI.menu('Plugins').add_item(diagnose)
  tb.add_item(diagnose)
  trace_cmd = UI::Command.new('Trace Image Line Art → Curves') { LinesToArcs3::ImageTraceCommands.trace_image }
  trace_cmd.tooltip = 'Trace raster centerlines; image-width, two-point and ISO A0-A5/custom paper calibration; validated raw ImageRep buffer fast path; physical raster precision still needs independent proof'
  trace_cmd.status_bar_text = 'Choose image width, two points, ISO paper size or uncalibrated pixels; raster accuracy is not certified'
  trace_cmd.small_icon = File.join(__dir__, 'assets', 'image_trace_24.png')
  trace_cmd.large_icon = File.join(__dir__, 'assets', 'image_trace_32.png')
  UI.menu('Plugins').add_item(trace_cmd)
  tb.add_item(trace_cmd)
  pdf_cmd = UI::Command.new('Import Vector PDF → Curves [P0 TEST]') { LinesToArcs3::VectorPDFCommands.import_pdf }
  pdf_cmd.tooltip = 'Direct PDF stroke path import; requires Python 3 + PyMuPDF, no rasterization'
  pdf_cmd.status_bar_text = 'Stroked PDF vectors to SketchUp in separate group; mathematical fit only, physical scale requires calibration'
  pdf_cmd.small_icon = File.join(__dir__, 'assets', 'vector_pdf_24.png')
  pdf_cmd.large_icon = File.join(__dir__, 'assets', 'vector_pdf_32.png')
  UI.menu('Plugins').add_item(pdf_cmd)
  tb.add_item(pdf_cmd)
  p1_cmd = UI::Command.new('Import Vector PDF / SVG / DXF [P1 TEST]') { LinesToArcs3::VectorImportP1Commands.import_vectors }
  p1_cmd.tooltip = 'Direct vector import: layer/color filters, batch PDF, manual source-chain fallback; external Python helper'
  p1_cmd.status_bar_text = 'P1: SketchUp geometry from stroked PDF/SVG/DXF; no raster conversion and no automatic crossing guesses'
  p1_cmd.small_icon = File.join(__dir__, 'assets', 'vector_pdf_24.png')
  p1_cmd.large_icon = File.join(__dir__, 'assets', 'vector_pdf_32.png')
  UI.menu('Plugins').add_item(p1_cmd)
  tb.add_item(p1_cmd)
  log_cmd = UI::Command.new('Export Vector Diagnostic Log') { LinesToArcs3::VectorDiagnostics.export_dialog }
  log_cmd.tooltip = 'Export latest LTA-011 P1 vector import diagnostics as privacy-safe JSON'
  log_cmd.status_bar_text = 'Read-only JSON log: source hash, scale, stroke results and transaction outcome'
  log_cmd.small_icon = File.join(__dir__, 'assets', 'export_log_24.png')
  log_cmd.large_icon = File.join(__dir__, 'assets', 'export_log_32.png')
  UI.menu('Plugins').add_item(log_cmd)
  tb.add_item(log_cmd)
  tb.restore
  file_loaded(__FILE__)
end
