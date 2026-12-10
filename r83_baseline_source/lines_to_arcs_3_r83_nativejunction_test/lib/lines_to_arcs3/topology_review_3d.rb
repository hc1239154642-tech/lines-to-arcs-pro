# frozen_string_literal: true
require_relative 'topology_review'

module LinesToArcs3
  # Read-only 3D segment-contact classification. It deliberately does not
  # produce a native-weld plan: all spatial issues remain human-review only.
  module TopologyReview3D
    module_function

    EPS_MM = 1.0e-8
    PARAM_EPS = 1.0e-12
    MAX_SEGMENTS = 20_000
    MAX_CELL_REFERENCES = 400_000
    MAX_PAIRS = 500_000
    MAX_ISSUES = 3_000

    def sub(a,b) = [a[0]-b[0],a[1]-b[1],a[2]-b[2]]
    def add(a,b) = [a[0]+b[0],a[1]+b[1],a[2]+b[2]]
    def scale(a,s) = [a[0]*s,a[1]*s,a[2]*s]
    def dot(a,b) = a[0]*b[0]+a[1]*b[1]+a[2]*b[2]
    def cross3(a,b) = [a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]]
    def length(a) = Math.sqrt(dot(a,a))
    def distance(a,b) = length(sub(a,b))
    def clamp(value) = [[value,0.0].max,1.0].min

    def cell_key(point,side)
      point.map { |value| (value/side).floor }
    end

    def issue!(issues,issue)
      raise ArgumentError,'3D topology issue ceiling exceeded; refuse incomplete analysis' if issues.length>=MAX_ISSUES
      issues << issue
    end

    def segments(records)
      result=[]
      records.each_with_index do |record,stroke|
        points=record.fetch(:points).map { |point| TopologyReview.finite_point!(point) }
        raise ArgumentError,'3D stroke must contain at least two points' if points.length<2
        points.each_cons(2).with_index do |(a,b),index|
          raise ArgumentError,'zero-length 3D segment cannot be reviewed' if distance(a,b)<=EPS_MM
          result << {
            a:a,b:b,stroke:stroke,segment:index,count:points.length-1,
            closed:record[:closed]==true,
            bbox:[[a[0],b[0]].min,[a[1],b[1]].min,[a[2],b[2]].min,
                  [a[0],b[0]].max,[a[1],b[1]].max,[a[2],b[2]].max]
          }
          raise ArgumentError,'3D topology segment ceiling exceeded' if result.length>MAX_SEGMENTS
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

    def collinear_overlap(a,b)
      u=sub(a[:b],a[:a]);v=sub(b[:b],b[:a]);w=sub(b[:a],a[:a])
      lu=length(u);lv=length(v)
      # Cross-product magnitude is mm²; normalize by both segment lengths
      # with a dimensionless angular tolerance. EPS_MM here would scale with
      # drawing size and can misclassify long, slightly divergent segments.
      return nil if length(cross3(u,v))>PARAM_EPS*lu*lv
      return nil if length(cross3(u,w))>EPS_MM*lu
      return nil if length(cross3(sub(b[:b],a[:a]),u))>EPS_MM*lu
      uu=dot(u,u);vv=dot(v,v)
      t0=dot(w,u)/uu
      t1=dot(sub(b[:b],a[:a]),u)/uu
      lo=[0.0,[t0,t1].min].max
      hi=[1.0,[t0,t1].max].min
      return nil unless (hi-lo)*lu>EPS_MM
      param_a=(lo+hi)*0.5
      point=add(a[:a],scale(u,param_a))
      param_b=dot(sub(point,b[:a]),v)/vv
      {point:point,param_a:param_a,param_b:param_b}
    end

    # Closest points on two finite 3D segments. Returns [point_a, point_b,
    # distance, parameter_a, parameter_b]; no XY projection is involved.
    def closest_segments(a0,a1,b0,b1)
      u=sub(a1,a0);v=sub(b1,b0);w=sub(a0,b0)
      aa=dot(u,u);bb=dot(u,v);cc=dot(v,v);dd=dot(u,w);ee=dot(v,w)
      raise ArgumentError,'nonfinite 3D segment metric' unless [aa,bb,cc,dd,ee].all?(&:finite?)
      raise ArgumentError,'degenerate 3D segment' if aa<=EPS_MM*EPS_MM || cc<=EPS_MM*EPS_MM
      cross_uv=cross3(u,v)
      denominator=dot(cross_uv,cross_uv)
      raise ArgumentError,'3D segment angle metric overflowed' unless denominator.finite?
      # |u×v|² is aa*cc*sin²(theta), computed directly to avoid
      # catastrophic cancellation in aa*cc - dot(u,v)² for near-parallel lines.
      s=if denominator>(PARAM_EPS*PARAM_EPS)*aa*cc
          clamp((bb*ee-cc*dd)/denominator)
        else
          0.0
        end
      t=(bb*s+ee)/cc
      if t<0.0
        t=0.0
        s=clamp(-dd/aa)
      elsif t>1.0
        t=1.0
        s=clamp((bb-dd)/aa)
      end
      pa=add(a0,scale(u,s))
      pb=add(b0,scale(v,t))
      d=distance(pa,pb)
      raise ArgumentError,'3D closest-segment calculation overflowed' unless d.finite?
      [pa,pb,d,s,t]
    end

    def outer_endpoint?(segment,param)
      (param<=PARAM_EPS && segment[:segment].zero?) ||
        (param>=1.0-PARAM_EPS && segment[:segment]==segment[:count]-1)
    end

    def classify(segment_a,segment_b,distance_mm,param_a,param_b)
      return :self_intersection if segment_a[:stroke]==segment_b[:stroke]
      a_end=param_a<=PARAM_EPS || param_a>=1.0-PARAM_EPS
      b_end=param_b<=PARAM_EPS || param_b>=1.0-PARAM_EPS
      if !a_end && !b_end
        :spatial_crossing
      elsif a_end ^ b_end
        (a_end && !outer_endpoint?(segment_a,param_a)) ||
          (b_end && !outer_endpoint?(segment_b,param_b)) ?
            :spatial_vertex_t_junction : :spatial_t_junction
      else
        a_outer=outer_endpoint?(segment_a,param_a)
        b_outer=outer_endpoint?(segment_b,param_b)
        if a_outer && b_outer
          :spatial_aligned_endpoints_not_welded
        elsif a_outer ^ b_outer
          :spatial_vertex_t_junction
        else
          :spatial_vertex_crossing
        end
      end
    end

    # A single contact at an existing polyline vertex can be discovered
    # through two adjacent segments (or four segment pairs when both strokes
    # have an internal vertex). Collapse those reports into one review item.
    # Preserve every contributing segment pair so the UI/audit does not lose
    # the source evidence behind the canonical issue.
    def endpoint_to_segment_gaps(endpoints,grid,side,segs,gap_mm,issues)
      visited={}
      endpoints.each_with_index do |endpoint,endpoint_index|
        cx,cy,cz=cell_key(endpoint[:point],side)
        (-1..1).each do |dx|
          (-1..1).each do |dy|
            (-1..1).each do |dz|
              grid[[cx+dx,cy+dy,cz+dz]].each do |segment_index|
                key=[endpoint_index,segment_index]
                next if visited[key]
                visited[key]=true
                segment=segs[segment_index]
                next if endpoint[:stroke]==segment[:stroke]
                vector=sub(segment[:b],segment[:a])
                length2=dot(vector,vector)
                next unless length2.finite? && length2>EPS_MM*EPS_MM
                parameter=clamp(dot(sub(endpoint[:point],segment[:a]),vector)/length2)
                nearest=add(segment[:a],scale(vector,parameter))
                gap=distance(endpoint[:point],nearest)
                next unless gap>EPS_MM && gap<=gap_mm
                at_start=parameter<=PARAM_EPS
                at_end=parameter>=1.0-PARAM_EPS
                # Outer stroke endpoints are already represented by the
                # endpoint-to-endpoint gap pass below. Internal vertices are
                # retained here and later deduplicated across adjacent spans.
                next if at_start && segment[:segment].zero?
                next if at_end && segment[:segment]==segment[:count]-1
                issue!(issues,{
                  type: :spatial_endpoint_to_segment_gap,
                  stroke_a:endpoint[:stroke],stroke_b:segment[:stroke],
                  segment_a:nil,segment_b:segment[:segment],
                  endpoint_a:endpoint[:side],
                  endpoint_b:(at_start || at_end ? 'vertex' : 'interior'),
                  parameter_b:parameter,
                  point_mm:scale(add(endpoint[:point],nearest),0.5),
                  distance_mm:gap.round(9)
                })
              end
            end
          end
        end
      end
    end

    def deduplicate_issues(issues)
      unique=[]
      issues.each do |issue|
        point=issue[:point_mm]
        match=unique.find do |candidate|
          next false unless candidate[:type]==issue[:type] &&
            candidate[:stroke_a]==issue[:stroke_a] &&
            candidate[:stroke_b]==issue[:stroke_b]
          candidate_point=candidate[:point_mm]
          point && candidate_point && distance(point,candidate_point)<=EPS_MM*2.0
        end
        pair=[issue[:segment_a],issue[:segment_b]]
        if match
          pairs=Array(match[:related_segment_pairs])
          pairs << pair unless pairs.include?(pair)
          match[:related_segment_pairs]=pairs
          match[:segment_a_indices]=pairs.map(&:first).compact.uniq.sort
          match[:segment_b_indices]=pairs.map(&:last).compact.uniq.sort
          match[:distance_mm]=[match[:distance_mm].to_f,issue[:distance_mm].to_f].min
        else
          copy=issue.dup
          copy[:related_segment_pairs]=[pair]
          copy[:segment_a_indices]=[issue[:segment_a]].compact
          copy[:segment_b_indices]=[issue[:segment_b]].compact
          unique << copy
        end
      end
      unique
    end

    def analyze(records,gap_mm:TopologyReview::GAP_MM)
      raise ArgumentError,'3D topology records must be a nonempty Array' unless records.is_a?(Array) && !records.empty?
      raise ArgumentError,'invalid 3D endpoint gap limit' unless
        gap_mm.is_a?(Numeric) && gap_mm.finite? && gap_mm>0 && gap_mm<=TopologyReview::GAP_MM
      segs=segments(records)
      coords=segs.flat_map { |segment| [segment[:a],segment[:b]] }
      mins=3.times.map { |axis| coords.map { |point| point[axis] }.min }
      maxs=3.times.map { |axis| coords.map { |point| point[axis] }.max }
      extent=[0,1,2].map { |axis| maxs[axis]-mins[axis] }.max
      raise ArgumentError,'3D topology coordinate range overflow' unless extent.finite?
      side=[extent/[segs.length,1].max**(1.0/3.0),gap_mm].max
      grid=Hash.new { |hash,key| hash[key]=[] }
      references=0
      segs.each_with_index do |segment,index|
        box=segment[:bbox]
        low=3.times.map { |axis| (box[axis]/side).floor }
        high=3.times.map { |axis| (box[axis+3]/side).floor }
        count=3.times.map { |axis| high[axis]-low[axis]+1 }.reduce(1,:*)
        raise ArgumentError,'3D topology grid reference ceiling exceeded' if references+count>MAX_CELL_REFERENCES
        (low[0]..high[0]).each do |x|
          (low[1]..high[1]).each do |y|
            (low[2]..high[2]).each { |z| grid[[x,y,z]] << index }
          end
        end
        references+=count
      end

      issues=[]
      visited={}
      grid.each_value do |bucket|
        bucket.each_with_index do |i,index|
          bucket[(index+1)..-1].each do |j|
            key=i<j ? [i,j] : [j,i]
            next if visited[key]
            visited[key]=true
            raise ArgumentError,'3D topology pair ceiling exceeded' if visited.length>MAX_PAIRS
            a=segs[i];b=segs[j]
            adjacent=adjacent?(a,b)
            overlap=collinear_overlap(a,b)
            if overlap
              issue!(issues,{
                type:(a[:stroke]==b[:stroke] ? :spatial_self_intersection : :spatial_collinear_overlap),
                stroke_a:a[:stroke],stroke_b:b[:stroke],
                segment_a:a[:segment],segment_b:b[:segment],
                parameter_a:overlap[:param_a],parameter_b:overlap[:param_b],
                point_mm:overlap[:point],distance_mm:0.0
              })
              next
            end
            # Consecutive polyline segments normally meet at their shared
            # vertex and are ignored. A collinear backtrack/overlap is not a
            # normal adjacency and was handled above as a self-intersection.
            next if adjacent
            pa,pb,d,s,t=closest_segments(a[:a],a[:b],b[:a],b[:b])
            next if d>EPS_MM
            type=classify(a,b,d,s,t)
            point=scale(add(pa,pb),0.5)
            issue!(issues,{
              type:(a[:stroke]==b[:stroke] ? :spatial_self_intersection : type),
              stroke_a:a[:stroke],stroke_b:b[:stroke],
              segment_a:a[:segment],segment_b:b[:segment],
              parameter_a:s,parameter_b:t,point_mm:point,
              distance_mm:d.round(12)
            })
          end
        end
      end

      endpoints=[]
      records.each_with_index do |record,stroke|
        points=record.fetch(:points)
        endpoints << {stroke:stroke,side:'start',point:TopologyReview.finite_point!(points.first)}
        endpoints << {stroke:stroke,side:'end',point:TopologyReview.finite_point!(points.last)}
      end
      endpoint_to_segment_gaps(endpoints,grid,side,segs,gap_mm,issues)
      endpoint_cells=Hash.new { |hash,key| hash[key]=[] }
      endpoints.each_with_index do |endpoint,index|
        endpoint_cells[cell_key(endpoint[:point],gap_mm)] << index
      end
      endpoint_pairs=0
      seen_endpoint_pairs={}
      endpoints.each_with_index do |a,i|
        cx,cy,cz=cell_key(a[:point],gap_mm)
        (-1..1).each do |dx|
          (-1..1).each do |dy|
            (-1..1).each do |dz|
              endpoint_cells[[cx+dx,cy+dy,cz+dz]].each do |j|
                next if i>=j
                key=[i,j]
                next if seen_endpoint_pairs[key]
                seen_endpoint_pairs[key]=true
                endpoint_pairs+=1
                raise ArgumentError,'3D endpoint pair ceiling exceeded' if endpoint_pairs>MAX_PAIRS
                b=endpoints[j]
                next if a[:stroke]==b[:stroke]
                d=distance(a[:point],b[:point])
                next unless d>EPS_MM && d<=gap_mm
                issue!(issues,{
                  type: :spatial_endpoint_gap,stroke_a:a[:stroke],stroke_b:b[:stroke],
                  segment_a:nil,segment_b:nil,endpoint_a:a[:side],endpoint_b:b[:side],
                  point_mm:scale(add(a[:point],b[:point]),0.5),
                  distance_mm:d.round(9)
                })
              end
            end
          end
        end
      end

      issues=deduplicate_issues(issues)
      counts=Hash.new(0)
      issues.each { |issue| counts[issue[:type].to_s]+=1 }
      {
        status: :reviewed_3d,issues:issues,counts:counts,
        segment_count:segs.length,complete:true,
        requires_explicit_review:!issues.empty?,
        group_geometry_welded:false,native_connection_supported:false,
        coordinate_space:'world_mm_3d',classification_only:true,
        spatial_projection_used:false
      }
    end
  end
end
