# frozen_string_literal: true
require_relative 'precision_standard'
# R8 TEST: conservative vector-path topology review. Numeric coordinates are mm.
# Never infer a 3D connection from a 2D crossing or from separately grouped edges.
module LinesToArcs3
  module TopologyReview
    module_function

    EPS = 1.0e-8
    PARAM_EPS = 1.0e-12
    GAP_MM = PrecisionStandard::JUNCTION_SEARCH_MM
    MAX_SEGMENTS = 20_000
    MAX_CELL_REFERENCES = 400_000
    MAX_PAIRS = 500_000
    MAX_ISSUES = 3_000

    def finite_point!(point)
      raise ArgumentError, 'topology point must have three coordinates' unless point.is_a?(Array) && point.length == 3
      raise ArgumentError, 'nonfinite topology coordinate' unless point.all? { |x| x.is_a?(Numeric) && x.finite? }
      point.map(&:to_f)
    end

    def length(a,b)
      Math.sqrt(a.zip(b).sum { |x,y| (x-y)**2 })
    end

    def cross(a,b)
      a[0]*b[1]-a[1]*b[0]
    end

    def sub(a,b)
      [a[0]-b[0],a[1]-b[1]]
    end

    def issue!(issues, type, a, b, segment_a=nil, segment_b=nil, distance_mm:nil)
      raise ArgumentError, 'topology issue ceiling exceeded; refuse unreviewed import' if issues.length >= MAX_ISSUES
      entry={type:type,stroke_a:a,stroke_b:b}
      entry[:segment_a]=segment_a unless segment_a.nil?
      entry[:segment_b]=segment_b unless segment_b.nil?
      entry[:distance_mm]=distance_mm.round(9) if distance_mm
      issues << entry
    end

    def cell_key(x,y,side)
      [(x/side).floor,(y/side).floor]
    end

    def segments(records)
      result=[]
      plane_z=nil
      records.each_with_index do |record,stroke|
        points=record.fetch(:points).map { |p| finite_point!(p) }
        raise ArgumentError,'stroke must contain at least two points' if points.length < 2
        plane_z=points.first[2] if plane_z.nil?
        raise ArgumentError,'mixed Z elevations cannot be certified by planar R8 topology review' if
          points.any? { |p| (p[2]-plane_z).abs>EPS }
        points.each_cons(2).with_index do |(a,b),i|
          raise ArgumentError,'zero-length vector stroke segment cannot be topologically certified' if length(a,b) <= EPS
          raise ArgumentError,'non-planar segment is not supported by 2D topology review' if (a[2]-b[2]).abs > EPS
          result << {a:a,b:b,stroke:stroke,segment:i,closed:record[:closed]==true,
                     count:points.length-1,
                     bbox:[a[0]<b[0] ? a[0] : b[0],a[1]<b[1] ? a[1] : b[1],
                           a[0]>b[0] ? a[0] : b[0],a[1]>b[1] ? a[1] : b[1]]}
          raise ArgumentError,'R8 topology segment ceiling exceeded; refuse incomplete analysis' if result.length > MAX_SEGMENTS
        end
      end
      result
    end

    def adjacent?(a,b)
      return false unless a[:stroke]==b[:stroke]
      ia=a[:segment];ib=b[:segment]
      (ia-ib).abs==1 || (a[:closed] && a[:count]>2 &&
                         ((ia==0 && ib==a[:count]-1)||(ib==0 && ia==a[:count]-1)))
    end

    def stroke_endpoint?(segment, parameter)
      return true if parameter <= EPS && segment[:segment].zero?
      parameter >= 1.0-PARAM_EPS && segment[:segment] == segment[:count]-1
    end

    def segment_intersection_point(a,b)
      p=a[:a];q=b[:a]
      r=sub(a[:b],p);s=sub(b[:b],q)
      denom=cross(r,s)
      return nil if denom.abs <= PARAM_EPS * Math.hypot(*r) * Math.hypot(*s)
      qp=sub(q,p)
      t=cross(qp,s)/denom
      return nil unless t.finite?
      [p[0]+r[0]*t,p[1]+r[1]*t,p[2]]
    end

    def segment_relation(a,b)
      p=a[:a];q=b[:a]
      r=sub(a[:b],p);s=sub(b[:b],q)
      qp=sub(q,p)
      denom=cross(r,s)
      scale=Math.hypot(*r)*Math.hypot(*s)
      raise ArgumentError,'topology calculation overflowed' unless scale.finite?
      if denom.abs <= PARAM_EPS * scale
        # Parallel: only count positive-length collinear overlaps.
        r_length=Math.hypot(*r)
        return nil unless cross(qp,r).abs <= EPS*r_length
        rr=r[0]*r[0]+r[1]*r[1]
        return nil if rr <= EPS*EPS
        t1=(qp[0]*r[0]+qp[1]*r[1])/rr
        qb=sub(b[:b],p)
        # A nearly parallel segment can start on the reference line but
        # drift away over a very long span. Check both endpoints before
        # treating the pair as collinear overlap.
        return nil unless cross(qb,r).abs <= EPS*r_length
        t2=(qb[0]*r[0]+qb[1]*r[1])/rr
        overlap=[1.0,[t1,t2].max].min-[0.0,[t1,t2].min].max
        return :collinear_overlap if overlap*r_length > EPS
        return nil
      end
      t=cross(qp,s)/denom
      u=cross(qp,r)/denom
      return nil unless t.between?(-PARAM_EPS,1.0+PARAM_EPS) && u.between?(-PARAM_EPS,1.0+PARAM_EPS)
      t_edge=t <= PARAM_EPS || t >= 1.0-PARAM_EPS
      u_edge=u <= PARAM_EPS || u >= 1.0-PARAM_EPS
      if t_edge && u_edge
        # Both source segments can meet at an internal polyline vertex. The
        # whole-stroke endpoint pass below cannot see these internal contacts.
        a_outer=stroke_endpoint?(a,t)
        b_outer=stroke_endpoint?(b,u)
        return nil if a_outer && b_outer
        return :vertex_t_junction if a_outer ^ b_outer
        return :vertex_crossing
      end
      return :t_junction if t_edge || u_edge
      :crossing
    end

    def analyze(records, gap_mm:GAP_MM)
      raise ArgumentError,'records need to be an Array' unless records.is_a?(Array) && !records.empty?
      raise ArgumentError,'invalid gap limit' unless gap_mm.is_a?(Numeric) && gap_mm.finite? && gap_mm>0 && gap_mm<=GAP_MM
      segs=segments(records)
      coords=segs.flat_map { |s| [s[:a],s[:b]] }
      minx,maxx=coords.map { |p| p[0] }.minmax
      miny,maxy=coords.map { |p| p[1] }.minmax
      extent=[[maxx-minx,maxy-miny].max,gap_mm].max
      raise ArgumentError,'topology coordinate range overflow; refuse incomplete analysis' unless extent.finite?
      side=[extent / Math.sqrt([segs.length,1].max),gap_mm].max
      grid=Hash.new { |h,k| h[k]=[] }
      refs=0
      segs.each_with_index do |s,i|
        x0=(s[:bbox][0]/side).floor; x1=(s[:bbox][2]/side).floor
        y0=(s[:bbox][1]/side).floor; y1=(s[:bbox][3]/side).floor
        count=(x1-x0+1)*(y1-y0+1)
        raise ArgumentError,'topology grid reference limit exceeded; no approximate skipping' if refs+count>MAX_CELL_REFERENCES
        (x0..x1).each { |x| (y0..y1).each { |y| grid[[x,y]] << i } }
        refs+=count
      end
      issues=[]
      visited={}
      # Deduplicate adjacent segment-pair reports for one physical vertex contact.
      seen_contacts={}
      grid.each_value do |bucket|
        bucket.each_with_index do |i,idx|
          bucket[(idx+1)..-1].each do |j|
            key=i<j ? [i,j] : [j,i]
            next if visited[key]
            visited[key]=true
            raise ArgumentError,'topology pair ceiling exceeded; refusing incomplete analysis' if visited.length>MAX_PAIRS
            a=segs[i];b=segs[j]
            adjacent=adjacent?(a,b)
            relation=segment_relation(a,b)
            if adjacent
              # Ignore the ordinary shared vertex between consecutive
              # segments, but do not hide a positive-length backtrack overlap.
              next unless relation==:collinear_overlap
              relation=:self_intersection
            end
            next unless relation
            if [:crossing,:t_junction,:vertex_crossing,:vertex_t_junction].include?(relation)
              point=segment_intersection_point(a,b)
              if point
                contact_key=[a[:stroke],b[:stroke],*point.map { |v| (v / 1.0e-7).round }]
                next if seen_contacts[contact_key]
                seen_contacts[contact_key]=true
              end
            end
            relation=:self_intersection if a[:stroke]==b[:stroke]
            issue!(issues,relation,a[:stroke],b[:stroke],a[:segment],b[:segment])
          end
        end
      end
      # Endpoint gaps require a separate near-neighbor grid. Intersections are not
      # connectivity: even coincident ends remain in separate SketchUp child groups.
      ends=[]
      records.each_with_index do |r,i|
        pts=r.fetch(:points)
        ends << {stroke:i,side: :start,p:finite_point!(pts.first)}
        ends << {stroke:i,side: :end,p:finite_point!(pts.last)}
      end
      cells=Hash.new { |h,k| h[k]=[] }
      ends.each_with_index { |e,i| cells[cell_key(e[:p][0],e[:p][1],gap_mm)] << i }
      seen_end={}
      ends.each_with_index do |e,i|
        cx,cy=cell_key(e[:p][0],e[:p][1],gap_mm)
        (-1..1).each do |dx|
          (-1..1).each do |dy|
            cells[[cx+dx,cy+dy]].each do |j|
              next if i>=j || e[:stroke]==ends[j][:stroke]
              next if seen_end[[i,j]]
              seen_end[[i,j]]=true
              d=length(e[:p],ends[j][:p])
              next unless d<=gap_mm
              type=d<=EPS ? :aligned_endpoints_not_welded : :endpoint_gap
              issue!(issues,type,e[:stroke],ends[j][:stroke],distance_mm:d)
              issues.last[:endpoint_a]=e[:side].to_s
              issues.last[:endpoint_b]=ends[j][:side].to_s
            end
          end
        end
      end
      counts=Hash.new(0);issues.each { |i| counts[i[:type].to_s]+=1 }
      {issues:issues,counts:counts,segment_count:segs.length,
       requires_explicit_review:issues.any? { |e| e[:type] != :aligned_endpoints_not_welded },
       group_geometry_welded:false,complete:true}
    end
  end
end
