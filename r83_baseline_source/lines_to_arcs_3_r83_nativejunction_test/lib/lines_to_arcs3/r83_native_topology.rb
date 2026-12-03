# frozen_string_literal: true
require_relative 'precision_standard'
# Lines To Arcs 3.0.0-beta.12 R8.3 TEST
# Explicit one-junction / two-stroke *linear* native topology reconstruction.
# Never pretend two endpoints in separate SketchUp Groups share a Vertex.
require 'json'
require_relative 'topology_review'
require_relative 'topology_review_session'

module LinesToArcs3
  module R83NativeTopology
    module_function

    MIN_EDGE_MM = PrecisionStandard::NATIVE_MIN_EDGE_MM # Reject geometry shorter than a conservative SketchUp edge floor.
    POINT_EPS_MM = PrecisionStandard::NATIVE_MATCH_MM
    MAX_COMPONENT_SEGMENTS = 300
    MAX_BATCH_STROKES = 64
    MAX_BATCH_JUNCTIONS = 64
    MAX_BATCH_SEGMENTS = 10_000

    def assert!(truth, message)
      raise ArgumentError, "R8.3 native topology refused: #{message}" unless truth
    end

    def dist(a,b)
      TopologyReview.length(a,b)
    end

    def intersection(a,b,c,d)
      r=TopologyReview.sub(b,a)
      s=TopologyReview.sub(d,c)
      det=TopologyReview.cross(r,s)
      assert!(det.finite? && det.abs>1.0e-12*Math.hypot(*r)*Math.hypot(*s),
              'parallel, collinear or numerically unstable intersection')
      qp=TopologyReview.sub(c,a)
      t=TopologyReview.cross(qp,s)/det
      u=TopologyReview.cross(qp,r)/det
      assert!(t.finite? && u.finite? && t.between?(0.0,1.0) && u.between?(0.0,1.0),
              'intersection falls outside chosen source segments')
      p=[a[0]+r[0]*t,a[1]+r[1]*t,a[2]]
      q=[c[0]+s[0]*u,c[1]+s[1]*u,c[2]]
      assert!(dist(p,q)<=POINT_EPS_MM,'source segments do not share a numerically exact 3D junction')
      [p,t,u,dist(p,q)]
    end

    def path_edges(points,selected_segment,junction,param)
      adjusted = points.dup
      if param == 0.0 || param == 1.0
        index = selected_segment + param.to_i
        assert!(dist(adjusted.fetch(index), junction) <= POINT_EPS_MM, 'junction endpoint mismatch')
        adjusted[index] = junction
      else
        assert!(param > 0.0 && param < 1.0, 'invalid subdivision parameter')
        adjusted.insert(selected_segment + 1, junction)
      end
      edges = adjusted.each_cons(2).map do |a, b|
        assert!(dist(a,b)>=MIN_EDGE_MM,'tiny edge after split (SketchUp may merge it)')
        [a.dup,b.dup]
      end
      edges
    end

    def prepare(records,issue,other_issues:[])
      assert!(records.is_a?(Array) && records.length>=2,'at least two source strokes needed')
      type=issue.fetch(:type).to_sym
      assert!([:crossing,:t_junction,:vertex_crossing,:vertex_t_junction,:aligned_endpoints_not_welded].include?(type),
              'only crossing, T-junction and exact aligned endpoints supported')
      a_id=Integer(issue.fetch(:stroke_a)); b_id=Integer(issue.fetch(:stroke_b))
      assert!(a_id!=b_id && [a_id,b_id].all? { |i| i.between?(0,records.length-1) },
              'invalid or same source stroke indices')
      records.each_with_index do |record,i|
        next unless [a_id,b_id].include?(i)
        pts=record.fetch(:points)
        assert!(pts.is_a?(Array) && pts.length>=2 && pts.length<=MAX_COMPONENT_SEGMENTS,
                'one connected source stroke is empty or exceeds R8.3 segment budget')
        assert!(record[:closed]!=true,'closed source strokes require different topology treatment')
        fit=record[:fit]||{}
        assert!(!fit[:accepted] || fit[:model_type]==:line,
                'native ArcCurve/circle must not be silently replaced by a sampled polyline')
        flat=record[:vector_flatness_bound_mm]
        movement=record.fetch(:manual_topology_displacement_mm,0.0)
        assert!([flat,movement].all? { |n| n.is_a?(Numeric) && n.finite? && n>=0 },
                'missing or invalid per-stroke error certificate')
        assert!(PrecisionStandard.sum_mm(flat, movement) <= PrecisionStandard::LIMIT_MM,'source flatness + manual snap exceeds 0.10mm')
      end
      others=Array(other_issues).reject { |i| i[:id]==issue[:id] }
      assert!(others.none? { |i| [i[:stroke_a],i[:stroke_b]].sort == [a_id,b_id].sort },
              'another contact between this pair would auto-weld without explicit safe review')
      a=records[a_id][:points].map { |p| TopologyReview.finite_point!(p) }
      b=records[b_id][:points].map { |p| TopologyReview.finite_point!(p) }
      plane=a.first[2]
      assert!((a+b).all? { |p| (p[2]-plane).abs<=TopologyReview::EPS },
              'source strokes must share the same Z plane')
      if type==:aligned_endpoints_not_welded
        candidates=[]
        [[0,0],[0,b.length-1],[a.length-1,0],[a.length-1,b.length-1]].each do |ia,ib|
          candidates << [ia,ib] if dist(a[ia],b[ib])<=POINT_EPS_MM
        end
        assert!(candidates.length==1,'aligned endpoint must resolve uniquely, without a gap')
        ia,ib=candidates.first
        junction=a[ia]
        a_seg=ia==0 ? 0 : a.length-2; a_t=ia==0 ? 0.0 : 1.0
        b_seg=ib==0 ? 0 : b.length-2; b_t=ib==0 ? 0.0 : 1.0
        numeric_error=dist(junction,b[ib])
      else
        a_seg=Integer(issue.fetch(:segment_a))
        b_seg=Integer(issue.fetch(:segment_b))
        assert!(a_seg.between?(0,a.length-2) && b_seg.between?(0,b.length-2),
                'invalid source segment index')
        junction,a_t,b_t,numeric_error=intersection(
          a[a_seg],a[a_seg+1],b[b_seg],b[b_seg+1])
        is_endpoint=->(t) { t==0.0 || t==1.0 }
        a_outer=(a_t==0.0 && a_seg==0) || (a_t==1.0 && a_seg==a.length-2)
        b_outer=(b_t==0.0 && b_seg==0) || (b_t==1.0 && b_seg==b.length-2)
        expected=case type
                 when :crossing then !is_endpoint.call(a_t) && !is_endpoint.call(b_t)
                 when :t_junction then is_endpoint.call(a_t) ^ is_endpoint.call(b_t)
                 when :vertex_crossing then is_endpoint.call(a_t) && is_endpoint.call(b_t) && !a_outer && !b_outer
                 when :vertex_t_junction then is_endpoint.call(a_t) && is_endpoint.call(b_t) && (a_outer ^ b_outer)
                 else false
                 end
        assert!(expected,'classification changed: segment/vertex junction parameters inconsistent')
      end
      [a_id,b_id].each do |idx|
        item=records[idx]
        total=item[:vector_flatness_bound_mm]+item.fetch(:manual_topology_displacement_mm,0.0)+
          numeric_error+POINT_EPS_MM
        assert!(total<=PrecisionStandard::LIMIT_MM,'joined source geometry plus numeric host reserve exceeds 0.10mm')
      end
      paths={
        a_id=>path_edges(a,a_seg,junction,a_t),
        b_id=>path_edges(b,b_seg,junction,b_t)
      }
      n=paths.values.sum(&:length)
      assert!(n<=2*MAX_COMPONENT_SEGMENTS,'connected component edge ceiling exceeded')
      degree=paths.values.flatten(1).count { |(p,q)| dist(p,junction)<=POINT_EPS_MM ||
                                                    dist(q,junction)<=POINT_EPS_MM }
      expected_degree={crossing:4,t_junction:3,vertex_crossing:4,vertex_t_junction:3,aligned_endpoints_not_welded:2}.fetch(type)
      assert!(degree==expected_degree,'junction degree inconsistent with approved relationship')
      {
        issue_id:issue.fetch(:id),type:type,connected_source_indices:[a_id,b_id].sort,
        source_provenance:source_provenance_for(records,[a_id,b_id].uniq),
        junction_mm:junction, expected_degree:expected_degree,
        edges:paths.flat_map { |stroke,parts| parts.map { |p,q| {stroke:stroke,a:p,b:q} } },
        maximum_numeric_shift_mm:numeric_error,
        expected_edge_count:n,
        native_host_verified:false,
        physical_source_accuracy_certified:false
      }
    end

    # Preferred entry point for a reviewed topology decision. The legacy
    # prepare method remains for compatibility, while this path requires a
    # fresh shared review snapshot and an explicit issue-ID approval.
    def prepare_reviewed(records,session,issue_id,actor: nil)
      TopologyReviewSession.verify!(session,records)
      issue=TopologyReviewSession.approved_issue!(session,issue_id)
      related=Array(session[:issues]).reject do |item|
        item[:issue_id].to_s==issue_id.to_s
      end
      connected=[issue[:stroke_a],issue[:stroke_b]]
      decisions=Array(session[:decisions]).to_h do |decision|
        [decision[:issue_id].to_s,decision[:decision].to_s]
      end
      unresolved=related.select do |item|
        touches=connected.include?(item[:stroke_a]) || connected.include?(item[:stroke_b])
        touches && decisions[item[:issue_id].to_s]!='keep_separate'
      end
      assert!(unresolved.empty?,
        "single-junction prepare refuses other contacts on connected strokes: #{unresolved.map { |item| item[:issue_id] }.join(',')}")
      others=related.map { |item| item.merge(id:item[:issue_id].to_s) }
      prepare(records,issue,other_issues:others)
    end

    def prepare_batch_reviewed(records,session,issue_ids,actor: nil)
      TopologyReviewSession.verify!(session,records)
      ids=Array(issue_ids).map(&:to_s).uniq
      assert!(ids.length.between?(2,MAX_BATCH_JUNCTIONS),
              'reviewed batch requires 2..64 unique approved issue IDs')
      issues=ids.map { |id| TopologyReviewSession.approved_issue!(session,id) }
      decisions=Array(session[:decisions]).to_h do |decision|
        [decision[:issue_id].to_s,decision[:decision].to_s]
      end
      all_issues=Array(session[:issues]).map do |item|
        item.merge(id:item[:issue_id].to_s,decision:decisions[item[:issue_id].to_s])
      end
      prepare_batch(records,issues,other_issues:all_issues)
    end

    def mm_coords(p)
      [p.x.to_f*25.4,p.y.to_f*25.4,p.z.to_f*25.4]
    end

    def verify_group!(group,plan)
      edges=group.entities.grep(Sketchup::Edge)
      assert!(edges.length==plan[:expected_edge_count],
              'SketchUp merged, split or removed an unexpected number of edges')
      assert!(edges.all?(&:valid?),'invalid native Edge found after reconstruction')
      if defined?(Sketchup::Face)
        assert!(group.entities.grep(Sketchup::Face).empty?,'unexpected generated Face')
      end
      junction=plan.fetch(:junction_mm)
      matches=edges.flat_map { |e| [e.start,e.end] }.select do |vertex|
        dist(mm_coords(vertex.position),junction)<=POINT_EPS_MM
      end
      unique=matches.uniq
      assert!(unique.length==1,'incident edges do NOT share the same native SketchUp Vertex')
      assert!(matches.length==plan[:expected_degree],
              'native junction vertex incident degree differs from plan')
      vertex=unique.first
      assert!(vertex.edges.grep(Sketchup::Edge).length==plan[:expected_degree],
              'native Vertex#edges disagrees with reconstructed junction degree')
      actual_vertices = {}
      planned_points = {}
      unmatched = edges.dup
      max_readback_mm = 0.0
      plan.fetch(:edges).each do |part|
        a, b = part.values_at(:a, :b)
        candidates = unmatched.filter_map do |edge|
          x, y = edge.start, edge.end
          dx, dy = mm_coords(x.position), mm_coords(y.position)
          if dist(a,dx) <= POINT_EPS_MM && dist(b,dy) <= POINT_EPS_MM
            [edge, x, y, [dist(a,dx), dist(b,dy)].max]
          elsif dist(a,dy) <= POINT_EPS_MM && dist(b,dx) <= POINT_EPS_MM
            [edge, y, x, [dist(a,dy), dist(b,dx)].max]
          end
        end
        assert!(candidates.length == 1, 'planned edge has no unique native match')
        edge, x, y, error_mm = candidates.first
        unmatched.delete(edge)
        max_readback_mm = [max_readback_mm, error_mm].max
        [[a, x], [b, y]].each do |point, native_vertex|
          assert!(!actual_vertices.key?(point) || actual_vertices[point] == native_vertex,
                  'planned shared Vertex was split')
          assert!(!planned_points.key?(native_vertex) || planned_points[native_vertex] == point,
                  'distinct planned endpoints were welded')
          actual_vertices[point] = native_vertex
          planned_points[native_vertex] = point
        end
      end
      {schema:'lta-r83-native-topology-readback-v1',
       issue_id:plan[:issue_id],type:plan[:type].to_s,
       source_strokes:plan[:connected_source_indices].map { |i| i+1 },
       shared_native_vertex:true,shared_vertex_degree:plan[:expected_degree],
       edge_count:edges.length,maximum_edge_readback_error_mm:max_readback_mm,
       source_physical_accuracy_certified:false}
    end


    # Build one atomic graph for several explicitly approved junctions.
    # A source stroke may participate in multiple different junctions, but
    # multiple contacts between the same pair of strokes and coincident
    # junctions are refused until a dedicated multi-way decision exists.
    def prepare_batch(records, issues, other_issues: [])
      assert!(records.is_a?(Array) && !records.empty?, 'source records are required')
      assert!(issues.is_a?(Array) && issues.length.between?(2, MAX_BATCH_JUNCTIONS),
              'batch requires 2..64 explicitly approved junctions')
      ids=issues.map { |issue| issue.fetch(:id).to_s }
      assert!(ids.none?(&:empty?) && ids.uniq.length==ids.length,
              'junction IDs must be present and unique')

      plans=issues.map do |issue|
        related=Array(other_issues)+issues.reject { |candidate| candidate[:id]==issue[:id] }
        prepare(records,issue,other_issues:related)
      end
      connected=plans.flat_map { |plan| plan.fetch(:connected_source_indices) }.uniq.sort
      assert!(connected.length<=MAX_BATCH_STROKES,'connected source stroke limit exceeded')

      connected_lookup=connected.to_h { |index| [index,true] }
      approved_ids=ids.to_h { |id| [id,true] }
      Array(other_issues).each do |issue|
        next if approved_ids[issue[:id].to_s]
        next if issue[:decision].to_s=='keep_separate'
        pair=[issue[:stroke_a],issue[:stroke_b]].map { |value| Integer(value) rescue nil }
        # Any unresolved contact touching a stroke being rebuilt must be
        # explicitly approved into this graph or explicitly kept separate.
        # The other stroke need not itself belong to the graph.
        next unless pair.any? { |index| index && connected_lookup[index] }
        assert!(false,"batch graph contains an unreviewed contact #{issue[:id]}")
      end

      junctions=plans.each_with_index.map do |plan,index|
        {issue_id:plan.fetch(:issue_id),type:plan.fetch(:type),
         point:plan.fetch(:junction_mm),expected_degree:plan.fetch(:expected_degree),
         source_indices:plan.fetch(:connected_source_indices)}
      end
      junctions.combination(2) do |a,b|
        assert!(dist(a[:point],b[:point])>POINT_EPS_MM,
                'distinct approved junctions coincide; review them as one multi-way junction')
      end

      replacements=Hash.new { |h,k| h[k]={} }
      splits=Hash.new { |h,k| h[k]=Hash.new { |hh,kk| hh[kk]=[] } }
      plans.each_with_index do |plan,index|
        issue=issues[index]
        a_id=Integer(issue.fetch(:stroke_a))
        b_id=Integer(issue.fetch(:stroke_b))
        point=plan.fetch(:junction_mm)
        type=issue.fetch(:type).to_sym
        if type==:aligned_endpoints_not_welded
          a=records.fetch(a_id).fetch(:points)
          b=records.fetch(b_id).fetch(:points)
          candidates=[]
          [[0,0],[0,b.length-1],[a.length-1,0],[a.length-1,b.length-1]].each do |ia,ib|
            candidates << [ia,ib] if dist(a[ia],b[ib])<=POINT_EPS_MM
          end
          assert!(candidates.length==1,'aligned endpoint is no longer unique')
          ia,ib=candidates.first
          [[a_id,ia],[b_id,ib]].each do |stroke,vertex|
            assert!(!replacements[stroke].key?(vertex),
                    'multiple approved junctions target the same source vertex')
            replacements[stroke][vertex]=point
          end
          next
        end

        a_points=records.fetch(a_id).fetch(:points).map { |p| TopologyReview.finite_point!(p) }
        b_points=records.fetch(b_id).fetch(:points).map { |p| TopologyReview.finite_point!(p) }
        a_segment=Integer(issue.fetch(:segment_a))
        b_segment=Integer(issue.fetch(:segment_b))
        _intersection,a_t,b_t,_error=intersection(
          a_points.fetch(a_segment),a_points.fetch(a_segment+1),
          b_points.fetch(b_segment),b_points.fetch(b_segment+1))
        [[a_id,a_segment,a_t],[b_id,b_segment,b_t]].each do |stroke,segment,param|
          if param<=1.0e-10
            vertex=segment
            assert!(!replacements[stroke].key?(vertex),
                    'multiple approved junctions target the same source vertex')
            replacements[stroke][vertex]=point
          elsif param>=1.0-1.0e-10
            vertex=segment+1
            assert!(!replacements[stroke].key?(vertex),
                    'multiple approved junctions target the same source vertex')
            replacements[stroke][vertex]=point
          else
            list=splits[stroke][segment]
            assert!(list.none? { |entry| (entry[:parameter]-param).abs<=1.0e-10 },
                    'multiple approved junctions split the same source location')
            list << {parameter:param,point:point,issue_id:plan[:issue_id]}
          end
        end
      end

      edge_parts=[]
      connected.each do |stroke|
        source=records.fetch(stroke).fetch(:points).map { |p| TopologyReview.finite_point!(p) }
        assert!(source.length.between?(2,MAX_COMPONENT_SEGMENTS+1),
                'source stroke exceeds connected component segment ceiling')
        path=[replacements[stroke].fetch(0,source.first)]
        (0...(source.length-1)).each do |segment|
          interior=splits[stroke][segment].sort_by { |entry| entry[:parameter] }
          interior.each do |entry|
            point=entry[:point]
            assert!(dist(path.last,point)>=MIN_EDGE_MM,
                    'junction split creates a sub-minimum edge')
            path << point
          end
          endpoint=replacements[stroke].fetch(segment+1,source[segment+1])
          assert!(dist(path.last,endpoint)>=MIN_EDGE_MM,
                  'junction replacement creates a sub-minimum edge')
          path << endpoint
        end
        path.each_cons(2) do |a,b|
          edge_parts << {stroke:stroke,a:a.dup,b:b.dup}
          assert!(edge_parts.length<=MAX_BATCH_SEGMENTS,'batch edge ceiling exceeded')
        end
      end

      junctions.each do |junction|
        degree=edge_parts.sum do |edge|
          [edge[:a],edge[:b]].count { |point| dist(point,junction[:point])<=POINT_EPS_MM }
        end
        assert!(degree==junction[:expected_degree],
                "batch junction #{junction[:issue_id]} expected degree #{junction[:expected_degree]}, got #{degree}")
        junction[:planned_degree]=degree
      end

      {
        schema:'lta-r83-native-topology-batch-v1',
        issue_ids:ids,
        type: :approved_junction_graph,
        connected_source_indices:connected,
        source_provenance:source_provenance_for(records,connected),
        junctions:junctions,
        edges:edge_parts,
        expected_edge_count:edge_parts.length,
        maximum_numeric_shift_mm:plans.map { |plan| plan[:maximum_numeric_shift_mm] }.max || 0.0,
        native_host_verified:false,
        physical_source_accuracy_certified:false
      }
    end

    def verify_batch_group!(group,plan)
      edges=group.entities.grep(Sketchup::Edge)
      assert!(edges.length==plan[:expected_edge_count],
              'SketchUp merged, split or removed an unexpected batch edge count')
      assert!(edges.all?(&:valid?),'invalid Edge found after batch reconstruction')
      assert!(group.entities.grep(Sketchup::Face).empty?,'unexpected Face created by batch reconstruction')

      planned_vertices={}
      actual_vertices={}
      plan.fetch(:junctions).each do |junction|
        point=junction.fetch(:point)
        matches=edges.flat_map { |edge| [edge.start,edge.end] }.select do |vertex|
          dist(mm_coords(vertex.position),point)<=POINT_EPS_MM
        end
        unique=matches.uniq
        assert!(unique.length==1,"junction #{junction[:issue_id]} does not have exactly one native Vertex")
        assert!(matches.length==junction[:expected_degree],
                "junction #{junction[:issue_id]} native endpoint degree mismatch")
        vertex=unique.first
        assert!(vertex.edges.grep(Sketchup::Edge).length==junction[:expected_degree],
                "junction #{junction[:issue_id]} Vertex#edges degree mismatch")
        assert!(!planned_vertices.key?(vertex) || planned_vertices[vertex]==junction[:issue_id],
                'two distinct planned junctions were welded together')
        assert!(!actual_vertices.key?(junction[:issue_id]) || actual_vertices[junction[:issue_id]]==vertex,
                'one planned junction was split into multiple native vertices')
        planned_vertices[vertex]=junction[:issue_id]
        actual_vertices[junction[:issue_id]]=vertex
      end

      unmatched=edges.dup
      max_readback=0.0
      actual_vertices={}
      planned_points={}
      plan.fetch(:edges).each do |part|
        a,b=part.values_at(:a,:b)
        candidates=unmatched.filter_map do |edge|
          x,y=edge.start,edge.end
          dx,dy=mm_coords(x.position),mm_coords(y.position)
          if dist(a,dx)<=POINT_EPS_MM && dist(b,dy)<=POINT_EPS_MM
            [edge,x,y,[dist(a,dx),dist(b,dy)].max]
          elsif dist(a,dy)<=POINT_EPS_MM && dist(b,dx)<=POINT_EPS_MM
            [edge,y,x,[dist(a,dy),dist(b,dx)].max]
          end
        end
        assert!(candidates.length==1,'batch planned Edge has no unique native match')
        edge,x,y,error=candidates.first
        unmatched.delete(edge)
        max_readback=[max_readback,error].max
        [[a,x],[b,y]].each do |point,native_vertex|
          assert!(!actual_vertices.key?(point) || actual_vertices[point]==native_vertex,
                  'one planned batch point was split into multiple native Vertices')
          assert!(!planned_points.key?(native_vertex) || planned_points[native_vertex]==point,
                  'two distinct planned batch points were welded together')
          actual_vertices[point]=native_vertex
          planned_points[native_vertex]=point
        end
      end
      assert!(unmatched.empty?,'unexpected extra Edge in batch output')
      {schema:'lta-r83-native-topology-batch-readback-v1',
       issue_ids:plan[:issue_ids],junction_count:plan[:junctions].length,
       connected_source_indices:plan[:connected_source_indices].map { |i| i+1 },
       shared_native_vertices:true,expected_edge_count:plan[:expected_edge_count],
       edge_count:plan[:expected_edge_count],
       maximum_edge_readback_error_mm:max_readback,
       physical_source_accuracy_certified:false}
    end

    def source_provenance_for(records,indices)
      Array(indices).map do |index|
        record=records.fetch(Integer(index))
        {stroke_index:Integer(index),
         source_path:record[:source_path],
         source_entity_handles:Array(record[:source_entity_handles]).map(&:to_s).reject(&:empty?).uniq,
         source_entity_types:Array(record[:source_entity_types]).map(&:to_s).reject(&:empty?).uniq,
         source_document_sha256:record[:source_document_sha256],
         source_entity_segments:Array(record[:source_entity_segments])}
      end
    end

    def annotate_native_output_edge!(edge,stroke_index,plan,ids_by_stroke)
      metadata=Array(plan[:source_provenance]).find do |item|
        Integer(item[:stroke_index])==Integer(stroke_index)
      end || {source_entity_handles:[],source_entity_types:[]}
      dict='LinesToArcs3 Provenance'
      edge.set_attribute(dict,'schema','lta-r83-vector-provenance-v1')
      edge.set_attribute(dict,'source_stroke_index',Integer(stroke_index)+1)
      edge.set_attribute(dict,'source_path',metadata[:source_path]) unless metadata[:source_path].nil?
      edge.set_attribute(dict,'source_document_sha256',metadata[:source_document_sha256].to_s) unless metadata[:source_document_sha256].to_s.empty?
      edge.set_attribute(dict,'source_entity_handles_json',JSON.generate(Array(metadata[:source_entity_handles])))
      edge.set_attribute(dict,'source_entity_types_json',JSON.generate(Array(metadata[:source_entity_types])))
      edge.set_attribute(dict,'source_entity_segments_json',JSON.generate(Array(metadata[:source_entity_segments])))
      edge.set_attribute(dict,'source_mapping_scope','source_stroke_graph')
      ids_by_stroke[Integer(stroke_index)] << edge.persistent_id if edge.respond_to?(:persistent_id)
      true
    end

    def persist_native_output_map!(group,ids_by_stroke,plan)
      provenance=Array(plan[:source_provenance]).to_h do |item|
        index=Integer(item[:stroke_index])
        [index,item]
      end
      stroke_map={}
      handle_map=Hash.new { |hash,key| hash[key]=[] }
      ids_by_stroke.each do |index,ids|
        metadata=provenance[index] || {}
        stroke_key=(metadata[:source_path] || index+1).to_s
        stroke_map[stroke_key]=ids.compact.uniq
        Array(metadata[:source_entity_handles]).each do |handle|
          handle_map[handle.to_s].concat(ids.compact)
        end
      end
      handle_map.each_value(&:uniq!)
      segment_map={}
      provenance.each do |index,metadata|
        ids=Array(ids_by_stroke[index]).compact.map { |value| Integer(value) }.uniq.sort
        Array(metadata[:source_entity_segments]).each do |ref|
          handle=(ref[:source_entity_handle] || ref['source_entity_handle']).to_s
          type=(ref[:source_entity_type] || ref['source_entity_type']).to_s
          segment_index=Integer(ref[:source_entity_segment_index] || ref['source_entity_segment_index'])
          geometry=ref[:source_geometry] || ref['source_geometry']
          raise 'native graph source segment provenance is incomplete' if handle.empty? || type.empty? || segment_index.negative? || !geometry.is_a?(Hash)
          document_sha=(ref[:source_document_sha256] || ref['source_document_sha256'] || metadata[:source_document_sha256] || '').to_s
          key=[document_sha,handle,type,segment_index]
          row=segment_map[key]
          if row
            raise 'native graph source segment geometry conflict' unless JSON.generate(row[:source_geometry])==JSON.generate(geometry)
            row[:output_edge_persistent_ids]=(row[:output_edge_persistent_ids]+ids).uniq.sort
          else
            segment_map[key]={source_document_sha256:document_sha.empty? ? nil : document_sha,
              source_entity_handle:handle,source_entity_type:type,
              source_entity_segment_index:segment_index,source_geometry:geometry,
              output_edge_persistent_ids:ids,mapping_scope:'source_stroke_graph'}.reject { |_name,value| value.nil? }
          end
        end
      end
      dict='LinesToArcs3 VectorImport'
      group.set_attribute(dict,'source_stroke_output_edge_persistent_ids_json',JSON.generate(stroke_map))
      group.set_attribute(dict,'source_handle_to_output_edge_persistent_ids_json',JSON.generate(handle_map))
      document_handle_map=Hash.new { |hash,key| hash[key]=[] }
      segment_map.each_value do |row|
        key=row[:source_document_sha256].to_s.empty? ? row[:source_entity_handle] : "#{row[:source_document_sha256]}:#{row[:source_entity_handle]}"
        document_handle_map[key].concat(row[:output_edge_persistent_ids])
      end
      document_handle_map.each_value(&:uniq!)
      group.set_attribute(dict,'source_document_handle_to_output_edge_persistent_ids_json',JSON.generate(document_handle_map)) unless document_handle_map.empty?
      group.set_attribute(dict,'source_entity_segment_to_output_edge_persistent_ids_json',
                          JSON.generate(segment_map.values.sort_by { |item| [item[:source_document_sha256].to_s,item[:source_entity_handle],item[:source_entity_type],item[:source_entity_segment_index]] }))
      group.set_attribute(dict,'source_entity_segment_mapping_scope','source_stroke_graph') unless segment_map.empty?
      group.set_attribute(dict,'source_handle_mapping_scope','source_stroke_graph')
      true
    end

    def write_batch!(root_entities,plan)
      assert!(plan.is_a?(Hash) && plan[:schema]=='lta-r83-native-topology-batch-v1',
              'batch graph plan required')
      group=root_entities.add_group
      group.name="原生共享顶点 · #{plan[:junctions].length} 个连接点"
      ids_by_stroke=Hash.new { |hash,key| hash[key]=[] }
      plan.fetch(:edges).each do |part|
        a=part.fetch(:a);b=part.fetch(:b)
        edge=group.entities.add_line(
          Geom::Point3d.new(a[0].mm,a[1].mm,a[2].mm),
          Geom::Point3d.new(b[0].mm,b[1].mm,b[2].mm))
        assert!(edge && edge.valid?,'SketchUp rejected a batch graph Edge')
        annotate_native_output_edge!(edge,part.fetch(:stroke),plan,ids_by_stroke)
      end
      persist_native_output_map!(group,ids_by_stroke,plan)
      evidence=verify_batch_group!(group,plan)
      dict='LinesToArcs3 VectorImport'
      group.set_attribute(dict,'native_topology_batch_readback_json',JSON.generate(evidence))
      group.set_attribute(dict,'topology_connection_certified',true)
      group.set_attribute(dict,'physical_total_error_certified',false)
      [group,evidence]
    end

    def write!(root_entities,plan)
      if plan.is_a?(Hash) && plan[:schema]=='lta-r83-native-topology-batch-v1'
        return write_batch!(root_entities,plan)
      end
      raise ArgumentError,'R8.3 plan required' unless plan.is_a?(Hash)
      group=root_entities.add_group
      group.name="原生共享顶点 · #{plan[:issue_id]}"
      entities=group.entities
      ids_by_stroke=Hash.new { |hash,key| hash[key]=[] }
      plan.fetch(:edges).each do |part|
        a=part.fetch(:a);b=part.fetch(:b)
        p=Geom::Point3d.new(a[0].mm,a[1].mm,a[2].mm)
        q=Geom::Point3d.new(b[0].mm,b[1].mm,b[2].mm)
        edge=entities.add_line(p,q)
        assert!(edge && edge.valid?,'SketchUp rejected a planned split edge')
        annotate_native_output_edge!(edge,part.fetch(:stroke),plan,ids_by_stroke)
      end
      persist_native_output_map!(group,ids_by_stroke,plan)
      evidence=verify_group!(group,plan) # fail before committing parent transaction
      dict='LinesToArcs3 VectorImport'
      group.set_attribute(dict,'native_topology_readback_json',JSON.generate(evidence))
      group.set_attribute(dict,'topology_connection_certified',true)
      group.set_attribute(dict,'physical_total_error_certified',false)
      [group,evidence]
    end
  end
end
