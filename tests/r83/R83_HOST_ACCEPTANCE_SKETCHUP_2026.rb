# frozen_string_literal: true
# Run in SketchUp 2026 Ruby Console:
# load 'C:/path/to/R83_HOST_ACCEPTANCE_SKETCHUP_2026.rb'
require 'sketchup.rb'
require 'json'

module LTA_R83_HostAcceptance
  extend self

  def assert!(condition, message)
    raise "R83 HOST ACCEPTANCE FAILED: #{message}" unless condition
  end

  def extension_root
    plugins = Sketchup.find_support_file('Plugins')
    path = File.join(plugins, 'lines_to_arcs_3_r83_nativejunction_test')
    assert!(File.directory?(path), "R83 extension folder not found: #{path}")
    path
  end

  def load_runtime!
    root = extension_root
    $LOAD_PATH.unshift(File.join(root, 'lib')) unless $LOAD_PATH.include?(File.join(root, 'lib'))
    require File.join(root, 'lib', 'lines_to_arcs3')
    require File.join(root, 'integration', 'sketchup_collector')
    require File.join(root, 'integration', 'sketchup_builder')
    require File.join(root, 'integration', 'vector_pdf_command')
    require File.join(root, 'lib', 'lines_to_arcs3', 'topology_review')
    require File.join(root, 'lib', 'lines_to_arcs3', 'junction_decisions')
    require File.join(root, 'lib', 'lines_to_arcs3', 'r83_native_topology')
    root
  end

  def record(points)
    { points: points, closed: false,
      fit: { accepted: true, model_type: :line },
      vector_flatness_bound_mm: 0.0,
      manual_topology_displacement_mm: 0.0 }
  end

  def test_native_junction(records, expected_type, expected_degree, issue_id)
    analysis = LinesToArcs3::TopologyReview.analyze(records)
    assert!(analysis[:complete], "#{issue_id}: topology analysis incomplete")
    assert!(analysis[:issues].length == 1, "#{issue_id}: duplicate/missing issue records #{analysis[:issues].inspect}")
    issue = analysis[:issues].first
    assert!(issue[:type] == expected_type, "#{issue_id}: expected #{expected_type}, got #{issue[:type]}")
    decisions = LinesToArcs3::JunctionDecisions.new(analysis)
    begin
      decisions.validate!(allow_native_connections: true)
      raise "R83 HOST ACCEPTANCE FAILED: #{issue_id} connected without a human decision"
    rescue ArgumentError
      # Expected: a connection must be explicitly approved.
    end
    decisions.choose!(1, :connect)
    decisions.validate!(allow_native_connections: true)
    records.each_with_index do |item,index|
      item[:source_path]=index+1
      item[:source_entity_handles]=["HOST-#{issue_id}-#{index+1}"]
      item[:source_entity_types]=['LINE']
    end
    plan = LinesToArcs3::R83NativeTopology.prepare(records, issue.merge(id: issue_id))
    assert!(plan[:expected_degree] == expected_degree, "#{issue_id}: wrong planned degree")
    group, evidence = LinesToArcs3::R83NativeTopology.write!(Sketchup.active_model.active_entities, plan)
    assert!(group && group.valid?, "#{issue_id}: temporary output group invalid")
    assert!(evidence[:shared_native_vertex] == true, "#{issue_id}: no shared native Vertex readback")
    assert!(evidence[:shared_vertex_degree] == expected_degree, "#{issue_id}: wrong native Vertex degree")
    source_map=JSON.parse(group.get_attribute('LinesToArcs3 VectorImport','source_handle_to_output_edge_persistent_ids_json').to_s)
    records.each_with_index do |item,index|
      ids=source_map.fetch("HOST-#{issue_id}-#{index+1}")
      assert!(!ids.empty? && ids.all? { |id| group.entities.grep(Sketchup::Edge).any? { |edge| edge.persistent_id==id } },
              "#{issue_id}: DXF/source handle was not mapped to output Edge persistent_ids")
    end
    {issue: expected_type, degree: expected_degree, edge_count: evidence[:edge_count],
     shared_native_vertex: evidence[:shared_native_vertex]}
  end


  def test_shared_topology_review_session_on_host
    records=[
      record([[0.0,0.0,0.0],[10.0,10.0,0.0]]),
      record([[0.0,10.0,0.0],[10.0,0.0,0.0]])
    ]
    records[0][:source_entity_handles]=['HOST-SESSION-A']
    records[1][:source_entity_handles]=['HOST-SESSION-B']
    session=LinesToArcs3::TopologyReviewSession.capture(records,source: :host_acceptance)
    assert!(session[:status]==:reviewed && session[:complete],
            "shared topology review did not complete: #{session.inspect}")
    assert!(session[:issues].length==1,'shared review did not find exactly one crossing')
    issue_id=session[:issues].first[:issue_id]
    assert!(LinesToArcs3::TopologyReviewSession.verify!(session,records),
            'shared review fingerprint failed on unchanged source')
    begin
      LinesToArcs3::R83NativeTopology.prepare_reviewed(records,session,issue_id)
      raise 'unapproved topology issue unexpectedly prepared'
    rescue ArgumentError => error
      raise unless error.message.include?('explicit approval')
    end
    approved=LinesToArcs3::TopologyReviewSession.approve(session,[issue_id],actor:'host_acceptance')
    plan=LinesToArcs3::R83NativeTopology.prepare_reviewed(records,approved,issue_id)
    assert!(plan[:expected_degree]==4,'approved crossing did not prepare expected native degree')
    changed=records.map { |item| item.merge(points:item[:points].map(&:dup)) }
    changed[0][:points][1][0]=11.0
    begin
      LinesToArcs3::R83NativeTopology.prepare_reviewed(changed,approved,issue_id)
      raise 'stale topology session unexpectedly prepared'
    rescue ArgumentError => error
      raise unless error.message.include?('stale')
    end
    {shared_review:true,stable_issue_id:issue_id,explicit_approval:true,
     stale_snapshot_rejected:true,native_degree:plan[:expected_degree]}
  end

  def test_shared_topology_review_session_3d_on_host
    records=[
      record([[0.0,0.0,0.0],[10.0,10.0,10.0]]),
      record([[0.0,10.0,10.0],[10.0,0.0,0.0]])
    ]
    session=LinesToArcs3::TopologyReviewSession.capture(records,source: :host_acceptance_3d)
    assert!(session[:status]==:reviewed_3d && session[:complete],
            "3D shared topology review did not complete: #{session.inspect}")
    assert!(session[:issues].length==1 && session[:issues].first[:type]=='spatial_crossing',
            "3D shared review did not classify the spatial crossing: #{session[:issues].inspect}")
    assert!(session[:native_connection_supported]==false && session[:group_geometry_welded]==false,
            '3D review incorrectly exposed native weld support')
    issue_id=session[:issues].first[:issue_id]
    begin
      LinesToArcs3::TopologyReviewSession.approve(session,[issue_id],actor:'host_acceptance')
      raise '3D spatial issue unexpectedly received native approval'
    rescue ArgumentError
      # Expected: 3D spatial review is classification-only in this release.
    end
    decisions=LinesToArcs3::JunctionDecisions.new(
      LinesToArcs3::TopologyReviewSession.analysis(records),stable_issues:session[:issues])
    begin
      decisions.choose!(1,:connect)
      raise '3D spatial issue unexpectedly accepted CONNECT'
    rescue ArgumentError
      # Expected: 3D spatial contacts can only be kept separate.
    end
    decisions.choose!(1,:keep_separate)
    assert!(decisions.snapshot[:issues].first[:choice]=='keep_separate',
            '3D keep-separate decision was not recorded')
    mutable=LinesToArcs3::TopologyReviewSession.new(records)
    assert!(mutable.issues[:status]==:reviewed_3d,'legacy mutable session lost 3D issue analysis')
    begin
      mutable.snap!(from_stroke:0,from_side:'start',to_stroke:1,to_side:'start')
      raise '3D endpoint snap unexpectedly entered planar snap path'
    rescue ArgumentError => error
      raise unless error.message.include?('3D spatial review is classification-only')
    end
    {shared_3d_review:true,issue_id:issue_id,connect_disabled:true,
     keep_separate_recorded:true,manual_planar_snap_rejected:true}
  end

  def test_aligned_endpoint_default_separate(model)
    records=[record([[0.0,0.0,0.0],[10.0,0.0,0.0]]),record([[10.0,0.0,0.0],[20.0,0.0,0.0]])]
    records[0][:source_entity_handles]=['HOST-ALIGNED-A']
    records[1][:source_entity_handles]=['HOST-ALIGNED-B']
    session=LinesToArcs3::TopologyReviewSession.capture(records,source: :host_aligned_endpoint)
    issue=session[:issues].find { |item| item[:type]=='aligned_endpoints_not_welded' }
    assert!(issue,'exact aligned endpoint contact was not detected')
    assert!(session[:requires_explicit_review]==false,'safe default-separate endpoint was incorrectly forced into mandatory review')
    decisions=LinesToArcs3::JunctionDecisions.new(LinesToArcs3::TopologyReviewSession.analysis(records),stable_issues:session[:issues])
    default=decisions.validate!(allow_native_connections:true).first
    assert!(default[:choice]==:undecided,'aligned endpoint default decision unexpectedly changed')
    begin
      LinesToArcs3::R83NativeTopology.prepare_reviewed(records,session,issue[:issue_id])
      raise 'aligned endpoints were welded without explicit CONNECT approval'
    rescue ArgumentError => error
      raise unless error.message.include?('explicit approval')
    end
    decisions.choose!(1,:connect)
    replayed=LinesToArcs3::TopologyReviewSession.apply_decisions(session,decisions.snapshot,actor:'host_acceptance')
    plan=LinesToArcs3::R83NativeTopology.prepare_reviewed(records,replayed,issue[:issue_id])
    assert!(plan[:expected_degree]==2,'aligned endpoint native plan has wrong degree')
    group,evidence=LinesToArcs3::R83NativeTopology.write!(model.active_entities,plan)
    assert!(group && group.valid?,'aligned endpoint native output Group invalid')
    assert!(evidence[:shared_native_vertex] && evidence[:shared_vertex_degree]==2,'explicit aligned endpoint CONNECT did not read back one shared degree-2 Vertex')
    {default_separate:true,explicit_connect:true,shared_vertex_degree:evidence[:shared_vertex_degree]}
  ensure
    group.erase! if group && group.valid?
  end

  def test_spatial_endpoint_to_segment_review
    records=[record([[5.0,0.05,0.0],[5.0,-5.0,0.0]]),record([[0.0,0.0,0.0],[10.0,0.0,0.0],[10.0,0.0,1.0]])]
    session=LinesToArcs3::TopologyReviewSession.capture(records,source: :host_3d_endpoint_gap)
    assert!(session[:status]==:reviewed_3d && session[:complete],'3D endpoint-to-segment review session did not complete')
    assert!(session[:issues].length==1 && session[:issues].first[:type]=='spatial_endpoint_to_segment_gap',"3D endpoint-to-segment gap was not uniquely classified: #{session[:issues].inspect}")
    decisions=LinesToArcs3::JunctionDecisions.new(LinesToArcs3::TopologyReviewSession.analysis(records),stable_issues:session[:issues])
    begin
      decisions.validate!(allow_native_connections:true)
      raise '3D endpoint-to-segment gap passed without KEEP SEPARATE'
    rescue ArgumentError
      # Expected: every 3D spatial contact requires an explicit separation decision.
    end
    begin
      decisions.choose!(1,:connect)
      raise '3D endpoint-to-segment gap unexpectedly allowed CONNECT'
    rescue ArgumentError
      # Expected: 3D spatial issues are classification-only.
    end
    decisions.choose!(1,:keep_separate)
    replayed=LinesToArcs3::TopologyReviewSession.apply_decisions(session,decisions.snapshot,actor:'host_acceptance')
    assert!(replayed[:decisions].first[:decision]=='keep_separate','3D endpoint-to-segment KEEP SEPARATE was not persisted')
    {issue_type:'spatial_endpoint_to_segment_gap',connect_disabled:true,keep_separate_persisted:true}
  end

  # Two independently approved crossings on one source stroke are
  # constructed in one native graph and retain source-handle -> Edge IDs.
  def test_native_multi_junction_batch(model)
    records=[
      record([[0.0,0.0,0.0],[10.0,0.0,0.0],[20.0,0.0,0.0]]),
      record([[5.0,-5.0,0.0],[5.0,5.0,0.0]]),
      record([[15.0,-5.0,0.0],[15.0,5.0,0.0]])
    ]
    records.each_with_index do |item,index|
      item[:source_path]=index+1
      handle="HOST-BATCH-#{index+1}"
      item[:source_entity_handles]=[handle]
      item[:source_entity_types]=['LINE']
      item[:source_entity_segments]=[{
        source_entity_handle:handle,source_entity_type:'LINE',source_entity_segment_index:0,
        source_geometry:{'source_segment_type'=>'line','p'=>item[:points]}
      }]
    end
    analysis=LinesToArcs3::TopologyReview.analyze(records)
    assert!(analysis[:complete],'multi-junction topology analysis incomplete')
    issues=analysis[:issues].each_with_index.map do |issue,index|
      issue.merge(id:"HOST-BATCH-JUNCTION-#{index+1}")
    end
    assert!(issues.length==2 && issues.all? { |issue| issue[:type]==:crossing },
            "expected two approved crossings, got #{issues.inspect}")
    plan=LinesToArcs3::R83NativeTopology.prepare_batch(
      records,issues,other_issues:issues)
    assert!(plan[:junctions].length==2,'batch graph did not retain both junctions')
    assert!(plan[:connected_source_indices]==[0,1,2],'batch graph source membership mismatch')
    group,evidence=LinesToArcs3::R83NativeTopology.write!(
      model.active_entities,plan)
    assert!(group && group.valid?,'multi-junction native output group invalid')
    assert!(evidence[:shared_native_vertices] && evidence[:junction_count]==2,
            'multi-junction native Vertex readback failed')
    assert!(group.entities.grep(Sketchup::Edge).length==plan[:expected_edge_count],
            'multi-junction output Edge count mismatch')
    source_map=JSON.parse(group.get_attribute(
      'LinesToArcs3 VectorImport','source_handle_to_output_edge_persistent_ids_json').to_s)
    records.each_with_index do |_item,index|
      ids=source_map.fetch("HOST-BATCH-#{index+1}")
      assert!(!ids.empty? && ids.all? do |id|
        group.entities.grep(Sketchup::Edge).any? { |edge| edge.persistent_id==id }
      end,"multi-junction source handle HOST-BATCH-#{index+1} has no valid output Edge mapping")
    end
    segment_map=JSON.parse(group.get_attribute(
      'LinesToArcs3 VectorImport','source_entity_segment_to_output_edge_persistent_ids_json').to_s)
    assert!(segment_map.length==records.length,
            'native graph did not persist one DXF source segment mapping per source stroke')
    segment_map.each do |row|
      expected=source_map.fetch(row['source_entity_handle'])
      assert!(row['output_edge_persistent_ids'].sort==expected.sort &&
              row['mapping_scope']=='source_stroke_graph',
              'native graph source segment mapping does not match its source-stroke Edge set')
    end
    {multi_junction_batch:true,junctions:evidence[:junction_count],
     edges:evidence[:edge_count],source_handles_mapped:source_map.keys.length}
  ensure
    group.erase! if group && group.valid?
  end

  # Exercise the real SketchUp transaction path before the outer host-test
  # operation begins. A forced geometry failure must restore every source Edge.
  def test_transaction_failure_rolls_back_and_success_preserves_attributes(model)
    group = model.active_entities.add_group
    entities = group.entities
    edges = (0...4).map do |i|
      entities.add_line(Geom::Point3d.new(i * 10.0.mm, 0, 0),
                        Geom::Point3d.new((i + 1) * 10.0.mm, 0, 0))
    end
    edges.first.set_attribute('LTA R83 Acceptance', 'rollback_probe', 'keep-me')
    chains = LinesToArcs3::SketchUpCollector.collect_selection(edges, model: model)
    chain = chains.find { |item| item[:accepted] }
    assert!(chain && chain[:points].length == 5, 'transaction fixture was not collected as one 5-point chain')
    fit = LinesToArcs3::HybridEngine.new(enable_helix: false, enable_spline: false).fit(chain[:points])
    assert!(fit[:accepted] && fit[:model_type] == :line, "transaction fixture fit failed: #{fit.inspect}")

    before_count = entities.length
    before = LinesToArcs3::GeometryIntegrity.snapshot_edges(edges)
    singleton = LinesToArcs3::SketchUpBuilder.singleton_class
    original_create = LinesToArcs3::SketchUpBuilder.method(:create)
    injected = false
    begin
      singleton.send(:define_method, :create) do |*args, **kwargs|
        original_create.call(*args, **kwargs)
        raise 'LTA_R83_INJECTED_CREATE_FAILURE_AFTER_OUTPUT'
      end
      begin
        LinesToArcs3::SketchUpBuilder.replace_transactionally(model, entities, edges, fit)
      rescue StandardError => e
        injected = e.message.include?('LTA_R83_INJECTED_CREATE_FAILURE_AFTER_OUTPUT')
      end
    ensure
      singleton.send(:define_method, :create, original_create)
    end
    assert!(injected, 'fault injection did not fail after real geometry had been created')
    assert!(entities.length == before_count, 'failed conversion did not restore the original entity count')
    assert!(edges.all?(&:valid?), 'failed conversion invalidated original source Edges')
    after = LinesToArcs3::GeometryIntegrity.snapshot_edges(edges)
    LinesToArcs3::GeometryIntegrity.check_edge_snapshots!(before, after, label: 'rollback source')
    assert!(edges.first.get_attribute('LTA R83 Acceptance', 'rollback_probe') == 'keep-me',
            'rollback lost original source attributes')

    converted = LinesToArcs3::SketchUpBuilder.replace_transactionally(model, entities, edges, fit)
    assert!(converted && !converted.empty? && converted.all?(&:valid?),
            'normal transactional replacement did not return valid output')
    assert!(converted.first.get_attribute('LTA R83 Acceptance', 'rollback_probe') == 'keep-me',
            'successful replacement did not preserve source attributes')
    expected_after_success = before_count - edges.length + converted.length
    assert!(entities.length == expected_after_success, 'successful replacement left an unexpected entity count')
    {injected_create_failure_rolled_back: true, source_attributes_restored: true,
     successful_replacement: true, output_edges: converted.length}
  ensure
    singleton.send(:define_method, :create, original_create) if singleton && original_create
    group.erase! if group && group.valid?
  end


  # Real selected-Group recovery path: the Group and its transform survive,
  # while only its source Edge chain is replaced by a native ArcCurve.
  def test_group_recovery_transaction(model)
    group=model.active_entities.add_group
    transform=Geom::Transformation.translation(Geom::Vector3d.new(100.mm,20.mm,0))
    group.transformation=transform
    original_transform=group.transformation.to_a
    source_edges=(0...64).map do |i|
      a=Math::PI*0.5*i/64.0
      b=Math::PI*0.5*(i+1)/64.0
      group.entities.add_line(
        Geom::Point3d.new(1000.0*Math.cos(a).mm,1000.0*Math.sin(a).mm,0),
        Geom::Point3d.new(1000.0*Math.cos(b).mm,1000.0*Math.sin(b).mm,0))
    end
    source_edges.first.set_attribute('LTA R83 Acceptance','group_recovery_probe','preserve')
    source_edges.each_with_index do |edge,index|
      edge.set_attribute('LinesToArcs3 Provenance','schema','lta-r83-vector-provenance-v1')
      handle="DXF-GROUP-#{index+1}"
      edge.set_attribute('LinesToArcs3 Provenance','source_entity_handles_json',JSON.generate([handle]))
      edge.set_attribute('LinesToArcs3 Provenance','source_entity_types_json',JSON.generate(['LWPOLYLINE']))
      edge.set_attribute('LinesToArcs3 Provenance','source_entity_segments_json',JSON.generate([
        {source_document_sha256:'c'*64,source_entity_handle:handle,source_entity_type:'LWPOLYLINE',
         source_entity_segment_index:index,
         source_geometry:{source_segment_type:'line',p:[[index.to_f,0.0],[index.to_f+1.0,0.0]]}}
      ]))
    end
    source_persistent_ids=source_edges.map(&:persistent_id).sort
    group_persistent_id=group.persistent_id
    collected=LinesToArcs3::SketchUpCollector.collect_selection([group],model:model)
    chain=collected.find { |item| item[:accepted] }
    assert!(chain && chain[:points].length==65,'selected Group was not collected as one transformed chain')
    fit=LinesToArcs3::HybridEngine.new(enable_helix:false,enable_spline:false).fit(chain[:points])
    assert!(fit[:accepted] && fit[:model_type]==:arc,"selected Group arc fit failed: #{fit.inspect}")
    vertices=chain[:source_edges].flat_map { |edge| [edge.start,edge.end] }.uniq
    record=chain.merge(fit:fit,source_vertices:vertices,
      source_vertex_positions:vertices.map { |vertex| Geom::Point3d.new(vertex.position) },
      path:(model.active_path || [])+Array(chain[:path]))
    review_session=LinesToArcs3::TopologyReviewSession.capture([record],source: :host_group_recovery)
    assert!(review_session[:complete] && review_session[:status]==:reviewed,
            'Group recovery topology session did not complete')
    record[:topology_review_session_json]=JSON.generate(
      LinesToArcs3::TopologyReviewSession.report(review_session))
    record[:topology_review_decisions_json]=JSON.generate(
      schema:'lta-r3-topology-human-decisions-v1',decisions:[])
    snapshot=LinesToArcs3::GeometryIntegrity.snapshot_context(group.entities,chain[:source_edges])
    progress=[]
    output=LinesToArcs3::SketchUpBuilder.replace_batch_transactionally(
      model,[record],expected_integrity:{group.entities=>snapshot}) { |done| progress << done }
    assert!(progress==[1],'Group recovery progress did not report the successfully written chain')
    recovered=LinesToArcs3::SketchUpCollector.collect_selection([group],model:model)
    assert!(recovered.any? { |entry| entry[:reason]==:native_arc_protected } &&
            recovered.none? { |entry| entry[:accepted] },
            'reselecting the recovered native arc must not schedule another conversion')
    assert!(group.valid?,'selected Group container was destroyed')
    assert!(group.transformation.to_a==original_transform,'selected Group transformation changed')
    assert!(!output.empty? && output.all? { |edge| edge.valid? && edge.curve.is_a?(Sketchup::ArcCurve) },
            'selected Group did not receive a native ArcCurve')
    assert!(output.first.get_attribute('LTA R83 Acceptance','group_recovery_probe')=='preserve',
            'selected Group source attributes were not preserved')
    output.each do |edge|
      provenance=edge.attribute_dictionary('LinesToArcs3 Provenance',false)
      assert!(provenance && provenance['schema']=='lta-r83-sketchup-provenance-v1',
              'Group recovery output has no provenance schema')
      recovered_ids=JSON.parse(provenance['source_edge_persistent_ids_json'].to_s)
      assert!(recovered_ids==source_persistent_ids,
              'Group recovery did not retain the complete source Edge persistent_id set')
      path_ids=JSON.parse(provenance['source_container_path_persistent_ids_json'].to_s)
      assert!(path_ids.include?(group_persistent_id),
              'Group recovery provenance omitted the source Group persistent_id')
      assert!(provenance['upstream_schema']=='lta-r83-vector-provenance-v1',
              'Group recovery did not retain the upstream DXF/vector provenance schema')
      upstream_handles=JSON.parse(provenance['source_entity_handles_json'].to_s)
      assert!(!upstream_handles.empty? && upstream_handles.all? { |handle| handle.start_with?('DXF-GROUP-') },
              'Group recovery lost upstream DXF entity handles')
      assert!(provenance['source_mapping_method']=='source_group_recovery_many_to_many',
              'DXF source segment to recovered output mapping was not labelled many-to-many')
      assert!(provenance['nearest_source_edge_mapping_method']=='nearest_source_edge_midpoint_hint',
              'nearest Edge correspondence was not explicitly labelled as a hint')
      output_id=provenance['source_output_edge_persistent_id'].to_i
      assert!(output_id==edge.persistent_id,
              'Group recovery output Edge persistent_id was not stored accurately')
      hint_id=provenance['source_edge_persistent_id_hint'].to_i
      assert!(source_persistent_ids.include?(hint_id),
              'Group recovery nearest-source Edge hint is outside the recorded source ID set')
      document_output_map=JSON.parse(provenance['source_document_handle_to_output_edge_persistent_ids_json'].to_s)
      handle_output_map=JSON.parse(provenance['source_handle_to_output_edge_persistent_ids_json'].to_s)
      assert!(!document_output_map.empty? && !handle_output_map.empty?,
              'Group recovery did not persist imported DXF handle → recovered output Edge indexes')
      assert!(provenance['source_document_sha256']=='c'*64,
              'Group recovery did not retain the source document SHA-256')
      document_handle_map=JSON.parse(provenance['source_document_handle_to_imported_edge_persistent_ids_json'].to_s)
      assert!(document_handle_map.keys.length==source_edges.length,
              'Group recovery document-scoped handle index is incomplete')
      imported_map=JSON.parse(provenance['source_entity_segment_to_imported_edge_persistent_ids_json'].to_s)
      recovered_map=JSON.parse(provenance['source_entity_segment_to_output_edge_persistent_ids_json'].to_s)
      assert!(imported_map.length==source_edges.length && recovered_map.length==source_edges.length,
              'Group recovery did not preserve every DXF source segment bridge row')
      imported_map.each do |row|
        assert!(row['source_document_sha256']=='c'*64,
                'DXF source segment mapping lost its source document identity')
        scoped_key="#{row['source_document_sha256']}:#{row['source_entity_handle']}"
        expected_output_ids=output.map(&:persistent_id).sort
        assert!(document_handle_map[scoped_key]==row['imported_edge_persistent_ids'],
                'document-scoped DXF handle index does not match imported Edge IDs')
        assert!(document_output_map[scoped_key]==expected_output_ids,
                'document-scoped DXF handle index does not match recovered output Edge IDs')
        assert!(handle_output_map[row['source_entity_handle']]==expected_output_ids,
                'DXF handle index does not match recovered output Edge IDs')
        assert!(row['imported_edge_persistent_ids'].length==1 &&
                source_persistent_ids.include?(row['imported_edge_persistent_ids'].first),
                'DXF segment → imported SketchUp Edge persistent_id mapping is invalid')
        assert!(row['recovered_output_edge_persistent_ids'].sort==output.map(&:persistent_id).sort,
                'DXF segment → recovered output Edge persistent_id mapping is incomplete')
        assert!(row['mapping_scope']=='source_group_recovery_many_to_many',
                'Group Recovery source segment mapping scope is mislabeled')
      end
      review=edge.attribute_dictionary('LinesToArcs3 TopologyReview',false)
      assert!(review && review['schema']=='lta-r3-topology-review-v1',
              'Group recovery output did not persist the shared topology review schema')
      assert!(review['session_json']==record[:topology_review_session_json] &&
              review['decisions_json']==record[:topology_review_decisions_json],
              'Group recovery output topology review metadata readback mismatch')
    end
    assert!(LinesToArcs3::Commands.respond_to?(:preview_imported_groups),
            'selected Group recovery command is not registered in Commands')
    {selected_group_recovery:true,group_preserved:true,transform_preserved:true,
     native_arc_curve:true,output_edges:output.length}
  ensure
    group.erase! if group && group.valid?
  end

  # Face-boundary conversion is copy-only. Fault injection and Undo/Redo must
  # leave the original Face and boundary Edges intact.
  def test_face_boundary_copy_only_conversion(model)
    entities = model.active_entities
    radius = 150.mm
    points = (0...96).map do |index|
      angle = 2.0 * Math::PI * index / 96.0
      Geom::Point3d.new(radius * Math.cos(angle), radius * Math.sin(angle), 0)
    end
    face = entities.add_face(points)
    assert!(face && face.valid?, 'could not create face-boundary circle fixture')
    source_edges = face.edges.dup
    before_area = face.area
    chain = LinesToArcs3::SketchUpCollector.collect_selection(source_edges, model: model).find { |item| item[:accepted] }
    assert!(chain && chain[:copy_only] && chain[:copy_only_reasons].include?(:face_boundary_protected),
            'face boundary was not classified as copy-only')
    fit = LinesToArcs3::HybridEngine.new(enable_helix: false, enable_spline: false).fit(chain[:points])
    assert!(fit[:accepted] && fit[:model_type] == :closed_circle, "face boundary did not fit a circle: #{fit.inspect}")
    vertices = source_edges.flat_map { |edge| [edge.start, edge.end] }.uniq
    record = chain.merge(fit: fit, copy_only: true, source_vertices: vertices,
      source_vertex_positions: vertices.map { |vertex| Geom::Point3d.new(vertex.position) })
    integrity = {chain[:entities] => LinesToArcs3::GeometryIntegrity.snapshot_context(chain[:entities], source_edges)}
    groups_before = entities.grep(Sketchup::Group).length

    ENV['LTA_R83_INJECTED_COPY_FAILURE_AFTER_OUTPUT'] = '1'
    failure = nil
    begin
      LinesToArcs3::SketchUpBuilder.copy_batch_transactionally(
        model, [record], tolerance_mm: 0.10, expected_integrity: integrity)
    rescue StandardError => error
      failure = error
    ensure
      ENV.delete('LTA_R83_INJECTED_COPY_FAILURE_AFTER_OUTPUT')
    end
    assert!(failure && failure.message.include?('injected copy-only failure'),
            'copy-only post-output fault injection did not fail')
    assert!(face.valid? && source_edges.all?(&:valid?) && (face.area - before_area).abs < 1.0e-9,
            'copy-only failure changed or removed the original Face/Edges')
    assert!(entities.grep(Sketchup::Group).length == groups_before,
            'copy-only failure left a partial output Group')

    output = LinesToArcs3::SketchUpBuilder.copy_batch_transactionally(
      model, [record], tolerance_mm: 0.10, expected_integrity: integrity)
    group = output.fetch(:group)
    output_edges = output.fetch(:edges)
    assert!(group.valid? && !output_edges.empty?, 'copy-only conversion did not create an output Group')
    assert!(output_edges.all? { |edge| edge.valid? && edge.curve.is_a?(Sketchup::ArcCurve) },
            'copy-only conversion did not create native ArcCurve output')
    assert!(face.valid? && source_edges.all?(&:valid?) && (face.area - before_area).abs < 1.0e-9,
            'copy-only success changed or removed the original Face/Edges')

    model.undo
    assert!(!group.valid? && face.valid? && source_edges.all?(&:valid?),
            'Undo did not remove only the copy Group while preserving the original Face')
    model.redo
    assert!(group.valid? && face.valid? && source_edges.all?(&:valid?),
            'Redo did not restore the copy Group without changing the original Face')

    {face_boundary_copy_only:true, original_face_preserved:true,
     original_edge_count:source_edges.length, output_native_arc_edges:output_edges.length,
     undo_redo:true, fault_injection_rollback:true}
  ensure
    ENV.delete('LTA_R83_INJECTED_COPY_FAILURE_AFTER_OUTPUT')
    cleanup_entities = [group, face, *Array(source_edges)].select do |entity|
      entity && entity.valid?
    end
    unless cleanup_entities.empty?
      model.start_operation('R83 copy-only host fixture cleanup', true)
      entities.erase_entities(cleanup_entities)
      model.commit_operation
    end
  end


  # KEEP SEPARATE is a hard invariant. A source topology conflict must abort
  # before creating a result Group; it must never silently split the batch.
  def test_keep_separate_shared_vertex_blocks_entire_batch(model)
    entities=model.active_entities
    source=entities.add_group
    left=source.entities.add_line([0,0,0],[10.mm,0,0])
    right=source.entities.add_line([10.mm,0,0],[10.mm,10.mm,0])
    shared_ids=[left.start.persistent_id,left.end.persistent_id] &
      [right.start.persistent_id,right.end.persistent_id]
    assert!(left && right && !shared_ids.empty?,
            'host fixture did not create a shared native Vertex')
    fit_left={accepted:true,model_type: :line,algorithm: :host_probe,
      start_point:[0.0,0.0,0.0],end_point:[10.0,0.0,0.0],max_error:0.0}
    fit_right={accepted:true,model_type: :line,algorithm: :host_probe,
      start_point:[10.0,0.0,0.0],end_point:[10.0,10.0,0.0],max_error:0.0}
    records=[
      {entities:source.entities,path:[source],transform:source.transformation,
       source_edges:[left],points:[[0.0,0.0,0.0],[10.0,0.0,0.0]],fit:fit_left},
      {entities:source.entities,path:[source],transform:source.transformation,
       source_edges:[right],points:[[10.0,0.0,0.0],[10.0,10.0,0.0]],fit:fit_right}
    ]
    before=entities.grep(Sketchup::Group).map(&:persistent_id).sort
    error=nil
    begin
      LinesToArcs3::SketchUpBuilder.copy_batch_transactionally(model,records,tolerance_mm:0.10)
    rescue StandardError=>e
      error=e
    end
    assert!(error && error.message.include?('share native Vertex'),
            'KEEP SEPARATE conflict was not refused')
    assert!(entities.grep(Sketchup::Group).map(&:persistent_id).sort==before,
            'topology conflict created a partial result Group')
    assert!(source.valid? && left.valid? && right.valid?,
            'topology conflict modified the source geometry')
    {shared_native_vertex_blocked:true,source_preserved:true,no_partial_group:true}
  ensure
    source.erase! if source && source.valid?
  end

  # Same ComponentDefinition Edges are reused by two instances. Their source
  # persistent_ids repeat, but instance paths and world transforms differ.
  # A separate transformed Group is mixed into the same single output batch.
  def test_nested_component_and_group_transforms_one_result_group(model)
    entities=model.active_entities
    definition=model.definitions.add('LTA R83 Contextual Transform Probe')
    nested=definition.entities.add_group
    points=[[0,0,0],[10.mm,0,0],[20.mm,0,0],[30.mm,0,0]]
    points.each_cons(2) { |a,b| nested.entities.add_line(a,b) }
    nested.transformation=Geom::Transformation.translation(Geom::Vector3d.new(5.mm,3.mm,0))
    rotate_a=Geom::Transformation.rotation(ORIGIN,Z_AXIS,Math::PI/3.0)
    scale_a=Geom::Transformation.scaling(1.5,0.75,1.0)
    move_a=Geom::Transformation.translation(Geom::Vector3d.new(200.mm,50.mm,0))
    transform_a=move_a*rotate_a*scale_a
    rotate_b=Geom::Transformation.rotation(ORIGIN,Z_AXIS,-Math::PI/4.0)
    mirror_scale_b=Geom::Transformation.scaling(-1.0,2.0,1.0)
    move_b=Geom::Transformation.translation(Geom::Vector3d.new(-150.mm,120.mm,20.mm))
    transform_b=move_b*rotate_b*mirror_scale_b
    first=entities.add_instance(definition,transform_a)
    second=entities.add_instance(definition,transform_b)
    separate_group=entities.add_group
    group_points=[[0,0,0],[0,15.mm,0],[0,30.mm,0],[0,45.mm,0]]
    group_points.each_cons(2) { |a,b| separate_group.entities.add_line(a,b) }
    separate_group.transformation=Geom::Transformation.translation(Geom::Vector3d.new(500.mm,-100.mm,0))*
      Geom::Transformation.rotation(ORIGIN,Z_AXIS,Math::PI/6.0)

    selected=[first,second,separate_group]
    chains=LinesToArcs3::SketchUpCollector.collect_selection(selected,model:model)
      .select { |item| item[:accepted] }
    assert!(chains.length==3,"expected three source contexts, got #{chains.length}")
    records=chains.map do |chain|
      fit=LinesToArcs3::HybridEngine.new(enable_helix:false,enable_spline:false).fit(chain[:points])
      assert!(fit[:accepted] && fit[:model_type]==:line,"transformed line fit failed: #{fit.inspect}")
      vertices=chain[:source_edges].flat_map { |edge| [edge.start,edge.end] }.uniq
      chain.merge(fit:fit,source_vertices:vertices,
        source_vertex_positions:vertices.map { |vertex| Geom::Point3d.new(vertex.position) })
    end
    # Same ComponentDefinition edge IDs must occur twice, distinguished by
    # their full instance paths rather than rejected as duplicate sources.
    component_rows=records.select { |row| row[:path].any? { |item| item.equal?(first) || item.equal?(second) } }
    assert!(component_rows.length==2,'component instance paths were not retained')
    source_ids=component_rows.map { |row| row[:source_edges].map(&:persistent_id) }
    assert!(source_ids[0]==source_ids[1],'fixture did not reuse ComponentDefinition Edge persistent_ids')
    before=entities.grep(Sketchup::Group).map(&:persistent_id).sort
    output=LinesToArcs3::SketchUpBuilder.copy_batch_transactionally(model,records,tolerance_mm:0.10)
    group=output.fetch(:group)
    output_edges=output.fetch(:edges)
    assert!(group.valid? && entities.grep(Sketchup::Group).include?(group),
            'mixed transformed output Group missing from active Entities')
    assert!(group.entities.grep(Sketchup::Group).empty? &&
            group.entities.grep(Sketchup::ComponentInstance).empty?,
            'result Group contains nested Group or ComponentInstance')
    assert!(entities.grep(Sketchup::Group).map(&:persistent_id).sort==(before+[group.persistent_id]).sort,
            'conversion did not create exactly one result Group')
    assert!(output_edges.all? { |edge| edge.valid? && edge.parent==group.entities.parent },
            'an output Edge escaped the unified result Group')
    assert!(output_edges.length==3,'three source contexts did not produce three output lines')
    result_dict='LinesToArcs3 Result'
    assert!(group.get_attribute(result_dict,'source_chain_count')==3,'source chain metadata incorrect')
    assert!(group.get_attribute(result_dict,'source_edge_count')==9,'source Edge metadata incorrect')
    assert!(group.get_attribute(result_dict,'result_group_persistent_id')==group.persistent_id,
            'result Group persistent_id metadata incorrect')
    assert!(group.get_attribute(result_dict,'max_error_bound_mm').is_a?(Numeric),
            'error upper bound metadata missing')
    fingerprint=group.get_attribute(result_dict,'input_fingerprint_sha256').to_s
    assert!(fingerprint.match?(/\A[0-9a-f]{64}\z/),'fingerprint metadata invalid')
    transforms=JSON.parse(group.get_attribute(result_dict,'transform_matrices_json').to_s)
    assert!(transforms.length==3,'per-chain transform metadata incomplete')
    # Read back every metadata field against the exact source records.
    source_ids=JSON.parse(group.get_attribute(result_dict,'source_edge_ids_json').to_s)
    contexts=JSON.parse(group.get_attribute(result_dict,'source_contexts_json').to_s)
    transforms=JSON.parse(group.get_attribute(result_dict,'transform_matrices_json').to_s)
    fit_parameters=JSON.parse(group.get_attribute(result_dict,'fit_parameters_json').to_s)
    source_info=JSON.parse(group.get_attribute(result_dict,'source_info_json').to_s)
    output_types=JSON.parse(group.get_attribute(result_dict,'output_types_json').to_s)
    assert!(source_ids.length==records.length && contexts.length==records.length &&
            transforms.length==records.length && fit_parameters.length==records.length &&
            source_info.length==records.length,
            'result Group metadata arrays do not match the input chain count')
    records.each_with_index do |row,index|
      expected_ids=row[:source_edges].map(&:persistent_id).sort
      assert!(source_ids[index].sort==expected_ids &&
              source_info[index]['source_edge_ids'].sort==expected_ids,
              "source Edge persistent_id metadata mismatch for chain #{index+1}")
      expected_context=row[:path].map(&:persistent_id)
      assert!(contexts[index]==expected_context &&
              source_info[index]['context_path_ids']==expected_context,
              "source instance path metadata mismatch for chain #{index+1}")
      assert!(transforms[index]['source']==row[:transform].to_a &&
              transforms[index]['output_context']==model.edit_transform.to_a,
              "source/output transform metadata mismatch for chain #{index+1}")
      assert!(fit_parameters[index]['model_type']==row[:fit][:model_type].to_s &&
              fit_parameters[index]['algorithm']==row[:fit][:algorithm].to_s,
              "fit parameter metadata mismatch for chain #{index+1}")
    end
    assert!(output_types=={'line'=>3},'output type counts metadata mismatch')
    assert!(group.get_attribute(result_dict,'max_error_bound_mm').is_a?(Numeric),
            'maximum error bound metadata missing')
    # Verify both native endpoints in world coordinates; checking only Edge.start
    # can miss a malformed or truncated output segment.
    records.zip(output_edges).each do |row,edge|
      actual_start=[edge.start.position.x.to_mm,edge.start.position.y.to_mm,edge.start.position.z.to_mm]
      actual_end=[edge.end.position.x.to_mm,edge.end.position.y.to_mm,edge.end.position.z.to_mm]
      expected_start=row[:fit][:start_point]
      expected_end=row[:fit][:end_point]
      direct=LinesToArcs3::SpatialMath.distance(actual_start,expected_start)<=0.001 &&
        LinesToArcs3::SpatialMath.distance(actual_end,expected_end)<=0.001
      reverse=LinesToArcs3::SpatialMath.distance(actual_start,expected_end)<=0.001 &&
        LinesToArcs3::SpatialMath.distance(actual_end,expected_start)<=0.001
      assert!(direct || reverse,
              'both output endpoints do not match the transformed world-space fit')
    end
    before_repeat=entities.grep(Sketchup::Group).map(&:persistent_id).sort
    existing_output_snapshot=output_edges.map do |edge|
      [edge.persistent_id,edge.start.position.to_a,edge.end.position.to_a]
    end.sort_by(&:first)
    source_snapshot=records.flat_map { |row| row[:source_edges] }.uniq.map do |edge|
      [edge.persistent_id,edge.start.position.to_a,edge.end.position.to_a]
    end.sort_by(&:first)
    duplicate_error=nil
    begin
      LinesToArcs3::SketchUpBuilder.copy_batch_transactionally(model,records,tolerance_mm:0.10)
    rescue StandardError=>e
      duplicate_error=e
    end
    assert!(duplicate_error && duplicate_error.message.include?('相同输入已经生成结果组'),
            'repeated source batch created a duplicate result')
    assert!(entities.grep(Sketchup::Group).map(&:persistent_id).sort==before_repeat,
            'duplicate rejection changed result Group inventory')
    assert!(output_edges.all?(&:valid?) &&
            output_edges.map { |edge| [edge.persistent_id,edge.start.position.to_a,edge.end.position.to_a] }
              .sort_by(&:first)==existing_output_snapshot,
            'duplicate rejection modified the existing result Group geometry')
    current_source_snapshot=records.flat_map { |row| row[:source_edges] }.uniq.map do |edge|
      [edge.persistent_id,edge.start.position.to_a,edge.end.position.to_a]
    end.sort_by(&:first)
    assert!(current_source_snapshot==source_snapshot,
            'duplicate rejection modified original source Edge geometry')
    {nested_component_contexts:2,mixed_group_contexts:1,rotation:true,mirror:true,
     nonuniform_scale:true,one_result_group:true,duplicate_blocked:true,output_edges:output_edges.length}
  ensure
    group.erase! if group && group.valid?
    [first,second,separate_group].each { |entity| entity.erase! if entity && entity.valid? }
    model.definitions.remove(definition) if definition && definition.valid? && definition.count_used_instances==0
  end

  # Every accepted chain type, including ordinary non-face Edges and
  # protected Face boundaries, must be written into exactly one root Group.
  # No chain-specific or curve-type-specific child Groups are permitted.
  def test_all_converted_chains_share_one_output_group(model)
    entities = model.active_entities
    radius = 500.mm
    arc_points = (0..32).map do |index|
      angle = (Math::PI / 2.0) * index / 32.0
      Geom::Point3d.new(2400.mm + radius * Math.cos(angle), radius * Math.sin(angle), 0)
    end
    plain_edges = arc_points.each_cons(2).map { |a, b| entities.add_line(a, b) }
    corners = [
      Geom::Point3d.new(0, 0, 0),
      Geom::Point3d.new(1200.mm, 0, 0),
      Geom::Point3d.new(1200.mm, 800.mm, 0),
      Geom::Point3d.new(0, 800.mm, 0)
    ]
    face = entities.add_face(corners)
    assert!(face && face.valid?, 'could not create mixed-batch Face fixture')
    face_edges = face.edges.dup
    source_edges = plain_edges + face_edges
    chains = LinesToArcs3::SketchUpCollector.collect_selection(source_edges, model: model)
      .select { |entry| entry[:accepted] }
    assert!(chains.length == 2, "mixed batch did not produce two accepted chains: #{chains.length}")
    fits = chains.map do |chain|
      fit = LinesToArcs3::HybridEngine.new(enable_helix: false, enable_spline: false).fit(chain[:points])
      assert!(fit[:accepted], "mixed batch fit failed: #{fit.inspect}")
      fit
    end
    assert!(fits.any? { |fit| fit[:model_type] == :arc }, 'ordinary unprotected arc input was not fitted')
    assert!(fits.any? { |fit| fit[:model_type] == :composite }, 'Face-boundary rectangle was not fitted as a composite')
    records = chains.zip(fits).map do |chain, fit|
      vertices = chain[:source_edges].flat_map { |edge| [edge.start, edge.end] }.uniq
      chain.merge(fit: fit, copy_only: !!chain[:copy_only], source_vertices: vertices,
        source_vertex_positions: vertices.map { |vertex| Geom::Point3d.new(vertex.position) })
    end
    snapshot = LinesToArcs3::GeometryIntegrity.snapshot_context(entities, source_edges)
    integrity = {entities => snapshot}
    groups_before = entities.grep(Sketchup::Group).map(&:persistent_id).sort
    before_face_area = face.area

    ENV['LTA_R83_INJECTED_COPY_FAILURE_AFTER_OUTPUT'] = '1'
    failure = nil
    begin
      LinesToArcs3::SketchUpBuilder.copy_batch_transactionally(
        model, records, tolerance_mm: 0.10, expected_integrity: integrity)
    rescue StandardError => error
      failure = error
    ensure
      ENV.delete('LTA_R83_INJECTED_COPY_FAILURE_AFTER_OUTPUT')
    end
    assert!(failure && failure.message.include?('injected copy-only failure'),
            'mixed-batch fault injection did not fail after creating output')
    assert!(entities.grep(Sketchup::Group).map(&:persistent_id).sort == groups_before,
            'mixed-batch rollback left one or more partial output Groups')
    assert!(source_edges.all?(&:valid?) && face.valid? && (face.area - before_face_area).abs < 1.0e-9,
            'mixed-batch rollback modified source Edges or Face')

    output = LinesToArcs3::SketchUpBuilder.copy_batch_transactionally(
      model, records, tolerance_mm: 0.10, expected_integrity: integrity)
    group = output.fetch(:group)
    output_edges = output.fetch(:edges)
    assert!(group.valid?, 'unified output Group is invalid')
    assert!(entities.grep(Sketchup::Group).map(&:persistent_id).sort == (groups_before + [group.persistent_id]).sort,
            'conversion did not create exactly one additional root Group')
    assert!(output_edges.all? { |edge| edge.valid? && edge.parent == group.entities.parent },
            'some converted Edges escaped the unified output Group')
    assert!(group.entities.grep(Sketchup::Group).empty? && group.entities.grep(Sketchup::ComponentInstance).empty?,
            'unified output Group contains nested Groups or Components')
    assert!(group.get_attribute('LinesToArcs3 Output', 'schema') == 'lta-r83-single-group-output-v1',
            'unified output Group schema metadata is missing')
    assert!(group.get_attribute('LinesToArcs3 Output', 'source_chain_count') == 2,
            'unified output Group did not record both accepted chains')
    assert!(output_edges.any? { |edge| edge.curve.is_a?(Sketchup::ArcCurve) },
            'unified output Group has no native ArcCurve')
    assert!(face.valid? && source_edges.all?(&:valid?) && (face.area - before_face_area).abs < 1.0e-9,
            'successful unified output changed the original source geometry')

    model.undo
    assert!(!group.valid? && face.valid? && source_edges.all?(&:valid?),
            'one Undo did not remove only the unified output Group')
    model.redo
    assert!(group.valid? && face.valid? && source_edges.all?(&:valid?),
            'one Redo did not restore the complete unified output Group')

    {single_output_group:true, accepted_chains:records.length, output_edges:output_edges.length,
     nested_groups:0, originals_preserved:true, undo_redo:true, fault_injection_rollback:true}
  ensure
    ENV.delete('LTA_R83_INJECTED_COPY_FAILURE_AFTER_OUTPUT')
    cleanup = [group, face, *Array(face_edges), *Array(plain_edges)].select { |entity| entity && entity.valid? }
    unless cleanup.empty?
      model.start_operation('R83 unified output fixture cleanup', true)
      entities.erase_entities(cleanup)
      model.commit_operation
    end
  end

  # A plain four-Edge rectangle is the minimum polygonal closed outline.
  # Its face boundary must be reconstructed in a detached Group without
  # mutating the original Face or its four boundary Edges.
  def test_four_edge_face_boundary_rectangle_copy_only_conversion(model)
    entities = model.active_entities
    corners = [
      Geom::Point3d.new(0, 0, 0),
      Geom::Point3d.new(1200.mm, 0, 0),
      Geom::Point3d.new(1200.mm, 800.mm, 0),
      Geom::Point3d.new(0, 800.mm, 0)
    ]
    face = entities.add_face(corners)
    assert!(face && face.valid?, 'could not create four-Edge rectangle face fixture')
    source_edges = face.edges.dup
    assert!(source_edges.length == 4, "rectangle fixture is not four Edges: #{source_edges.length}")
    before_area = face.area
    chain = LinesToArcs3::SketchUpCollector.collect_selection(source_edges, model: model)
      .find { |item| item[:accepted] }
    assert!(chain && chain[:copy_only] && chain[:copy_only_reasons].include?(:face_boundary_protected),
            'four-Edge rectangle face boundary was not routed to copy-only')
    fit = LinesToArcs3::HybridEngine.new(enable_helix: false, enable_spline: false).fit(chain[:points])
    assert!(fit[:accepted] && fit[:model_type] == :composite,
            "four-Edge rectangle did not fit as a composite: #{fit.inspect}")
    assert!(fit[:segments].length == 4 && fit[:segments].all? { |segment| segment[:model_type] == :line },
            'four-Edge rectangle did not preserve its four straight native segments')
    vertices = source_edges.flat_map { |edge| [edge.start, edge.end] }.uniq
    record = chain.merge(fit: fit, copy_only: true, source_vertices: vertices,
      source_vertex_positions: vertices.map { |vertex| Geom::Point3d.new(vertex.position) })
    integrity = {chain[:entities] => LinesToArcs3::GeometryIntegrity.snapshot_context(chain[:entities], source_edges)}

    output = LinesToArcs3::SketchUpBuilder.copy_batch_transactionally(
      model, [record], tolerance_mm: 0.10, expected_integrity: integrity)
    group = output.fetch(:group)
    output_edges = output.fetch(:edges)
    assert!(group.valid? && output_edges.length == 4 && output_edges.all?(&:valid?),
            'four-Edge rectangle copy Group did not contain four valid output Edges')
    assert!(face.valid? && source_edges.all?(&:valid?) && (face.area - before_area).abs < 1.0e-9,
            'four-Edge rectangle conversion changed the original Face or boundary Edges')

    model.undo
    assert!(!group.valid? && face.valid? && source_edges.all?(&:valid?),
            'Undo did not remove only the rectangle copy Group')
    model.redo
    assert!(group.valid? && face.valid? && source_edges.all?(&:valid?),
            'Redo did not restore the rectangle copy Group without changing its source Face')

    {four_edge_face_boundary_copy_only:true, original_face_preserved:true,
     source_edge_count:source_edges.length, output_edge_count:output_edges.length, undo_redo:true}
  ensure
    cleanup_entities = [group, face].select { |entity| entity && entity.valid? }
    unless cleanup_entities.empty?
      model.start_operation('R83 rectangle copy-only fixture cleanup', true)
      entities.erase_entities(cleanup_entities)
      model.commit_operation
    end
  end

  # Mixed DXF LWPOLYLINE output must pass the same final native-result
  # gate after the Builder has created both a straight Edge and an ArcCurve.
  def test_mixed_analytic_composite_native_output(model)
    payload={
      'schema'=>'lta-vector-paths-v1',
      'pdf_sha256'=>'a'*64,
      'page_width_pt'=>20.0,'page_height_pt'=>20.0,
      'source_format'=>'dxf',
      'strokes'=>[{
        'source_path'=>1,'source_handle'=>'40','source_entity_type'=>'LWPOLYLINE',
        'closed'=>false,'segments'=>[
          {'type'=>'line','p'=>[[0.0,10.0],[10.0,10.0]],
           'source_entity_handle'=>'40','source_entity_type'=>'LWPOLYLINE',
           'source_entity_segment_index'=>0,
           'source_geometry'=>{'source_segment_type'=>'line','p'=>[[0.0,10.0],[10.0,10.0]]}},
          {'type'=>'circular_arc','center'=>[0.0,10.0],'rx'=>10.0,'ry'=>10.0,
           'rotation_rad'=>0.0,'start_rad'=>0.0,'sweep_rad'=>-Math::PI/2.0,
           'p'=>[[10.0,10.0],[0.0,0.0]],
           'source_entity_handle'=>'40','source_entity_type'=>'LWPOLYLINE',
           'source_entity_segment_index'=>1,
           'source_geometry'=>{'source_segment_type'=>'circular_arc','p'=>[[10.0,10.0],[0.0,0.0]],
             'center'=>[0.0,10.0],'rx'=>10.0,'ry'=>10.0,'rotation_rad'=>0.0,
             'start_rad'=>0.0,'sweep_rad'=>Math::PI/2.0}}
        ]
      }]
    }
    calibration=LinesToArcs3::VectorPaths.calibration(
      payload,mode: :source_unit_mm,source_unit:'mm')
    record=LinesToArcs3::VectorPaths.fit_strokes(payload,calibration).first
    fit=record.fetch(:fit)
    assert!(fit[:accepted] && fit[:model_type]==:composite,
            "mixed DXF path did not retain native composite semantics: #{fit.inspect}")
    group=model.active_entities.add_group
    stroke=group.entities.add_group
    segment_outputs=LinesToArcs3::SketchUpBuilder.create_with_segment_outputs(
      stroke.entities,fit,tolerance_mm:0.10,transform:stroke.transformation)
    edges=segment_outputs.flat_map { |item| item[:edges] }
    validator=LinesToArcs3::VectorPDFPreviewTool.allocate
    assert!(validator.send(:assert_native_result!,edges,fit),
            'final vector import native-result validator rejected mixed composite')
    provenance=validator.send(:write_stroke_provenance!,stroke,edges,record,segment_outputs:segment_outputs)
    assert!(provenance[:source_entity_handles]==['40'],
            'DXF source handle was not retained on the imported stroke')
    expected_ids=edges.map(&:persistent_id).sort
    stored_ids=JSON.parse(stroke.get_attribute('LinesToArcs3 VectorImport','output_edge_persistent_ids_json').to_s).sort
    assert!(stored_ids==expected_ids,
            'DXF source stroke was not mapped to its output Edge persistent_ids')
    assert!(edges.all? do |edge|
      edge.get_attribute('LinesToArcs3 Provenance','schema')=='lta-r83-vector-provenance-v1'
    end,'imported Edge did not retain DXF source provenance')
    segment_map=JSON.parse(stroke.get_attribute(
      'LinesToArcs3 VectorImport','source_entity_segment_to_output_edge_persistent_ids_json').to_s)
    assert!(segment_map.length==2,'mixed DXF import did not retain both source segment mapping rows')
    assert!(segment_map.all? { |row| row['source_document_sha256']=='a'*64 },
            'mixed DXF segment map did not retain its source file SHA-256')
    line_map=segment_map.find { |row| row['source_entity_segment_index']==0 }
    arc_map=segment_map.find { |row| row['source_entity_segment_index']==1 }
    assert!(line_map && line_map['mapping_scope']=='exact_dxf_line_segment' &&
            line_map['output_edge_persistent_ids'].length==1,
            'DXF line segment did not map to exactly one native SketchUp Edge')
    assert!(arc_map && arc_map['mapping_scope']=='analytic_curve_component' &&
            arc_map['output_edge_persistent_ids'].length>1,
            'DXF Bulge segment did not map to its complete native ArcCurve Edge set')
    edges.each do |edge|
      rows=JSON.parse(edge.get_attribute('LinesToArcs3 Provenance',
        'source_entity_segment_to_output_edge_persistent_ids_json').to_s)
      assert!(!rows.empty? && rows.all? { |row| row['output_edge_persistent_ids'].include?(edge.persistent_id) },
              'imported Edge does not point back to its DXF source segment mapping')
    end
    arc_curves=edges.filter_map { |edge| edge.curve if edge.respond_to?(:curve) }.uniq
      .select { |curve| curve.is_a?(Sketchup::ArcCurve) }
    assert!(arc_curves.length==1,'mixed DXF composite did not produce exactly one native ArcCurve')
    {mixed_analytic_composite:true,edge_count:edges.length,native_arc_curves:arc_curves.length}
  ensure
    group.erase! if group && group.valid?
  end

  # A nested Group can be owned by a Group while still living inside a shared
  # ComponentDefinition. The full instance path must therefore be checked.
  def test_nested_shared_component_definition_is_protected(model)
    definition=model.definitions.add('LTA R83 Shared Definition Probe')
    nested=definition.entities.add_group
    nested.entities.add_line([0,0,0],[10.mm,0,0])
    first=model.entities.add_instance(definition,Geom::Transformation.new)
    second=model.entities.add_instance(definition,Geom::Transformation.translation(Geom::Vector3d.new(100.mm,0,0)))
    message=nil
    begin
      LinesToArcs3::SketchUpBuilder.assert_mutation_context_safe!(
        nested.entities,path:[first,nested])
    rescue StandardError => e
      message=e.message
    end
    assert!(message && message.include?('nested shared component definition'),
            'nested shared ComponentDefinition was not protected')
    {nested_shared_component_protected:true,used_instances:definition.count_used_instances}
  ensure
    first.erase! if first && first.valid?
    second.erase! if second && second.valid?
  end

  def run!
    version = Sketchup.version.to_s
    assert!(version.start_with?('26'), "expected SketchUp 2026, detected #{version}")
    root = load_runtime!
    assert!(LinesToArcs3::VERSION == '3.0.0-beta.12-r8-test.9',
            "wrong internal extension version: #{LinesToArcs3::VERSION}")
    model = Sketchup.active_model
    assert!(model && model.valid?, 'no active model')
    assert!((model.active_path || []).empty?, 'please run at model root, not inside a Group/Component edit context')
    entities = model.active_entities
    before_count = entities.length
    results = {}
    results[:shared_topology_review_session] = test_shared_topology_review_session_on_host
    results[:shared_topology_review_session_3d] = test_shared_topology_review_session_3d_on_host
    results[:aligned_endpoint_default_separate] = test_aligned_endpoint_default_separate(model)
    results[:spatial_endpoint_to_segment_review] = test_spatial_endpoint_to_segment_review
    results[:native_multi_junction_batch] = test_native_multi_junction_batch(model)
    results[:transaction_fault_injection] = test_transaction_failure_rolls_back_and_success_preserves_attributes(model)
    results[:group_recovery_transaction] = test_group_recovery_transaction(model)
    results[:face_boundary_copy_only] = test_face_boundary_copy_only_conversion(model)
    results[:keep_separate_shared_vertex_blocked] = test_keep_separate_shared_vertex_blocks_entire_batch(model)
    results[:nested_component_group_transforms] = test_nested_component_and_group_transforms_one_result_group(model)
    results[:single_group_mixed_conversion] = test_all_converted_chains_share_one_output_group(model)
    results[:four_edge_face_boundary_copy_only] = test_four_edge_face_boundary_rectangle_copy_only_conversion(model)
    results[:mixed_analytic_composite] = test_mixed_analytic_composite_native_output(model)
    results[:nested_shared_component_protection] = test_nested_shared_component_definition_is_protected(model)
    model.start_operation('R83 temporary host acceptance', true)
    begin
      # Real SketchUp Edge -> Collector -> world-mm arrays -> HybridEngine, 25 samples.
      edges = (0...24).map do |i|
        a = Geom::Point3d.new((i * 10.0).mm, 0, 0)
        b = Geom::Point3d.new(((i + 1) * 10.0).mm, 0, 0)
        edge = entities.add_line(a, b)
        assert!(edge && edge.valid?, "could not create sample edge #{i}")
        edge
      end
      chains = LinesToArcs3::SketchUpCollector.collect_selection(edges, model: model)
      chain = chains.find { |item| item[:accepted] }
      assert!(chain, "25-edge collector rejected: #{chains.map { |x| x[:reason] }.inspect}")
      assert!(chain[:points].length == 25, "expected 25 world-mm points, got #{chain[:points].length}")
      assert!(chain[:points].all? { |p| LinesToArcs3::SpatialMath.finite_point?(p) },
              'collector emitted non-finite or malformed coordinates')
      fit = LinesToArcs3::HybridEngine.new(enable_helix: false, enable_spline: false).fit(chain[:points])
      assert!(fit[:accepted] && fit[:model_type] == :line, "25-point Hybrid fit failed: #{fit.inspect}")
      assert!(fit[:max_error] <= 0.10, "25-point line exceeded 0.10 mm: #{fit[:max_error]}")
      results[:edge_chain_25] = {points: chain[:points].length, fit: fit[:model_type], max_error_mm: fit[:max_error]}

      # Real native ArcCurve creation and independent SketchUp readback.
      arc_points = (0..64).map do |i|
        angle = (Math::PI / 2.0) * i / 64.0
        [1000.0 * Math.cos(angle), 1000.0 * Math.sin(angle), 0.0]
      end
      arc_fit = LinesToArcs3::HybridEngine.new(enable_helix: false, enable_spline: false).fit(arc_points)
      assert!(arc_fit[:accepted] && arc_fit[:model_type] == :arc, "native arc fixture did not fit: #{arc_fit.inspect}")
      output_group = entities.add_group
      arc_edges = LinesToArcs3::SketchUpBuilder.create(output_group.entities, arc_fit,
        tolerance_mm: 0.10, transform: output_group.transformation)
      assert!(!arc_edges.empty? && arc_edges.all? { |edge| edge.valid? && edge.curve.is_a?(Sketchup::ArcCurve) },
              'SketchUp did not return a valid native ArcCurve')
      results[:native_arc_roundtrip] = {edges: arc_edges.length, native_curve: arc_edges.first.curve.class.name,
        radius_mm: arc_edges.first.curve.radius.to_mm}

      # Selected Group traversal must retain the instance transformation.
      group = entities.add_group
      group.entities.add_line([0, 0, 0], [10.mm, 0, 0])
      group.entities.add_line([10.mm, 0, 0], [20.mm, 0, 0])
      group.entities.add_line([20.mm, 0, 0], [30.mm, 0, 0])
      group.entities.add_line([30.mm, 0, 0], [40.mm, 0, 0])
      group.transformation = Geom::Transformation.translation(Geom::Vector3d.new(100.mm, 20.mm, 0))
      group_chains = LinesToArcs3::SketchUpCollector.collect_selection([group], model: model)
      group_chain = group_chains.find { |item| item[:accepted] }
      assert!(group_chain && group_chain[:points].length == 5, 'transformed Group chain collection failed')
      assert!((group_chain[:points].first[0] - 100.0).abs <= 1.0e-6, 'Group instance transform was not applied')
      results[:group_transform_collection] = {points: group_chain[:points].length,
        first_world_point_mm: group_chain[:points].first}

      crossing = [
        record([[-10.0, 0.0, 0.0], [0.0, 0.0, 0.0], [10.0, 0.0, 0.0]]),
        record([[0.0, -10.0, 0.0], [0.0, 0.0, 0.0], [0.0, 10.0, 0.0]])
      ]
      results[:internal_vertex_crossing] = test_native_junction(crossing, :vertex_crossing, 4, 'R83-HOST-X')

      t_junction = [
        record([[0.0, 0.0, 0.0], [0.0, 10.0, 0.0]]),
        record([[-10.0, 0.0, 0.0], [0.0, 0.0, 0.0], [10.0, 0.0, 0.0]])
      ]
      results[:endpoint_to_internal_vertex_t] = test_native_junction(t_junction, :vertex_t_junction, 3, 'R83-HOST-T')

      endpoints = [
        record([[0.0, 0.0, 0.0], [10.0, 0.0, 0.0]]),
        record([[10.0, 0.0, 0.0], [10.0, 10.0, 0.0]])
      ]
      end_analysis = LinesToArcs3::TopologyReview.analyze(endpoints)
      assert!(end_analysis[:issues].length == 1 &&
              end_analysis[:issues].first[:type] == :aligned_endpoints_not_welded,
              "whole-stroke endpoint contact was not kept for explicit review")
      assert!(end_analysis[:requires_explicit_review]==false,'aligned endpoint safe-default review contract changed unexpectedly')
      results[:whole_stroke_endpoints] = 'default separate; CONNECT requires explicit native approval'
    ensure
      model.abort_operation
    end
    assert!(entities.length == before_count, 'temporary acceptance operation left entities in the model')
    report = {
      schema: 'lta-r83-sketchup-2026-host-acceptance-v1',
      sketchup_version: version,
      extension_version: LinesToArcs3::VERSION,
      source_root: root,
      result: 'PASS',
      cases: results,
      model_entities_restored: true,
      note: 'Temporary operation aborted after readback; this script does not certify save/reopen or user-driven Undo/Redo.'
    }
    puts("R83_HOST_ACCEPTANCE_RESULT=#{JSON.generate(report)}")
    UI.messagebox("R83 实机检查通过：统一 2D/3D 拓扑审核、3D 端点—线段间隙门禁、精确端点默认分离/显式连接、Group 审核记录回读、多连接点、混合 LINE+ARC、来源追溯、25 点采集、原生 ARC 回读及群组变换。\n临时测试几何已回滚。")
    report
  rescue StandardError => e
    puts("R83_HOST_ACCEPTANCE_FAILURE=#{e.class}: #{e.message}")
    puts(e.backtrace.join("\n")) if e.backtrace
    UI.messagebox("R83 实机检查未通过：#{e.message}\n请保留 Ruby Console 完整日志。")
    raise
  end
end

LTA_R83_HostAcceptance.run!
