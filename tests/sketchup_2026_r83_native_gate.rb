# frozen_string_literal: true
# R8.3 Windows SketchUp 2026 smoke gate. Uses a *dedicated blank test SKP* ONLY.
# This tests the native junction builder itself, NOT the PDF/SVG/DXF end-to-end UI.
require 'json'
require 'digest'
require 'time'
require 'sketchup.rb'
require File.join(Sketchup.find_support_file('Plugins'),
                  'lines_to_arcs_3_r83_nativejunction_test',
                  'lib','lines_to_arcs3','r83_native_topology')

module LTA_R83_HostGate
  module_function

  def assert!(ok,text)
    raise "R8.3 HOST GATE FAIL: #{text}" unless ok
  end

  def state
    @state ||= {'schema'=>'lta-r83-host-2026-v1',
                'version'=>'3.0.0-beta.12-r8-test.3',
                'host_status'=>'NOT_RUN',
                'source_adapter_end_to_end'=>'NOT_RUN',
                'stages'=>{}}
  end

  def host!
    assert!(Sketchup.version.to_s.start_with?('26.'),'must use SketchUp 2026')
    assert!(RUBY_PLATFORM =~ /mswin|mingw|cygwin/i,'Windows host required')
    state['sketchup_version']=Sketchup.version.to_s
  end

  def model_at!(path)
    model=Sketchup.active_model
    assert!(model && model.valid?,'missing active model')
    assert!(File.expand_path(model.path.to_s).downcase ==
            File.expand_path(path.to_s).downcase,'wrong active model, stop')
    assert!(model.active_entities == model.entities &&
            (model.active_path || []).empty?,'not model root')
    model
  end

  def sample_records
    [
      {points:[[0.0,0.0,0.0],[10.0,0.0,0.0]],fit:{accepted:false},
       vector_flatness_bound_mm:0.0},
      {points:[[5.0,0.0,0.0],[5.0,7.0,0.0]],fit:{accepted:false},
       vector_flatness_bound_mm:0.0}
    ]
  end

  def sample_plan
    LinesToArcs3::R83NativeTopology.prepare(
      sample_records,
      {id:'HOST-J0001',type: :t_junction,stroke_a:0,stroke_b:1,
       segment_a:0,segment_b:0})
  end

  def inventory(model)
    {
      'root_entities'=>model.entities.to_a.length,
      'materials'=>model.materials.map { |m| m.name.to_s }.sort,
      'layers'=>model.layers.map { |l| [l.name.to_s,l.visible?] }.sort,
      'definitions'=>model.definitions.map { |d| d.name.to_s }.sort
    }
  end

  def capture_blank!(path:)
    host!
    assert!(File.file?(path),'blank test SKP file missing')
    assert!(state['stages'].empty?,'open a fresh SketchUp session')
    model=model_at!(path)
    @baseline=inventory(model)
    assert!(@baseline['root_entities']==0,
            'only an empty saved TEST SKP allowed; never edit production file')
    @source_path=File.expand_path(path).downcase
    state['test_skp_filename']=File.basename(path)
    state['baseline']=@baseline
    state['stages']['blank']=true
    true
  end

  def build_fixture!
    assert!(state['stages']['blank']==true,'capture blank SKP first')
    model=model_at!(@source_path)
    assert!(inventory(model)==@baseline,'test model changed since baseline')
    @plan=sample_plan
    started=false;committed=false
    begin
      started=model.start_operation('LTA R8.3 VERIFIED TEST JUNCTION',true)
      assert!(started,'could not start SketchUp operation')
      root=model.entities.add_group
      root.name='R8.3 HOST T JUNCTION TEST ONLY'
      shared,proof=LinesToArcs3::R83NativeTopology.write!(root.entities,@plan)
      assert!(proof[:shared_native_vertex] == true && proof[:shared_vertex_degree] == 3,
              'native shared vertex degree not verified')
      assert!(model.entities.to_a.length==1,'unanticipated root geometry')
      assert!(model.commit_operation,'SketchUp failed commit_operation')
      committed=true
      state['stages']['native_write_and_readback']=true
      state['native_evidence']=proof
      true
    ensure
      model.abort_operation if started && !committed
    end
  end

  def verify_undo!
    assert!(state['stages']['native_write_and_readback']==true,'verify native write first')
    model=model_at!(@source_path)
    assert!(inventory(model)==@baseline,
            'after SketchUp Edit > Undo, materials/layers/definitions/root not restored')
    state['stages']['undo']=true
  end

  def verify_redo!
    assert!(state['stages']['undo']==true,'Undo must be checked first')
    model=model_at!(@source_path)
    assert!(model.entities.to_a.length==1,'Redo did not restore root group')
    root=model.entities.to_a.first
    shared=root.entities.to_a.first
    assert!(root.entities.to_a.length==1,'Redo created untracked extra geometry')
    proof=LinesToArcs3::R83NativeTopology.verify_group!(shared,@plan)
    assert!(proof==state['native_evidence'],'Redo native readback differs')
    state['stages']['redo']=true
  end

  def save_copy!(path:)
    assert!(state['stages']['redo']==true,'Redo stage missing')
    model=model_at!(@source_path)
    target=File.expand_path(path)
    assert!(File.extname(target).downcase=='.skp','target must be SKP')
    assert!(target.downcase!=@source_path,'cannot overwrite original blank test')
    assert!(!File.exist?(target),'refusing to overwrite an existing SKP')
    assert!(Dir.exist?(File.dirname(target)),'target directory missing')
    assert!(model.save_copy(target),'save_copy failed')
    assert!(File.file?(target) && File.size(target)>0,'copy is empty')
    assert!(File.expand_path(model.path).downcase==@source_path,
            'save_copy changed the active SKP')
    @copy_path=target.downcase
    @copy_sha=Digest::SHA256.file(target).hexdigest
    state['skp_copy_sha256']=@copy_sha
    state['copy_basename']=File.basename(target)
    state['stages']['save_copy']=true
  end

  def verify_reopen!(path:)
    assert!(state['stages']['save_copy']==true,'copy missing')
    assert!(File.expand_path(path).downcase==@copy_path,'wrong reopen SKP')
    model=model_at!(@copy_path)
    assert!(Digest::SHA256.file(path).hexdigest==@copy_sha,'saved SKP modified')
    assert!(model.entities.to_a.length==1,'reopen root geometry differs')
    root=model.entities.to_a.first
    assert!(root.entities.to_a.length==1,'unexpected geometry in reopened root')
    proof=LinesToArcs3::R83NativeTopology.verify_group!(root.entities.to_a.first,@plan)
    assert!(proof==state['native_evidence'],'reopened Vertex or Edge topology differs')
    state['stages']['save_reopen']=true
  end

  def export_json!(path:)
    required=%w[blank native_write_and_readback undo redo save_copy save_reopen]
    assert!(required.all? { |k| state['stages'][k]==true },'incomplete host checklist')
    assert!(File.extname(path).downcase=='.json','must write JSON')
    assert!(!File.exist?(path),'refuse to overwrite existing evidence')
    state['host_status']='PASS_R83_BUILDER_CANDIDATE_IN_REAL_SKETCHUP_2026'
    state['independent_review']='NOT_RUN'
    state['source_adapter_end_to_end']='NOT_RUN'
    File.write(path,JSON.pretty_generate(state)+"\n")
    puts 'R8.3 host builder PASS candidate. P1 end-to-end + independent audit still required.'
  end
end

# ONLY in a dedicated, saved, BLANK SketchUp 2026 Windows test document:
# load 'C:/LTA_R83/sketchup_2026_r83_native_gate.rb'
# LTA_R83_HostGate.capture_blank!(path:'C:/LTA_R83/blank.skp')
# LTA_R83_HostGate.build_fixture!
# Click SketchUp Edit > Undo; LTA_R83_HostGate.verify_undo!
# Click SketchUp Edit > Redo; LTA_R83_HostGate.verify_redo!
# LTA_R83_HostGate.save_copy!(path:'C:/LTA_R83/reopened_test.skp')
# Open C:/LTA_R83/reopened_test.skp, then:
# LTA_R83_HostGate.verify_reopen!(path:'C:/LTA_R83/reopened_test.skp')
# LTA_R83_HostGate.export_json!(path:'C:/LTA_R83/R83_host_evidence.json')
