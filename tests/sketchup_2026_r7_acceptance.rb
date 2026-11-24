# frozen_string_literal: true
# Run in SketchUp 2026 Ruby Console. NEVER point this at a live production SKP.
# Requires both this file and r7_host_geometry.rb next to each other.
require 'json'
require 'digest'
require 'fileutils'
require 'time'
require_relative 'r7_host_geometry'

module LTAR7HostAcceptance
  module_function

  def state
    @state ||= { 'schema' => 'lta-r7-sketchup-2026-host-v1',
                 'version' => '3.0.0-beta.11-r7-test.2',
                 'host_gate' => 'NOT_RUN',
                 'manual_steps' => [], 'stages' => {} }
  end

  def assert!(truth, message)
    LinesToArcs3::R7HostGeometry.assert!(truth, message)
  end

  def normalized(path)
    expanded = File.expand_path(path.to_s).tr('\\', '/')
    # Windows filenames are case-insensitive; do not use basename comparisons.
    expanded = expanded.downcase if RUBY_PLATFORM =~ /mswin|mingw|cygwin/i
    expanded
  end

  def current_model!(expected_path)
    model = Sketchup.active_model
    assert!(model && model.valid?, 'active model missing')
    assert!(normalized(model.path) == normalized(expected_path),
            'wrong active SKP; STOP before any operation')
    model
  end

  def host_only!
    version = Sketchup.version.to_s
    assert!(version.match?(/\A26\./), "SketchUp 2026 required; current version: #{version}")
    state['host_version'] = version
    assert!(RUBY_PLATFORM =~ /mswin|mingw|cygwin/i,
            'R7 certification requires WINDOWS SketchUp 2026, not Ruby Mock/macOS')
  end

  def baseline_inventory(model)
    {
      'root_entity_count' => model.entities.to_a.length,
      'materials' => model.materials.map { |m| m.name.to_s }.sort,
      'layers' => model.layers.map { |layer| [layer.name.to_s, layer.visible? == true] }.sort,
      'definitions' => model.definitions.map { |d| d.name.to_s }.sort
    }
  end

  def capture_blank!(expected_skp_path:, expected_pdf_path:)
    host_only!
    assert!(state['stages'].empty?, 'capture a fresh blank test model before import')
    assert!(File.file?(expected_skp_path), 'blank test SKP must already be saved')
    assert!(File.file?(expected_pdf_path), 'source fixture PDF missing')
    assert!(File.basename(expected_pdf_path) == 'vector_known_circle.pdf', 'wrong source fixture')
    model = current_model!(expected_skp_path)
    assert!(model.active_entities == model.entities && (model.active_path || []).empty?,
            'test model is not at root editing context')
    @baseline = baseline_inventory(model)
    assert!(@baseline['root_entity_count'] == 0,
            'R7 baseline must be a BLANK test model, not a production document')
    @original_skp = normalized(expected_skp_path)
    @expected_pdf_sha256 = Digest::SHA256.file(expected_pdf_path).hexdigest
    state['input_pdf_sha256'] = @expected_pdf_sha256
    state['test_skp_basename'] = File.basename(expected_skp_path)
    state['baseline_inventory'] = @baseline
    record!('blank_model_baseline', @baseline)
  end

  def record!(phase, signature = nil)
    state['stages'][phase] = {
      'passed' => true, 'utc' => Time.now.utc.iso8601,
      'signature_sha256' => signature && Digest::SHA256.hexdigest(JSON.generate(signature))
    }
    puts "R7 CHECK: #{phase} verified, NOT an overall HOST PASS yet."
    true
  end

  def verify_import!(expected_skp_path:, expected_pdf_path:)
    host_only!
    assert!(state['stages'].key?('blank_model_baseline'), 'capture blank model BEFORE importing fixture PDF')
    assert!(!state['stages'].key?('import_and_native_arccurve'), 'import already checked')
    model = current_model!(@original_skp)
    assert!(normalized(expected_skp_path) == @original_skp, 'unexpected test model path')
    assert!(File.file?(expected_pdf_path) && File.basename(expected_pdf_path) == 'vector_known_circle.pdf',
            'fixture PDF missing or wrong filename')
    signature = LinesToArcs3::R7HostGeometry.verify!(model)
    source_sha = Digest::SHA256.file(expected_pdf_path).hexdigest
    assert!(signature['source_sha256_metadata'] == source_sha,
            'imported source SHA-256 differs from actual fixture PDF')
    assert!(source_sha == @expected_pdf_sha256, 'fixture PDF changed after blank baseline capture')
    @signature = signature
    record!('import_and_native_arccurve', signature)
  end

  def verify_undo!
    assert!(state['stages'].key?('import_and_native_arccurve'), 'verify import first')
    assert!(!state['stages'].key?('undo'), 'undo already verified')
    model = current_model!(@original_skp)
    assert!(model.active_entities == model.entities && (model.active_path || []).empty?,
            'wrong editing context')
    assert!(model.entities.to_a.empty?,
            'Undo must restore EXACTLY blank model root; no new or leftover entities')
    assert!(baseline_inventory(model) == @baseline,
            'Undo left behind or changed model materials, layers or component definitions')
    record!('undo', @baseline)
  end

  def verify_redo!
    assert!(state['stages'].key?('undo'), 'verify undo before redo')
    assert!(!state['stages'].key?('redo'), 'redo already verified')
    model = current_model!(@original_skp)
    signature = LinesToArcs3::R7HostGeometry.verify!(model)
    assert!(signature == @signature, 'Redo did not restore exact native geometry/metadata')
    record!('redo', signature)
  end

  def save_copy!(output_skp_path:)
    assert!(state['stages'].key?('redo'), 'verify redo before save-copy')
    assert!(!state['stages'].key?('save_copy'), 'copy already saved')
    model = current_model!(@original_skp)
    target = normalized(output_skp_path)
    assert!(File.extname(target).downcase == '.skp', 'output must be .skp')
    assert!(File.absolute_path(target) == target, 'output must be an absolute path')
    assert!(target != @original_skp, 'cannot overwrite input test SKP')
    assert!(!File.exist?(target), 'output test SKP already exists; refusing overwrite')
    assert!(Dir.exist?(File.dirname(target)), 'target directory must already exist')
    before = LinesToArcs3::R7HostGeometry.verify!(model)
    assert!(before == @signature, 'model mutated after redo')
    assert!(model.save_copy(output_skp_path), 'SketchUp save_copy returned false')
    assert!(File.file?(output_skp_path) && File.size(output_skp_path) > 0,
            'save_copy did not create nonempty SKP')
    assert!(normalized(model.path) == @original_skp,
            'save_copy must not replace active model path')
    @copy_path = target
    @copy_sha256 = Digest::SHA256.file(output_skp_path).hexdigest
    state['copy_sha256'] = @copy_sha256
    state['output_skp_basename'] = File.basename(output_skp_path)
    record!('save_copy', @signature)
  end

  def verify_reopened!(expected_copy_path:)
    assert!(state['stages'].key?('save_copy'), 'save a separate copy first')
    assert!(!state['stages'].key?('save_reopen'), 'reopen already verified')
    assert!(normalized(expected_copy_path) == @copy_path, 'unexpected reopened SKP file')
    model = current_model!(@copy_path)
    assert!(Digest::SHA256.file(expected_copy_path).hexdigest == @copy_sha256,
            'SKP file changed since save_copy')
    signature = LinesToArcs3::R7HostGeometry.verify!(model)
    assert!(signature == @signature, 'reopened geometry differs from original result')
    record!('save_reopen', signature)
  end

  def export_evidence!(json_path:)
    required = %w[blank_model_baseline import_and_native_arccurve undo redo save_copy save_reopen]
    assert!(required.all? { |s| state['stages'].dig(s, 'passed') == true },
            'cannot export a HOST PASS without all five actual stages')
    assert!(json_path.to_s.downcase.end_with?('.json'), 'evidence filename must end .json')
    assert!(!File.exist?(json_path), 'will not overwrite any existing evidence file')
    assert!(Dir.exist?(File.dirname(File.expand_path(json_path))), 'evidence directory absent')
    state['host_gate'] = 'PASS_IN_WINDOWS_SKETCHUP_2026_CANDIDATE_FOR_INDEPENDENT_REVIEW'
    state['manual_steps'] = [
      'User installed R7 TEST in SketchUp 2026 Windows, disabled older versions',
      'Captured original blank test model layer, material and definition baseline',
      'Imported exact known circle and line PDF into the captured blank test SKP',
      'Clicked SketchUp Edit > Undo and verified root, layers, materials, definitions restored',
      'Clicked SketchUp Edit > Redo and verified semantic geometry equality',
      'Used Model#save_copy into a NEW separate SKP then opened that copy',
      'Verified reopened original ArcCurve radius, center, normal, edges and source SHA'
    ]
    temp = json_path + '.tmp'
    begin
      File.open(temp, 'wb') { |f| f.write(JSON.pretty_generate(state) + "\n"); f.flush; f.fsync }
      File.rename(temp, json_path)
    ensure
      File.delete(temp) if File.exist?(temp)
    end
    puts 'R7 HOST PASS CANDIDATE. Independent reviewer + evidence SKP still needed before Stable.'
    true
  end
end

# EXPLICIT sequential manual console calls (no automatic UI clicks):
# 1. load 'C:/tests/sketchup_2026_r7_acceptance.rb'
# 2. LTAR7HostAcceptance.capture_blank!(
#      expected_skp_path:'C:/LTA_R7/blank_test.skp',
#      expected_pdf_path:'C:/LTA_R7/vector_known_circle.pdf')
#    Then import the fixture PDF at page-width 200 mm into this blank test SKP.
# 3. LTAR7HostAcceptance.verify_import!(
#      expected_skp_path:'C:/LTA_R7/blank_test.skp',
#      expected_pdf_path:'C:/LTA_R7/vector_known_circle.pdf')
# 4. In SketchUp: Edit > Undo, then LTAR7HostAcceptance.verify_undo!
# 5. In SketchUp: Edit > Redo, then LTAR7HostAcceptance.verify_redo!
# 6. LTAR7HostAcceptance.save_copy!(output_skp_path:'C:/LTA_R7/roundtrip_copy.skp')
# 7. File > Open > roundtrip_copy.skp, then
#    LTAR7HostAcceptance.verify_reopened!(expected_copy_path:'C:/LTA_R7/roundtrip_copy.skp')
# 8. LTAR7HostAcceptance.export_evidence!(json_path:'C:/LTA_R7/R7_host_evidence.json')
