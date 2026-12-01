# frozen_string_literal: true
require_relative 'precision_standard'
# Lines To Arcs 3.0.0-beta.12 R8.3 TEST
# Explicit one-junction / two-stroke *linear* native topology reconstruction.
# Never pretend two endpoints in separate SketchUp Groups share a Vertex.
require 'json'
require_relative 'topology_review'

module LinesToArcs3
  module R83NativeTopology
    module_function

    MIN_EDGE_MM = PrecisionStandard::NATIVE_MIN_EDGE_MM # Reject geometry shorter than a conservative SketchUp edge floor.
    POINT_EPS_MM = PrecisionStandard::NATIVE_MATCH_MM
    MAX_COMPONENT_SEGMENTS = 300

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
        junction_mm:junction, expected_degree:expected_degree,
        edges:paths.flat_map { |stroke,parts| parts.map { |p,q| {stroke:stroke,a:p,b:q} } },
        maximum_numeric_shift_mm:numeric_error,
        expected_edge_count:n,
        native_host_verified:false,
        physical_source_accuracy_certified:false
      }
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

    def write!(root_entities,plan)
      raise ArgumentError,'R8.3 plan required' unless plan.is_a?(Hash)
      group=root_entities.add_group
      group.name="原生共享顶点 · #{plan[:issue_id]}"
      entities=group.entities
      plan.fetch(:edges).each do |part|
        a=part.fetch(:a);b=part.fetch(:b)
        p=Geom::Point3d.new(a[0].mm,a[1].mm,a[2].mm)
        q=Geom::Point3d.new(b[0].mm,b[1].mm,b[2].mm)
        edge=entities.add_line(p,q)
        assert!(edge && edge.valid?,'SketchUp rejected a planned split edge')
      end
      evidence=verify_group!(group,plan) # fail before committing parent transaction
      dict='LinesToArcs3 VectorImport'
      group.set_attribute(dict,'native_topology_readback_json',JSON.generate(evidence))
      group.set_attribute(dict,'topology_connection_certified',true)
      group.set_attribute(dict,'physical_total_error_certified',false)
      [group,evidence]
    end
  end
end
