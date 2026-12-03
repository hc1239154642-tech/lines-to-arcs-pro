# frozen_string_literal: true
require_relative 'precision_standard'
# PDF vector path payload -> model point chains. Does not depend on SketchUp.
require 'json'
require_relative 'hybrid_engine'
require_relative 'scale_calibration'

module LinesToArcs3
  module VectorPaths
    module_function
    MAX_STROKES = 500
    MAX_SEGMENTS = 50_000
    MAX_POINTS_PER_STROKE = 12_000
    MAX_TOTAL_POINTS = 60_000
    PDF_FLATNESS_MM = PrecisionStandard::PDF_FLATNESS_MM
    TOTAL_TOLERANCE_MM = PrecisionStandard::LIMIT_MM

    def finite_positive!(v, label)
      value = Float(v)
      raise ArgumentError, "#{label} must be finite and > 0" unless value.finite? && value > 0.0
      value
    end

    def pt2(point)
      raise ArgumentError, 'invalid vector point' unless point.is_a?(Array) && point.length == 2
      v = point.map { |x| Float(x) }
      raise ArgumentError, 'non-finite vector coordinate' unless v.all?(&:finite?) && v.all? { |x| x.abs < 1e9 }
      v
    end

    def distance(a,b)
      Math.hypot(a[0]-b[0],a[1]-b[1])
    end

    # Retain source DXF segment identity and original (pre-normalization)
    # geometry all the way through fitting. Non-DXF vector formats legitimately
    # have no entity handle and therefore produce no DXF provenance rows.
    def source_segment_refs(segments,source_sha256:nil)
      Array(segments).filter_map do |segment|
        next unless segment.is_a?(Hash)
        handle=(segment['source_entity_handle'] || '').to_s
        type=(segment['source_entity_type'] || '').to_s
        index=segment['source_entity_segment_index']
        geometry=segment['source_geometry']
        document_sha=(segment['source_document_sha256'] || source_sha256).to_s
        present=!handle.empty? || !type.empty? || !index.nil? || !geometry.nil?
        next unless present
        raise ArgumentError,'incomplete DXF source segment identity' if handle.empty? || type.empty? || index.nil?
        raise ArgumentError,'DXF source segment geometry is missing' unless geometry.is_a?(Hash)
        number=Integer(index)
        raise ArgumentError,'negative DXF source segment index' if number.negative?
        raise ArgumentError,'invalid DXF source document SHA-256' if !document_sha.empty? && !document_sha.match?(/\A[0-9a-f]{64}\z/)
        ref={source_entity_handle:handle,source_entity_type:type,
             source_entity_segment_index:number,
             source_geometry:JSON.parse(JSON.generate(geometry))}
        ref[:source_document_sha256]=document_sha unless document_sha.empty?
        ref
      end
    end

    # Map each source entity segment to the persistent IDs of the native output
    # component that represents it. A line child is one-to-one; an ARC/CIRCLE
    # segment or a coalesced Bulge run maps to its complete ArcCurve Edge set.
    # Non-analytic fallback is explicitly labelled stroke-level many-to-many.
    def source_segment_output_map(fit,edge_id_groups,fallback_refs:[])
      children=fit[:model_type]==:composite ? Array(fit[:segments]) : [fit]
      groups=Array(edge_id_groups)
      raise ArgumentError,'source segment output groups do not match fitted children' unless groups.length==children.length
      entries={}
      children.each_with_index do |child,index|
        refs=Array(child[:source_entity_segments])
        next if refs.empty?
        ids=Array(groups[index]).map do |value|
          number=Integer(value)
          raise ArgumentError,'invalid output Edge persistent_id' unless number.positive?
          number
        end.uniq.sort
        raise ArgumentError,'DXF source segment has no output Edge persistent_id' if ids.empty?
        refs.each do |ref|
          handle=(ref[:source_entity_handle] || ref['source_entity_handle']).to_s
          type=(ref[:source_entity_type] || ref['source_entity_type']).to_s
          segment_index=Integer(ref[:source_entity_segment_index] || ref['source_entity_segment_index'])
          geometry=ref[:source_geometry] || ref['source_geometry']
          raise ArgumentError,'invalid source segment mapping identity' if handle.empty? || type.empty? || segment_index.negative? || !geometry.is_a?(Hash)
          document_sha=(ref[:source_document_sha256] || ref['source_document_sha256'] || '').to_s
          key=[document_sha,handle,type,segment_index]
          scope=child[:model_type]==:line && ids.length==1 ? 'exact_dxf_line_segment' : 'analytic_curve_component'
          current=entries[key]
          if current
            raise ArgumentError,'conflicting source geometry for one DXF segment identity' unless
              JSON.generate(current[:source_geometry])==JSON.generate(geometry)
            current[:output_edge_persistent_ids]=(current[:output_edge_persistent_ids]+ids).uniq.sort
          else
            entries[key]={source_document_sha256:document_sha.empty? ? nil : document_sha,
              source_entity_handle:handle,source_entity_type:type,
              source_entity_segment_index:segment_index,source_geometry:geometry,
              output_edge_persistent_ids:ids,mapping_scope:scope}.reject { |_name,value| value.nil? }
          end
        end
      end
      if entries.empty? && !Array(fallback_refs).empty?
        ids=groups.flatten.map { |value| Integer(value) }.uniq.sort
        raise ArgumentError,'fallback DXF stroke has no output Edge persistent_ids' if ids.empty?
        Array(fallback_refs).each do |ref|
          handle=(ref[:source_entity_handle] || ref['source_entity_handle']).to_s
          type=(ref[:source_entity_type] || ref['source_entity_type']).to_s
          segment_index=Integer(ref[:source_entity_segment_index] || ref['source_entity_segment_index'])
          geometry=ref[:source_geometry] || ref['source_geometry']
          raise ArgumentError,'invalid fallback source segment identity' if handle.empty? || type.empty? || segment_index.negative? || !geometry.is_a?(Hash)
          document_sha=(ref[:source_document_sha256] || ref['source_document_sha256'] || '').to_s
          key=[document_sha,handle,type,segment_index]
          entries[key]={source_document_sha256:document_sha.empty? ? nil : document_sha,
            source_entity_handle:handle,source_entity_type:type,
            source_entity_segment_index:segment_index,source_geometry:geometry,
            output_edge_persistent_ids:ids,mapping_scope:'source_stroke_fallback'}.reject { |_name,value| value.nil? }
        end
      end
      entries.values.sort_by do |item|
        [item[:source_document_sha256].to_s,item[:source_entity_handle],item[:source_entity_type],item[:source_entity_segment_index]]
      end
    end


    # Explicit page physical width or a two-point distance; PDF page points are
    # arbitrary model units when no drawing-scale reference has been provided.
    def calibration(payload, mode:, page_width_mm: nil, point_a: nil, point_b: nil,
                    reference_distance_mm: nil, uncertainty_mm: nil, source_unit: nil)
      w = finite_positive!(payload.fetch('page_width_pt'), 'page width')
      h = finite_positive!(payload.fetch('page_height_pt'), 'page height')
      uncertainty = uncertainty_mm.nil? || uncertainty_mm.to_s.strip.empty? ? nil : Float(uncertainty_mm)
      raise ArgumentError, 'invalid reference uncertainty' if uncertainty && (!uncertainty.finite? || uncertainty < 0)
      case mode.to_sym
      when :page_width_mm
        mm = finite_positive!(page_width_mm, 'page width in mm')
        factor = mm/w
        reference = {'page_width_mm'=>mm}
        physical = true
      when :two_point_mm
        a, b = pt2(point_a), pt2(point_b)
        raise ArgumentError, 'calibration points must be on the page' unless [a,b].all? { |p| p[0].between?(0,w) && p[1].between?(0,h) }
        length_pt = distance(a,b)
        raise ArgumentError, 'two calibration points coincide' if length_pt <= 1e-9
        mm = finite_positive!(reference_distance_mm, 'known distance')
        factor = mm/length_pt
        reference = {'point_a_pt'=>a, 'point_b_pt'=>b, 'known_distance_mm'=>mm, 'distance_pt'=>length_pt}
        physical = true
      when :source_unit_mm
        unit=ScaleCalibration.normalize_unit(source_unit)
        factor=ScaleCalibration.unit_factor(unit)
        physical=true
        reference={'source_unit'=>unit,'mm_per_source_unit'=>factor,'user_declared'=>true}
      when :pdf_points_only
        factor = 1.0 # display: 1 PDF point -> 1 arbitrary output unit (one SU mm internally)
        physical = false
        reference = {}
      else
        raise ArgumentError, 'unknown PDF calibration mode'
      end
      raise ArgumentError, 'scale factor out of supported range' unless factor.finite? && factor.between?(1e-9,1e6)
      {'mode'=>mode.to_s,'page_width_pt'=>w,'page_height_pt'=>h,
       'mm_per_pt'=>factor,'mm_per_source_unit'=>factor,'physically_calibrated'=>physical,
       'drawing_scale_verified'=>[:page_width_mm,:two_point_mm].include?(mode.to_sym),
       'scale_semantics'=>mode.to_sym == :source_unit_mm ? 'explicit_source_unit_1_to_1_assumption' : (physical ? 'user_reference_calibration' : 'uncalibrated_display'),
       'source_unit'=>mode.to_sym == :source_unit_mm ? reference['source_unit'] : nil,
       'units'=>physical ? 'mm' : 'arbitrary_pdf_point',
       'scale_uncertainty_mm'=>uncertainty,'reference'=>reference}
    end

    def model_point(p,cal)
      x,y=pt2(p)
      scale=cal.fetch('mm_per_pt')
      [x*scale,(cal.fetch('page_height_pt')-y)*scale,0.0]
    end

    def lerp(a,b)
      [(a[0]+b[0])*0.5,(a[1]+b[1])*0.5]
    end

    def point_segment_distance(p,a,b)
      dx=b[0]-a[0]; dy=b[1]-a[1]
      norm=dx*dx+dy*dy
      return distance(p,a) if norm <= 1e-26
      t=((p[0]-a[0])*dx+(p[1]-a[1])*dy)/norm
      t=[[t,0.0].max,1.0].min
      distance(p,[a[0]+t*dx,a[1]+t*dy])
    end

    # Since a cubic Bezier lies inside the convex hull of its controls, the
    # maximum distance of the two controls to the finite chord bounds the
    # curve-to-chord error. Recursively split for a conservative local bound.
    def flatten_cubic!(cp, out, flatness, depth, stats)
      p0,p1,p2,p3=cp
      bound=[point_segment_distance(p1,p0,p3),point_segment_distance(p2,p0,p3)].max
      if bound <= flatness
        out << [p3[0],p3[1],0.0]
        stats[:max_bound_mm]=[stats[:max_bound_mm],bound].max
        return
      end
      raise ArgumentError, 'Bezier requires excessive subdivision; refuse' if depth >= 18
      p01=lerp(p0,p1);p12=lerp(p1,p2);p23=lerp(p2,p3)
      p012=lerp(p01,p12);p123=lerp(p12,p23);m=lerp(p012,p123)
      flatten_cubic!([p0,p01,p012,m],out,flatness,depth+1,stats)
      flatten_cubic!([m,p123,p23,p3],out,flatness,depth+1,stats)
    end

    # Parametric ellipse is approximated by ordered line chords. For any
    # twice-differentiable curve with ||p''(t)|| <= M, deviation from the
    # interpolating chord is <= M * delta_t^2 / 8 (all t in the subinterval).
    # This is a source-to-polyline conservative geometric certificate.
    def sample_elliptical_arc!(segment,cal,points,flatness_mm,stats)
      center=pt2(segment.fetch('center'))
      rx=finite_positive!(segment.fetch('rx'),'ellipse rx')
      ry=finite_positive!(segment.fetch('ry'),'ellipse ry')
      rotation=Float(segment.fetch('rotation_rad'))
      angle=Float(segment.fetch('start_rad'))
      sweep=Float(segment.fetch('sweep_rad'))
      raise ArgumentError,'invalid ellipse angles' unless [rotation,angle,sweep].all?(&:finite?) && sweep.abs > 1e-12 && sweep.abs <= Math::PI*2+1e-6
      factor=finite_positive!(cal.fetch('mm_per_pt'),'calibration factor')
      bound2=[rx,ry].max*factor
      step=Math.sqrt(8.0*flatness_mm/bound2)
      raise ArgumentError,'ellipse requires excessive subdivision' unless step.finite? && step>0
      count=(sweep.abs/step).ceil
      raise ArgumentError,'ellipse exceeds point safety limit' if count > MAX_POINTS_PER_STROKE
      c=Math.cos(rotation);s=Math.sin(rotation)
      at=lambda do |theta|
        x=center[0]+rx*c*Math.cos(theta)-ry*s*Math.sin(theta)
        y=center[1]+rx*s*Math.cos(theta)+ry*c*Math.sin(theta)
        model_point([x,y],cal)
      end
      a=at.call(angle);b=at.call(angle+sweep)
      raise ArgumentError,'ellipse start not equal to source endpoint' if Math.hypot(a[0]-points.last[0],a[1]-points.last[1])>1e-5
      expected_end=model_point(segment.fetch('p')[-1],cal)
      raise ArgumentError,'ellipse end not equal to source endpoint' if Math.hypot(b[0]-expected_end[0],b[1]-expected_end[1])>1e-5
      (1..count).each { |i| points << at.call(angle+sweep*i/count) }
      # Explicit stored chord endpoint avoids floating-point seam drift.
      points[-1]=expected_end
      bound=bound2*(sweep/count)**2/8.0
      stats[:max_bound_mm]=[stats[:max_bound_mm],bound].max
    end

    def validate_payload!(payload)
      raise ArgumentError, 'wrong vector payload schema' unless payload.is_a?(Hash) && payload['schema']=='lta-vector-paths-v1'
      raise ArgumentError, 'invalid vector PDF source hash' unless payload['pdf_sha256'].is_a?(String) && payload['pdf_sha256'].match?(/\A[0-9a-f]{64}\z/)
      finite_positive!(payload['page_width_pt'],'page width')
      finite_positive!(payload['page_height_pt'],'page height')
      strokes=payload['strokes']
      raise ArgumentError, 'stroked path list missing or unsafe' unless strokes.is_a?(Array) && !strokes.empty? && strokes.length <= MAX_STROKES
      raise ArgumentError, 'too many vector segments' if strokes.sum { |s| Array(s['segments']).size } > MAX_SEGMENTS
      true
    end

    def vector_points(stroke, calibration, flatness_mm: PDF_FLATNESS_MM)
      segments=stroke['segments']
      raise ArgumentError, 'empty stroked path' unless segments.is_a?(Array) && !segments.empty?
      points=[];stats={max_bound_mm:0.0, cubic_segments:0}
      previous=nil
      segments.each do |segment|
        control=Array(segment['p']).map { |p| model_point(p,calibration)[0,2] }
        case segment['type']
        when 'line'
          raise ArgumentError, 'invalid straight line segment' unless control.length==2
          raise ArgumentError, 'zero length PDF line' if distance(*control) <= 1e-9
        when 'cubic'
          raise ArgumentError, 'invalid cubic Bezier segment' unless control.length==4
          stats[:cubic_segments]+=1
        when 'elliptical_arc','circular_arc'
          raise ArgumentError, 'invalid SVG/DXF elliptical arc endpoints' unless control.length==2
        else
          raise ArgumentError, "unsupported vector segment #{segment['type'].inspect}"
        end
        if previous && distance(previous, control[0]) > 1e-5
          raise ArgumentError, 'PDF subpath has a disconnected segment; refuse auto-join'
        end
        points << [control[0][0],control[0][1],0.0] if points.empty?
        if segment['type']=='line'
          points << [control[1][0],control[1][1],0.0]
        elsif segment['type']=='elliptical_arc' || segment['type']=='circular_arc'
          sample_elliptical_arc!(segment,calibration,points,flatness_mm,stats)
        else
          flatten_cubic!(control,points,flatness_mm,0,stats)
        end
        previous=control[-1]
        raise ArgumentError, 'PDF curve exceeds point safety limit' if points.length > MAX_POINTS_PER_STROKE
      end
      closed=!!stroke['closed']
      raise ArgumentError, 'closed-path flag inconsistent with geometry' if closed && distance(points[0],points[-1]) > 1e-5
      [points,closed,stats]
    end


    # DXF ARC/CIRCLE/Bulge paths carry exact analytic circle parameters.
    # Preserve that geometry instead of flattening it and asking HybridEngine
    # to rediscover a circle. Point samples remain available for preview and
    # conservative topology review only; they are not the output geometry.
    def analytic_circular_fit(stroke, calibration, points, source_sha256:nil)
      segments=stroke['segments']
      return nil unless segments.is_a?(Array) && !segments.empty? &&
                        segments.all? { |segment| segment['type']=='circular_arc' }

      factor=finite_positive!(calibration.fetch('mm_per_pt'),'calibration factor')
      first=segments.first
      center_source=pt2(first.fetch('center'))
      rx=finite_positive!(first.fetch('rx'),'DXF circle radius')
      ry=finite_positive!(first.fetch('ry'),'DXF circle radius')
      source_radius=(rx+ry)*0.5
      source_eps=[1.0e-10,source_radius*1.0e-10].max
      raise ArgumentError,'DXF circular arc has unequal radii' if (rx-ry).abs>source_eps
      center=model_point(center_source,calibration)
      radius=source_radius*factor
      raise ArgumentError,'DXF circular arc radius is invalid after calibration' unless radius.finite? && radius>0.0

      starts=[]
      ends=[]
      signed_sweep=0.0
      direction=nil
      segments.each_with_index do |segment,index|
        current_center=pt2(segment.fetch('center'))
        current_rx=finite_positive!(segment.fetch('rx'),'DXF circle radius')
        current_ry=finite_positive!(segment.fetch('ry'),'DXF circle radius')
        raise ArgumentError,'DXF circular arc center changed inside one path' if distance(current_center,center_source)>source_eps
        raise ArgumentError,'DXF circular arc radius changed inside one path' if
          (current_rx-source_radius).abs>source_eps || (current_ry-source_radius).abs>source_eps
        source_sweep=Float(segment.fetch('sweep_rad'))
        raise ArgumentError,'DXF circular arc sweep is invalid' unless source_sweep.finite? &&
          source_sweep.abs>1.0e-12 && source_sweep.abs<=Math::PI*2.0+1.0e-8
        sign=source_sweep<0.0 ? -1 : 1
        raise ArgumentError,'DXF circular arc changes direction inside one path' if direction && direction!=sign
        direction=sign
        p=Array(segment.fetch('p'))
        raise ArgumentError,'DXF circular arc needs exactly two endpoints' unless p.length==2
        a=model_point(p[0],calibration)
        b=model_point(p[1],calibration)
        if index>0
          raise ArgumentError,'DXF circular arc segments are disconnected' if distance(ends[-1],a)>1.0e-6
        end
        starts << a
        ends << b
        signed_sweep -= source_sweep # Canonical Y-down is flipped back to model Y-up.
      end

      raise ArgumentError,'DXF circular arc total sweep exceeds one revolution' if
        signed_sweep.abs>Math::PI*2.0+1.0e-7
      start_point=starts.first
      end_point=ends.last
      radial=[start_point[0]-center[0],start_point[1]-center[1],start_point[2]-center[2]]
      radial_length=Math.sqrt(radial.sum { |v| v*v })
      raise ArgumentError,'DXF circular arc start point is not on its source circle' if
        (radial_length-radius).abs>1.0e-6
      xaxis=radial.map { |v| v/radial_length }
      full=(signed_sweep.abs-2.0*Math::PI).abs<=1.0e-7
      closed=stroke['closed']==true
      raise ArgumentError,'DXF full-circle flag disagrees with analytic sweep' if full!=closed
      normal=[0.0,0.0,signed_sweep<0.0 ? -1.0 : 1.0]
      yaxis=[normal[1]*xaxis[2]-normal[2]*xaxis[1],
             normal[2]*xaxis[0]-normal[0]*xaxis[2],
             normal[0]*xaxis[1]-normal[1]*xaxis[0]]
      sweep=signed_sweep.abs
      expected_end=3.times.map do |axis|
        center[axis]+radius*(xaxis[axis]*Math.cos(sweep)+yaxis[axis]*Math.sin(sweep))
      end
      raise ArgumentError,'DXF circular arc endpoint disagrees with source sweep' if
        Math.sqrt(expected_end.zip(end_point).sum { |a,b| (a-b)**2 })>1.0e-6
      endpoint_radii=starts+ends
      raise ArgumentError,'DXF circular arc endpoint is off its source circle' if
        endpoint_radii.any? { |point| (Math.sqrt(point.zip(center).sum { |a,b| (a-b)**2 })-radius).abs>1.0e-6 }

      handles=segments.map { |segment| segment['source_entity_handle'].to_s }.reject(&:empty?).uniq
      numeric_scale=[1.0,radius,center.map(&:abs).max || 1.0,
                     (starts+ends).flatten.map(&:abs).max || 1.0].max
      numeric_margin=numeric_scale*Float::EPSILON*64.0
      certificate={certified:true,max_bound_mm:numeric_margin,vertex_max_mm:numeric_margin,
                   numeric_margin_mm:numeric_margin,certificate: :dxf_analytic_circle_parameters_with_float_margin,
                   source_entity_handles:handles,formal_interval_arithmetic:false}
      {accepted:true,model_type:full ? :closed_circle : :arc,
       output_type:full ? :native_circle : :native_arc,
       center:center,radius:radius,normal:normal,xaxis:xaxis,sweep:sweep,
       sweep_signed:signed_sweep,start_point:start_point,end_point:end_point,
       max_error:0.0,rms_error:0.0,endpoint_locked:true,
       source_fit_certificate:certificate,algorithm: :dxf_analytic_circle_exact,
       source_point_count:points.length,source_entity_handles:handles,
       source_entity_types:segments.map { |segment| segment['source_entity_type'].to_s }.uniq,
       source_entity_segments:source_segment_refs(segments,source_sha256:source_sha256)}
    end

    def analytic_line_fit(segment, calibration, source_sha256:nil)
      source_points=Array(segment.fetch('p'))
      raise ArgumentError,'DXF line needs exactly two endpoints' unless source_points.length==2
      a=model_point(source_points[0],calibration)
      b=model_point(source_points[1],calibration)
      length=Math.sqrt(a.zip(b).sum { |x,y| (x-y)**2 })
      raise ArgumentError,'DXF line is degenerate after calibration' unless length.finite? && length>1.0e-12
      scale=[1.0,*a.map(&:abs),*b.map(&:abs)].max
      margin=scale*Float::EPSILON*64.0
      handles=[segment['source_entity_handle'].to_s].reject(&:empty?)
      types=[segment['source_entity_type'].to_s].reject(&:empty?)
      {accepted:true,model_type: :line,output_type: :native_line,
       start_point:a,end_point:b,max_error:0.0,rms_error:0.0,
       endpoint_locked:true,source_point_count:2,
       source_entity_handles:handles,source_entity_types:types,
       source_entity_segments:source_segment_refs([segment],source_sha256:source_sha256),
       source_fit_certificate:{certified:true,max_bound_mm:margin,
         vertex_max_mm:margin,numeric_margin_mm:margin,
         certificate: :dxf_analytic_line_parameters,
         source_entity_handles:handles,formal_interval_arithmetic:false},
       algorithm: :dxf_analytic_line_exact}
    end

    def analytic_composite_fit(stroke, calibration, source_sha256:nil)
      source=stroke['segments']
      return nil unless source.is_a?(Array) && !source.empty? &&
                        source.all? { |segment| %w[line circular_arc].include?(segment['type']) }
      return analytic_line_fit(source.first,calibration,source_sha256:source_sha256) if source.length==1 && source.first['type']=='line'
      return nil if source.length==1

      results=[]
      index=0
      while index<source.length
        segment=source[index]
        if segment['type']=='line'
          results << analytic_line_fit(segment,calibration,source_sha256:source_sha256)
          index+=1
          next
        end

        center=pt2(segment.fetch('center'))
        rx=finite_positive!(segment.fetch('rx'),'DXF circle radius')
        ry=finite_positive!(segment.fetch('ry'),'DXF circle radius')
        sweep=Float(segment.fetch('sweep_rad'))
        raise ArgumentError,'invalid DXF circular arc sweep' unless sweep.finite? && sweep.abs>1.0e-12
        sign=sweep<0.0 ? -1 : 1
        eps=[1.0e-10,[rx,ry].max*1.0e-10].max
        run=[]
        while index<source.length && source[index]['type']=='circular_arc'
          candidate=source[index]
          candidate_center=pt2(candidate.fetch('center'))
          candidate_rx=finite_positive!(candidate.fetch('rx'),'DXF circle radius')
          candidate_ry=finite_positive!(candidate.fetch('ry'),'DXF circle radius')
          candidate_sweep=Float(candidate.fetch('sweep_rad'))
          same_circle=distance(candidate_center,center)<=eps &&
            (candidate_rx-rx).abs<=eps && (candidate_ry-ry).abs<=eps
          same_direction=candidate_sweep.finite? && candidate_sweep.abs>1.0e-12 &&
            (candidate_sweep<0.0 ? -1 : 1)==sign
          break unless same_circle && same_direction
          run << candidate
          index+=1
        end
        raise ArgumentError,'empty analytic circular run' if run.empty?
        arc=analytic_circular_fit({'segments'=>run,'closed'=>false},
                                  calibration,Array.new(run.length+1),source_sha256:source_sha256)
        raise ArgumentError,'mixed DXF path contains a full-circle segment' if arc[:model_type]==:closed_circle
        results << arc
      end

      results.each_cons(2) do |a,b|
        gap=Math.sqrt(a[:end_point].zip(b[:start_point]).sum { |x,y| (x-y)**2 })
        raise ArgumentError,'mixed DXF line/arc segments are disconnected' if gap>1.0e-6
      end
      if stroke['closed']==true
        gap=Math.sqrt(results.first[:start_point].zip(results.last[:end_point]).sum { |x,y| (x-y)**2 })
        raise ArgumentError,'closed mixed DXF path does not close analytically' if gap>1.0e-6
      end
      return results.first if results.length==1

      handles=results.flat_map { |result| Array(result[:source_entity_handles]) }.uniq
      types=results.flat_map { |result| Array(result[:source_entity_types]) }.uniq
      margins=results.map { |result| result.dig(:source_fit_certificate,:max_bound_mm) }
      raise ArgumentError,'mixed DXF path is missing an analytic error certificate' unless
        margins.all? { |value| value.is_a?(Numeric) && value.finite? && value>=0.0 }
      {accepted:true,model_type: :composite,output_type: :native_line_arc_composite,
       segments:results,max_error:0.0,rms_error:0.0,endpoint_locked:true,
       source_point_count:results.sum { |result| result[:source_point_count].to_i },
       source_entity_handles:handles,source_entity_types:types,
       source_entity_segments:results.flat_map { |result| Array(result[:source_entity_segments]) },
       source_fit_certificate:{certified:true,max_bound_mm:margins.max,
         certificate: :dxf_analytic_line_arc_composite,
         source_entity_handles:handles,formal_interval_arithmetic:false},
       algorithm: :dxf_analytic_composite_exact}
    end

    def fit_strokes(payload,cal, tolerance_mm: TOTAL_TOLERANCE_MM)
      validate_payload!(payload)
      engine=HybridEngine.new(tolerance_mm:tolerance_mm,plane_tolerance_mm:tolerance_mm,
                              enable_helix:false,enable_spline:false)
      total=0
      outputs=payload['strokes'].map do |stroke|
        points,closed,stats=vector_points(stroke,cal)
        total += points.length
        raise ArgumentError, 'PDF exceeds total output point budget' if total>MAX_TOTAL_POINTS
        analytic_fit=nil
        if payload['source_format'].to_s=='dxf'
          analytic_fit=analytic_circular_fit(stroke,cal,points,source_sha256:payload['pdf_sha256'])
          analytic_fit ||= analytic_composite_fit(stroke,cal,source_sha256:payload['pdf_sha256'])
        end
        fit=analytic_fit || engine.fit(points,allow_composite:false)
        # Beziers/ellipses are not assumed to be circles. Native ArcCurve is
        # emitted only from explicit circular DXF semantics or a certified R83 fit.
        if ![:line,:arc,:closed_circle,:composite].include?(fit[:model_type])
          fit={accepted:false,reason:fit[:reason] || :noncircular_bezier}
        end
        analytic_source=[:dxf_analytic_line_exact,:dxf_analytic_circle_exact,
                         :dxf_analytic_composite_exact].include?(fit[:algorithm])
        source_handles=(Array(fit[:source_entity_handles])+[stroke['source_handle']]+
          Array(stroke['segments']).map { |segment| segment['source_entity_handle'] })
          .compact.map(&:to_s).reject(&:empty?).uniq
        source_types=(Array(fit[:source_entity_types])+[stroke['source_entity_type']]+
          Array(stroke['segments']).map { |segment| segment['source_entity_type'] })
          .compact.map(&:to_s).reject(&:empty?).uniq
        source_segment_indices=Array(stroke['segments']).filter_map { |segment| segment['source_entity_segment_index'] }
        {points:points,closed:closed,source_path:stroke['source_path'],
         source_handle:stroke['source_handle'],source_entity_type:stroke['source_entity_type'],
         source_entity_handles:source_handles,source_entity_types:source_types,
         source_entity_segment_indices:source_segment_indices,
         source_entity_segments:source_segment_refs(stroke['segments'],source_sha256:payload['pdf_sha256']),
         source_document_sha256:payload['pdf_sha256'],source_format:payload['source_format'],
         subpath:stroke['subpath'],fit:fit,
         vector_flatness_bound_mm:analytic_source ? 0.0 : stats[:max_bound_mm],
         preview_sampling_bound_mm:stats[:max_bound_mm],
         cubic_segments:stats[:cubic_segments],source_color:stroke['color'],
         source_layer:stroke['layer'] || 'default',source_color_hex:stroke['color_hex'],
         source_page:stroke['page'] || 1}
      end
      outputs
    end
  end
end
