# frozen_string_literal: true
require_relative 'chinese'
# LTA-011 P0 test candidate. Separate Python PDF extractor, SketchUp-side
# preview/transaction; shared Hybrid and SketchUpBuilder kernels unchanged.
require 'sketchup.rb'
require 'json'
require 'digest'
require 'open3'
require 'tmpdir'
require_relative '../lib/lines_to_arcs3/vector_paths'
require_relative '../lib/lines_to_arcs3/precision_certificate'
require_relative '../lib/lines_to_arcs3/r83_native_topology'
require_relative 'sketchup_builder'
require_relative 'geometry_integrity'
require_relative '../lib/lines_to_arcs3/topology_review_session'

module LinesToArcs3
  module VectorPDFCommands
    module_function
    EXTENSION_ROOT = File.expand_path('..', __dir__)
    def extraction_script
      File.join(EXTENSION_ROOT,'tools','pdf_vector_extract.py')
    end

    def extract_pdf(pdf, page)
      raise 'PDF extractor helper is missing from RBZ' unless File.file?(extraction_script)
      raise 'PDF is missing' unless File.file?(pdf)
      Dir.mktmpdir('lta-vector-pdf-') do |tmpdir|
        output=File.join(tmpdir,'paths.json')
        errors=[]
        [['py','-3'],['python'],['python3']].each do |python|
          begin
            stdout,stderr,status=Open3.capture3(*python,extraction_script,pdf,output,'--page',page.to_s)
            unless status.success?
              errors << "#{python.join(' ')}: #{stderr.to_s.strip[0,450]}"
              next
            end
            parsed=JSON.parse(File.read(output, encoding:'UTF-8'))
            VectorPaths.validate_payload!(parsed)
            raise 'PDF changed while extracting' unless Digest::SHA256.file(pdf).hexdigest == parsed.fetch('pdf_sha256')
            return parsed
          rescue Errno::ENOENT
            errors << "#{python.join(' ')} not available"
          end
        end
        raise "Vector PDF extraction failed. Install Python 3 and PyMuPDF, or check the source PDF.\n#{errors.join("\n")}" 
      end
    end

    def import_pdf
      model=Sketchup.active_model
      raise 'No valid SketchUp model' unless model && model.valid?
      unless model.active_entities == model.entities && (model.active_path || []).empty?
        UI.messagebox('导入矢量 PDF 前，请先返回模型根层级。')
        return false
      end
      pdf=UI.openpanel('选择矢量 PDF', '', 'PDF 文件|*.pdf||')
      return false unless pdf && !pdf.empty?
      page_selection=UI.inputbox(['PDF 页码（从 1 开始）'],[1],'选择 PDF 页码')
      return false unless page_selection
      page=Integer(page_selection[0])
      raise ArgumentError,'page number must be positive' if page < 1
      data=extract_pdf(pdf,page)
      mode_answer=UI.inputbox(['标定方式'],['页面宽度（mm）'],
        ['页面宽度（mm）|PDF 两点标定（mm）|仅 PDF 点（未标定）'],
        'PDF 比例标定')
      return false unless mode_answer
      mode=mode_answer[0].to_s
      cal=case mode
      when '页面宽度（mm）'
        default=data['page_width_pt']*25.4/72.0
        vals=UI.inputbox(['实际页面宽度（mm）', '参考值不确定度（mm，留空为未知）'],
                         [default.round(4),''],'PDF 页宽标定')
        return false unless vals
        VectorPaths.calibration(data,mode: :page_width_mm,page_width_mm: vals[0], uncertainty_mm:vals[1])
      when 'PDF 两点标定（mm）'
        vals=UI.inputbox(['A 点 X（PDF 点）','A 点 Y（PDF 点）','B 点 X（PDF 点）','B 点 Y（PDF 点）',
          '已知距离（mm）','参考值不确定度（mm，留空为未知）'],
          [0,0,data['page_width_pt'],0,200,''],'PDF 两点标定')
        return false unless vals
        VectorPaths.calibration(data,mode: :two_point_mm,point_a:[vals[0],vals[1]],
          point_b:[vals[2],vals[3]],reference_distance_mm:vals[4],uncertainty_mm:vals[5])
      when '仅 PDF 点（未标定）'
        VectorPaths.calibration(data,mode: :pdf_points_only)
      else
        raise ArgumentError,'unknown calibration choice'
      end
      records=VectorPaths.fit_strokes(data,cal)
      # Source Bezier flattening uses its own conservative error budget; fitting
      # and SketchUp polygonization must fit within the remainder.
      records.each do |r|
        next unless r[:fit][:accepted]
        begin
          available=VectorPaths::TOTAL_TOLERANCE_MM-r[:vector_flatness_bound_mm]
          raise 'Bezier flattening leaves no error margin' unless available > 0
          bound=SketchUpBuilder.preflight_total_budget!(r[:fit], tolerance_mm:available)
          r[:fit_output_bound_mm]=bound if bound.is_a?(Numeric)
        rescue StandardError => e
          r[:fit]={accepted:false,reason: :total_error_budget_exceeded,detail:e.message}
        end
      end
      snapshot=GeometryIntegrity.snapshot_context(model.entities,[])
      root_ids=model.entities.map { |e| GeometryIntegrity.identity(e) }.sort
      model.select_tool(VectorPDFPreviewTool.new(model,model.entities,pdf,page,data,cal,records,snapshot,root_ids))
      true
    rescue StandardError => e
      UI.messagebox("PDF 导入失败，模型未修改。\n#{Chinese.error(e)}")
      false
    end
  end

  class VectorPDFPreviewTool
    DISPLAY_POINTS_PER_STROKE = 800
    def initialize(model,entities,pdf,page,data,cal,records,snapshot,root_ids)
      @model,@entities,@pdf,@page,@data,@cal,@records,@snapshot,@root_ids=
        model,entities,pdf,page,data,cal,records,snapshot,root_ids
      @done=false
      @topology_session_records=records
      @topology_session=TopologyReviewSession.capture(@topology_session_records,source: :vector_import)
      @draw=records.map do |r|
        raw=r[:points]
        raw=sample_for_display(raw,DISPLAY_POINTS_PER_STROKE)
        raw.map { |p| Geom::Point3d.new(p[0].mm,p[1].mm,p[2].mm) }
      end
    end

    def activate
      Sketchup.status_text="矢量预览：#{@records.size} 条路径。蓝色为拟合曲线，橙色为源折线。单击或按 Enter 确认，Esc 取消。"
      @model.active_view.invalidate
    end
    def draw(view)
      view.line_width=2
      @draw.each_with_index do |pts,i|
        view.drawing_color=@records[i][:fit][:accepted] ? Sketchup::Color.new(35,125,215) : Sketchup::Color.new(215,130,45)
        view.draw(GL_LINE_STRIP,pts) if pts.size>=2
      end
    end
    def getExtents
      box=Geom::BoundingBox.new
      @draw.each { |arr| arr.each { |p| box.add(p) } }
      box
    end
    def onLButtonDown(_flags,_x,_y,_view)=commit
    def onKeyDown(key,_repeat,_flags,_view)
      return commit if key==13 || key==10
      return cancel if key==27
      false
    end
    def cancel
      return false if @done
      @done=true
      @model.select_tool(nil)
      true
    end
    def valid_context?
      Sketchup.active_model.equal?(@model) && @model.valid? && @model.active_entities==@entities && (@model.active_path||[]).empty?
    end
    def verify_root_before!
      raise 'active model/context changed' unless valid_context?
      raise 'PDF source changed since extraction' unless Digest::SHA256.file(@pdf).hexdigest==@data['pdf_sha256']
      raise 'original entity inventory changed' unless @entities.map { |e| GeometryIntegrity.identity(e) }.sort==@root_ids
      TopologyReviewSession.verify!(@topology_session,@topology_session_records)
      GeometryIntegrity.verify_preview!(@snapshot)
    end
    def verify_root_after!(group)
      expected=(@root_ids+[GeometryIntegrity.identity(group)]).sort
      raise 'unexpected root model mutation' unless @entities.map { |e| GeometryIntegrity.identity(e) }.sort==expected
      GeometryIntegrity.verify_preview!(@snapshot)
    end
    def confirm_warning
      arcs=@records.sum do |record|
        fit=record[:fit]
        next 0 unless fit[:accepted]
        fit[:model_type]==:composite ? fit[:segments].count { |part| [:arc,:closed_circle].include?(part[:model_type]) } : ([:arc,:closed_circle].include?(fit[:model_type]) ? 1 : 0)
      end
      lines=@records.sum do |record|
        fit=record[:fit]
        next 0 unless fit[:accepted]
        fit[:model_type]==:composite ? fit[:segments].count { |part| part[:model_type]==:line } : (fit[:model_type]==:line ? 1 : 0)
      end
      fallback=@records.count { |record| !record[:fit][:accepted] }
      physical=@cal['physically_calibrated'] ? '参考毫米比例' : '未标定的图纸单位'
      UI.messagebox("矢量 PDF 第 #{@page} 页，共 #{@records.size} 条描边路径。\n" \
        "原生圆弧或整圆 #{arcs} 条，直线 #{lines} 条，保留源折线 #{fallback} 条。\n" \
        "比例：#{physical}。标定不确定度以输入值为准。\n" \
        "已跳过仅填充的路径： #{@data['skipped_fill_only_paths']}.\n" \
        "#{TopologyReviewSession.summary(@topology_session)}\n" \
        "蓝色表示通过矢量拟合检查，图纸的实际尺寸需另行核实。\n" \
        "确认创建带有源文件信息的独立群组？",MB_YESNO)==IDYES
    end
    def commit
      return false if @done
      begin
        verify_root_before!
      rescue StandardError => e
        UI.messagebox("预览已失效。 #{Chinese.error(e)}")
        cancel
        return false
      end
      unless confirm_warning
        cancel
        return false
      end
      begin
        verify_root_before!
      rescue StandardError => e
        UI.messagebox("写入前检查失败。 #{Chinese.error(e)}")
        cancel
        return false
      end
      @done=true
      began=false
      committed=false
      begin
        began=@model.start_operation('线转弧 · 导入矢量 PDF',true)
        raise 'cannot start SketchUp transaction' unless began
        verify_root_before!
        group=@entities.add_group
        group.name="矢量导入 · #{File.basename(@pdf)} · 页码 #{@page}"
        dict='LinesToArcs3 VectorImport'
        group.set_attribute(dict,'source_filename',File.basename(@pdf))
        group.set_attribute(dict,'source_format',@data['source_format'] || 'pdf')
        if @data['source_format'].to_s=='dxf'
          group.set_attribute(dict,'dxf_insunits',Integer(@data['dxf_insunits'] || 0))
          group.set_attribute(dict,'dxf_original_bounds_json',JSON.generate(@data['dxf_original_bounds'] || []))
          group.set_attribute(dict,'dxf_entity_semantics_preserved',@data['dxf_entity_semantics_preserved']==true)
        end
        group.set_attribute(dict,'selected_pages_json',JSON.generate(@data['selected_pages'] || [@page]))
        group.set_attribute(dict,'excluded_by_filter_count',@data['excluded_by_filter_count'] || 0)
        group.set_attribute(dict,'ignored_non_curve_entities_json',JSON.generate(@data['ignored_non_curve_entities'] || {}))
        group.set_attribute(dict,'manual_exclusions_json',JSON.generate(@data['manual_exclusions'] || []))
        group.set_attribute(dict,'junction_decisions_json',JSON.generate(@data['junction_decisions'] || {}))
        group.set_attribute(dict,'manual_topology_edits_json',JSON.generate(@data['manual_topology_edits'] || []))
        existing_review=@data['topology_review'].is_a?(Hash) ? @data['topology_review'] : {}
        group.set_attribute(dict,'topology_review_json',
          JSON.generate(existing_review.merge('shared_session'=>TopologyReviewSession.report(@topology_session))))
        group.set_attribute(dict,'topology_connectivity_certified',false)
        group.set_attribute(dict,'source_sha256',@data['pdf_sha256'])
        group.set_attribute(dict,'page',@page)
        group.set_attribute(dict,'calibration_json',JSON.generate(@cal))
        group.set_attribute(dict,'physical_total_error_certified',false)
        group.set_attribute(dict,'skipped_fill_only_path_count',@data['skipped_fill_only_paths'])
        generated=0
        native_weld_plan=@data['native_weld_plan']
        welded_source_ids=native_weld_plan ? native_weld_plan.fetch(:connected_source_indices) : []
        @records.each_with_index do |r,i|
          next if welded_source_ids.include?(i) # rebuilt together in ONE SketchUp Entities context
          stroke=group.entities.add_group
          fit=r[:fit]
          native=fit[:accepted]
          stroke.name="笔画 #{i+1} · 第 #{r[:source_page] || @page} 页 · #{native ? Chinese.label(fit[:model_type]) : '源曲线采样'}"
          movement=r.fetch(:manual_topology_displacement_mm,0.0)
          flatness=r[:vector_flatness_bound_mm]
          raise 'invalid post-edit source/error bound' unless
            movement.is_a?(Numeric) && movement.finite? && movement>=0 &&
            flatness.is_a?(Numeric) && flatness.finite? && flatness>=0 &&
            movement+flatness<=VectorPaths::TOTAL_TOLERANCE_MM
          native_readback = nil
          segment_outputs = nil
          if native
            available=VectorPaths::TOTAL_TOLERANCE_MM-flatness-movement
            raise 'post-edit native geometry has no remaining error budget' if available<=0
            segment_outputs=SketchUpBuilder.create_with_segment_outputs(
              stroke.entities,fit,tolerance_mm:available)
            created=segment_outputs.flat_map { |item| item[:edges] }
          else
            pts=r[:points].map { |p| Geom::Point3d.new(p[0].mm,p[1].mm,p[2].mm) }
            created=stroke.entities.add_curve(pts)
            native_readback = verify_fallback_edges!(created,pts)
          end
          raise "missing PDF geometry output at stroke #{i+1}" unless created && !created.empty? && created.all?(&:valid?)
          if defined?(Sketchup::Face)
            stroke.entities.grep(Sketchup::Face).each(&:erase!)
            raise 'unexpected output Face / edge destruction' unless created.all?(&:valid?) && stroke.entities.grep(Sketchup::Face).empty?
          end
          assert_native_result!(created,fit) if native
          write_stroke_provenance!(stroke,created,r,segment_outputs:segment_outputs)
          stroke.set_attribute(dict,'source_page',r[:source_page] || @page)
          stroke.set_attribute(dict,'source_layer',r[:source_layer] || 'default')
          stroke.set_attribute(dict,'source_color_hex',r[:source_color_hex].to_s)
          stroke.set_attribute(dict,'source_subpath',r[:subpath])
          stroke.set_attribute(dict,'model_type',native ? fit[:model_type].to_s : 'sampled_pdf_path')
          stroke.set_attribute(dict,'bezier_flatness_bound_mm',r[:vector_flatness_bound_mm])
          stroke.set_attribute(dict,'manual_topology_displacement_mm',movement)
          stroke.set_attribute(dict,'manual_recertified',r[:manual_recertified]==true)
          stroke.set_attribute(dict,'topology_connection_certified',false)
          geometry_bound = if native
                             r[:fit_output_bound_mm] && flatness ?
                               r[:fit_output_bound_mm] + flatness + movement : nil
                           else
                             PrecisionStandard.sum_mm(flatness, movement, native_readback)
                           end
          raise 'post-edit geometry bound exceeds 0.10mm' if geometry_bound &&
            geometry_bound>VectorPaths::TOTAL_TOLERANCE_MM
          stroke.set_attribute(dict,'total_vector_output_bound_mm',geometry_bound) unless geometry_bound.nil?
          certificate = PrecisionCertificate.build(
            stage_bounds_mm: {discretization: flatness, topology: movement, fitting: native ? PrecisionStandard.fitting_bound_mm(fit) : 0.0, native: native_readback},
            calibration: @cal, points_mm: r.fetch(:points), geometry_bound_mm: geometry_bound,
            tolerance_mm: VectorPaths::TOTAL_TOLERANCE_MM, source_kind: :vector
          )
          stroke.set_attribute(dict,'precision_certificate_json',JSON.generate(certificate))
          stroke.set_attribute(dict,'geometry_only_gate_passed',certificate['geometry_gate_passed'])
          stroke.set_attribute(dict,'known_combined_gate_status',
            certificate['known_combined_gate_passed'].nil? ? 'UNKNOWN' :
              (certificate['known_combined_gate_passed'] ? 'PASS' : 'FAIL'))
          stroke.set_attribute(dict,'source_drawing_physical_accuracy_certified',false)
          generated+=created.size
        end
        if native_weld_plan
          shared,evidence=R83NativeTopology.write!(group.entities,native_weld_plan)
          generated+=evidence[:edge_count]
          group.set_attribute(dict,'native_selected_junction_verified',true)
          group.set_attribute(dict,'native_selected_junction_readback_json',JSON.generate(evidence))
          group.set_attribute(dict,'native_connected_stroke_indices_json',
                              JSON.generate(native_weld_plan[:connected_source_indices].map { |i| i+1 }))
          group.set_attribute(dict,'native_join_geometry_bound_mm',
             native_weld_plan[:connected_source_indices].map do |i|
               r=@records.fetch(i)
               r.fetch(:vector_flatness_bound_mm)+r.fetch(:manual_topology_displacement_mm,0.0)+
                 native_weld_plan.fetch(:maximum_numeric_shift_mm)+R83NativeTopology::POINT_EPS_MM
             end.max)
        end
        raise 'no geometry generated' if generated==0
        verify_root_after!(group)
        raise 'model context changed' unless valid_context?
        raise 'SketchUp operation commit rejected' unless @model.commit_operation
        committed=true
        UI.messagebox("已在独立群组中生成 #{@records.size} 条路径，共 #{generated} 条边。图纸实物精度尚未验证。")
      rescue StandardError => e
        @model.abort_operation if began && !committed
        UI.messagebox("导入中止，已回滚。 #{Chinese.error(e)}")
      ensure
        @model.select_tool(nil)
      end
      committed
    end
    private
    # Fail closed if an accepted native arc was downgraded to a plain Curve
    # after creation, e.g. by a host-side merge or Face cleanup.
    def write_stroke_provenance!(stroke,created,record,segment_outputs:nil)
      source_handles=Array(record[:source_entity_handles]).map(&:to_s).reject(&:empty?).uniq
      source_types=Array(record[:source_entity_types]).map(&:to_s).reject(&:empty?).uniq
      source_segment_indices=Array(record[:source_entity_segment_indices]).map { |value| Integer(value) }
      source_segments=Array(record[:source_entity_segments])
      output_edge_ids=created.filter_map { |edge| edge.persistent_id if edge.respond_to?(:persistent_id) }
                             .map { |value| Integer(value) }.uniq.sort
      raise 'DXF provenance requires persistent_id on every imported Edge' if
        !source_segments.empty? && output_edge_ids.length!=created.length
      children=segment_outputs || [{fit:record[:fit],edges:created}]
      edge_id_groups=children.map do |item|
        Array(item[:edges]).filter_map { |edge| edge.persistent_id if edge.respond_to?(:persistent_id) }
          .map { |value| Integer(value) }.uniq.sort
      end
      segment_map=VectorPaths.source_segment_output_map(
        record[:fit],edge_id_groups,fallback_refs:source_segments)
      if !source_segments.empty? && segment_map.length!=source_segments.length
        raise 'DXF source segment provenance is incomplete after native build'
      end
      handle_map=Hash.new { |hash,key| hash[key]=[] }
      segment_map.each do |item|
        handle_map[item[:source_entity_handle].to_s].concat(item[:output_edge_persistent_ids])
      end
      source_handles=(source_handles+handle_map.keys).uniq.sort
      source_handles.each { |handle| handle_map[handle]=output_edge_ids if handle_map[handle].empty? }
      handle_map.each_value(&:uniq!)
      source_sha=record[:source_document_sha256].to_s
      document_handle_map=source_handles.to_h do |handle|
        key=source_sha.empty? ? handle : "#{source_sha}:#{handle}"
        [key,handle_map[handle]]
      end
      dict='LinesToArcs3 VectorImport'
      stroke.set_attribute(dict,'source_path',record[:source_path])
      stroke.set_attribute(dict,'source_handle',record[:source_handle].to_s)
      stroke.set_attribute(dict,'source_document_sha256',record[:source_document_sha256].to_s) unless record[:source_document_sha256].to_s.empty?
      stroke.set_attribute(dict,'source_format',record[:source_format].to_s) unless record[:source_format].to_s.empty?
      stroke.set_attribute(dict,'source_entity_handles_json',JSON.generate(source_handles))
      stroke.set_attribute(dict,'source_entity_types_json',JSON.generate(source_types))
      stroke.set_attribute(dict,'source_entity_segment_indices_json',JSON.generate(source_segment_indices))
      stroke.set_attribute(dict,'source_entity_segments_json',JSON.generate(source_segments))
      stroke.set_attribute(dict,'output_edge_persistent_ids_json',JSON.generate(output_edge_ids))
      stroke.set_attribute(dict,'output_edge_count',created.length)
      stroke.set_attribute(dict,'source_handle_to_output_edge_persistent_ids_json',JSON.generate(handle_map))
      stroke.set_attribute(dict,'source_document_handle_to_output_edge_persistent_ids_json',JSON.generate(document_handle_map))
      stroke.set_attribute(dict,'source_handle_mapping_scope','source_stroke')
      stroke.set_attribute(dict,'source_entity_segment_to_output_edge_persistent_ids_json',JSON.generate(segment_map))
      scopes=segment_map.map { |item| item[:mapping_scope].to_s }.uniq.sort
      stroke.set_attribute(dict,'source_entity_segment_mapping_scope',scopes.join('+')) unless scopes.empty?
      edge_map=Hash.new { |hash,key| hash[key]=[] }
      segment_map.each do |item|
        Array(item[:output_edge_persistent_ids]).each do |id|
          edge_map[Integer(id)] << item
        end
      end
      created.each do |edge|
        provenance='LinesToArcs3 Provenance'
        edge.set_attribute(provenance,'schema','lta-r83-vector-provenance-v1')
        edge.set_attribute(provenance,'source_path',record[:source_path])
        edge.set_attribute(provenance,'source_document_sha256',record[:source_document_sha256].to_s) unless record[:source_document_sha256].to_s.empty?
        edge.set_attribute(provenance,'source_format',record[:source_format].to_s) unless record[:source_format].to_s.empty?
        edge.set_attribute(provenance,'source_entity_handles_json',JSON.generate(source_handles))
        edge.set_attribute(provenance,'source_entity_types_json',JSON.generate(source_types))
        edge.set_attribute(provenance,'source_entity_segment_indices_json',JSON.generate(source_segment_indices))
        edge_id=edge.persistent_id if edge.respond_to?(:persistent_id)
        rows=edge_id ? edge_map[Integer(edge_id)] : []
        edge_refs=rows.map do |item|
          {source_document_sha256:item[:source_document_sha256],
           source_entity_handle:item[:source_entity_handle],
           source_entity_type:item[:source_entity_type],
           source_entity_segment_index:item[:source_entity_segment_index],
           source_geometry:item[:source_geometry]}.reject { |_name,value| value.nil? }
        end
        edge.set_attribute(provenance,'source_entity_segments_json',JSON.generate(edge_refs))
        edge.set_attribute(provenance,'source_entity_segment_to_output_edge_persistent_ids_json',JSON.generate(rows))
        edge_doc_handles=rows.map do |item|
          key=item[:source_document_sha256].to_s.empty? ? item[:source_entity_handle].to_s : "#{item[:source_document_sha256]}:#{item[:source_entity_handle]}"
          [key,item[:output_edge_persistent_ids]]
        end.to_h
        edge.set_attribute(provenance,'source_document_handle_to_output_edge_persistent_ids_json',JSON.generate(edge_doc_handles))
        edge.set_attribute(provenance,'source_mapping_scope',rows.empty? ? 'source_stroke' : rows.map { |item| item[:mapping_scope] }.uniq.sort.join('+'))
      end
      {source_entity_handles:source_handles,output_edge_persistent_ids:output_edge_ids,
       source_entity_segment_mapping:segment_map}
    end

    def assert_native_result!(edges,fit)
      case fit[:model_type]
      when :arc,:closed_circle
        raise 'expected native ArcCurve, got zero Edges' if edges.empty?
        curve=edges.first.respond_to?(:curve) ? edges.first.curve : nil
        raise 'accepted PDF arc has no native ArcCurve' unless curve.is_a?(Sketchup::ArcCurve)
        raise 'not all returned edges belong to same native ArcCurve' unless edges.all? { |e| e.respond_to?(:curve) && e.curve.equal?(curve) }
      when :line
        raise 'PDF line failed to produce exactly one Edge' unless edges.size==1 && edges.first.is_a?(Sketchup::Edge)
      when :composite
        raise 'composite output contains invalid Edge' if edges.empty? || !edges.all?(&:valid?)
        segments=fit.fetch(:segments)
        expected_arcs=segments.count { |part| [:arc,:closed_circle].include?(part[:model_type]) }
        actual_arcs=edges.filter_map { |edge| edge.curve if edge.respond_to?(:curve) }.uniq
          .count { |curve| curve.is_a?(Sketchup::ArcCurve) }
        raise "composite ArcCurve count mismatch: expected #{expected_arcs}, got #{actual_arcs}" unless actual_arcs==expected_arcs
        segments.select { |part| part[:model_type]==:line }.each do |line|
          a=Geom::Point3d.new(*line.fetch(:start_point).map(&:mm))
          b=Geom::Point3d.new(*line.fetch(:end_point).map(&:mm))
          matches=edges.select do |edge|
            x=edge.start.position;y=edge.end.position
            (x.distance(a)<=PrecisionStandard::NATIVE_MATCH_MM.mm && y.distance(b)<=PrecisionStandard::NATIVE_MATCH_MM.mm) ||
              (x.distance(b)<=PrecisionStandard::NATIVE_MATCH_MM.mm && y.distance(a)<=PrecisionStandard::NATIVE_MATCH_MM.mm)
          end
          raise 'composite native line segment is missing or ambiguous' unless matches.length==1
        end
      else
        raise 'unexpected native curve classification'
      end
      true
    end
    def verify_fallback_edges!(edges,points)
      raise 'fallback lost PDF segment(s)' unless edges.is_a?(Array) && edges.size==points.size-1
      edges.each_with_index.map do |edge,i|
        a,b=edge.start.position,edge.end.position
        startp,endp=points[i],points[i+1]
        error = [[a.distance(startp), b.distance(endp)].max,
                 [a.distance(endp), b.distance(startp)].max].min
        raise "第 #{i+1} 段源折线回读偏差超限" unless error <= PrecisionStandard::NATIVE_MATCH_MM.mm
        error.to_mm.to_f
      end.max
    end
    def sample_for_display(arr,max)
      return arr if arr.length<=max
      last=arr.length-1
      (0...max).map { |i| arr[(i*last.to_f/(max-1)).round] }
    end
  end
end
