# frozen_string_literal: true
require_relative 'chinese'
# LTA-011 P1. Additive adapter, preserving the P0 PDF path and its APIs.
require 'sketchup.rb'
require 'json'
require 'digest'
require 'open3'
require 'tmpdir'
require_relative 'vector_pdf_command'
require_relative '../lib/lines_to_arcs3/topology_review_session'
require_relative '../lib/lines_to_arcs3/junction_decisions'
require_relative '../lib/lines_to_arcs3/r83_native_topology'
require_relative 'vector_diagnostics'

module LinesToArcs3
  module VectorImportP1Commands
    module_function
    EXT_ROOT = File.expand_path('..',__dir__)
    def extraction_script
      File.join(EXT_ROOT,'tools','vector_p1_extract.py')
    end
    def extract(source, pages: '1', layers: '', colors: '')
      raise ArgumentError, 'source file missing' unless File.file?(source)
      raise ArgumentError, 'P1 helper not installed' unless File.file?(extraction_script)
      raise ArgumentError, 'invalid vector source extension' unless %w[.pdf .svg .dxf].include?(File.extname(source).downcase)
      errors=[]
      Dir.mktmpdir('lta-vector-p1-') do |dir|
        output=File.join(dir,'source.paths.json')
        [['py','-3'],['python'],['python3']].each do |python|
          begin
            stdout,stderr,status=Open3.capture3(*python,extraction_script,source,output,'--pages',pages.to_s,'--layers',layers.to_s,'--colors',colors.to_s)
            unless status.success?
              errors << "#{python.join(' ')}: #{stderr.to_s.strip[0,300]}"
              next
            end
            data=JSON.parse(File.read(output,encoding:'UTF-8'))
            VectorPaths.validate_payload!(data)
            raise 'vector source was modified during extraction' unless Digest::SHA256.file(source).hexdigest == data['pdf_sha256']
            return data
          rescue Errno::ENOENT
            errors << "#{python.join(' ')} not installed"
          end
        end
        raise "P1 vector extraction failed (no partial import):\n#{errors.join("\n")}" 
      end
    end

    def prompt_calibration(data)
      mode_result=UI.inputbox(['比例标定方式'],['页面宽度（mm）'],
        ['页面宽度（mm）|两点标定（mm）|指定源单位（按 1∶1 换算）|仅源单位（未验证）'],
        '矢量比例标定')
      return nil unless mode_result
      case mode_result[0]
      when '页面宽度（mm）'
        suggested=data['suggested_page_width_mm']
        suggested = '' if suggested.nil? # DXF/SVG without physical units: user MUST supply scale
        values=UI.inputbox(['图纸或坐标范围宽度（mm）','比例参考值不确定度（mm，留空为未知）'],
          [suggested == '' ? '' : suggested.round(5),''],'矢量宽度标定')
        return nil unless values
        VectorPaths.calibration(data,mode: :page_width_mm,page_width_mm:values[0],uncertainty_mm:values[1])
      when '两点标定（mm）'
        values=UI.inputbox(['A 点 X（源单位）','A 点 Y（源单位）','B 点 X（源单位）','B 点 Y（源单位）',
          '已知距离（mm）','参考值不确定度（mm，留空为未知）'],
          [0,0,data['page_width_pt'],0,'',''],'矢量两点标定')
        return nil unless values
        VectorPaths.calibration(data,mode: :two_point_mm,point_a:[values[0],values[1]],point_b:[values[2],values[3]],
          reference_distance_mm:values[4],uncertainty_mm:values[5])
      when '指定源单位（按 1∶1 换算）'
        unit_result=UI.inputbox(
          ['一个源坐标单位等于','参考值不确定度（mm，留空为未知）'],
          ['请选择单位',''],
          ['请选择单位|毫米|厘米|米|英寸|英尺|PDF 点|CSS 像素',''],
          '指定源单位'
        )
        return nil unless unit_result
        unit={'毫米'=>'mm','厘米'=>'cm','米'=>'m','英寸'=>'inch','英尺'=>'foot',
              'PDF 点'=>'pdf_pt','CSS 像素'=>'css_px'}[unit_result[0].to_s]
        VectorPaths.calibration(data,mode: :source_unit_mm,source_unit:unit,
                                uncertainty_mm:unit_result[1])
      when '仅源单位（未验证）'
        VectorPaths.calibration(data,mode: :pdf_points_only)
      else
        raise 'unknown vector calibration choice'
      end
    end
    def preflight_records!(records)
      records.each do |r|
        next unless r[:fit][:accepted]
        begin
          available=VectorPaths::TOTAL_TOLERANCE_MM-r[:vector_flatness_bound_mm]
          raise 'no vector discretization error budget remains' unless available > 0
          bound=SketchUpBuilder.preflight_total_budget!(r[:fit],tolerance_mm:available)
          r[:fit_output_bound_mm]=bound if bound.is_a?(Numeric)
        rescue StandardError => e
          r[:fit]={accepted:false,reason: :output_error_budget_exceeded, detail:e.message}
        end
      end
      records
    end

    def import_vectors
      model=Sketchup.active_model
      raise 'no active SketchUp model' unless model && model.valid?
      raise 'return to model root before vector import' unless model.active_entities==model.entities && (model.active_path||[]).empty?
      source=UI.openpanel('选择矢量 PDF／SVG／DXF', '', '矢量文件|*.pdf;*.svg;*.dxf||')
      return false unless source && !source.empty?
      pages='1'
      if File.extname(source).downcase=='.pdf'
        answer=UI.inputbox(['PDF 页码（如 1,3-5，最多 20 页且尺寸相同）'],['1'],'批量导入 PDF')
        return false unless answer
        pages=answer[0].to_s.strip
      end
      filters=UI.inputbox(['图层名（逗号分隔，留空为全部）','线条颜色 #RRGGBB（逗号分隔，留空为全部）'],
        ['',''],'矢量导入筛选')
      return false unless filters
      VectorDiagnostics.reset!(source:source,pages:pages,filters:{layers:filters[0],colors:filters[1]})
      data=extract(source,pages:pages,layers:filters[0],colors:filters[1])
      VectorDiagnostics.mark('extracted', paths:data['strokes'].length)
      cal=prompt_calibration(data)
      return false unless cal
      records=preflight_records!(VectorPaths.fit_strokes(data,cal))
      VectorDiagnostics.extraction!(data,cal,records)
      snapshot=GeometryIntegrity.snapshot_context(model.entities,[])
      root_ids=model.entities.map { |e| GeometryIntegrity.identity(e) }.sort
      model.select_tool(VectorImportP1PreviewTool.new(model,model.entities,source,data['selected_pages'].join(','),data,cal,
                                                     records,snapshot,root_ids))
      true
    rescue StandardError => e
      VectorDiagnostics.mark('import_rejected', error_class:e.class.to_s, detail:e.message)
      UI.messagebox("矢量导入失败，模型未修改。\n#{Chinese.error(e)}")
      false
    end
  end

  class VectorImportP1PreviewTool < VectorPDFPreviewTool
    def initialize(*args)
      super
      @cursor=0
      @excluded={}
      @fallback={}
      @review=TopologyReviewSession.new(@records)
      @records=@review.records
      @topology=@review.issues
      @topology_session_records=@records
      @topology_session=TopologyReviewSession.capture(@topology_session_records,source: :vector_import)
      raise "topology review session blocked: #{@topology_session[:detail]}" unless [:reviewed,:reviewed_3d].include?(@topology_session[:status])
      @junctions=JunctionDecisions.new(@topology,stable_issues:@topology_session[:issues])
      @issue_cursor=1
      VectorDiagnostics.topology!(@topology)
      VectorDiagnostics.junctions!(@junctions.snapshot)
    end
    def reset_junction_review_after_geometry_change!
      prior=@junctions.all.any? { |issue| issue[:choice]!=:undecided }
      @topology_session_records=@records
      @topology_session=TopologyReviewSession.capture(@topology_session_records,source: :vector_import)
      raise "topology review refresh blocked: #{@topology_session[:detail]}" unless [:reviewed,:reviewed_3d].include?(@topology_session[:status])
      @junctions.reset!(@topology,stable_issues:@topology_session[:issues])
      @issue_cursor=1
      VectorDiagnostics.junctions!(@junctions.snapshot)
      if prior
        UI.messagebox('几何已变化，先前的连接决定已失效。请重新审核。')
      end
    end
    def activate
      refresh_status
      @model.active_view.invalidate
    end
    def refresh_status
      return if @records.empty?
      rec=@records[@cursor]
      state=@excluded[@cursor] ? '手动排除' : (@fallback[@cursor] ? '手动保留源折线' : rec[:fit][:accepted] ? Chinese.label(rec[:fit][:model_type]) : '源折线')
      counts=@topology[:counts]
      topostatus=counts.empty? ? '未发现连接问题' : Chinese.counts(counts)
      if @junctions.count>0
        issue=@junctions.issue_at(@issue_cursor)
        issue_label="问题 #{@issue_cursor}/#{@junctions.count}：#{Chinese.label(issue[:type])} · #{Chinese.label(issue[:choice])} · #{issue[:issue_id]}"
      else
        issue_label='无待处理连接问题'
      end
      Sketchup.status_text="矢量预览 · #{@records.length} 条 · 第 #{@cursor+1} 条 #{state} · #{topostatus} · #{issue_label} · N/P 切换问题，K 保留，C 请求连接，B 撤销决定，J 对齐，U 撤销对齐，T 检查，L 日志，Enter 确认"
    end
    def draw(view)
      view.line_width=2
      @draw.each_with_index do |pts,i|
        view.drawing_color=if @excluded[i]
          Sketchup::Color.new(125,125,125)
        elsif i==@cursor
          Sketchup::Color.new(210,65,160)
        elsif @fallback[i] || !@records[i][:fit][:accepted]
          Sketchup::Color.new(215,135,45)
        else
          Sketchup::Color.new(30,115,215)
        end
        view.draw(GL_LINE_STRIP,pts) if pts.size>=2
      end
      if @junctions.count>0
        current=@junctions.issue_at(@issue_cursor)
        issue=Array(@topology_session[:issues]).find { |item| item[:issue_id].to_s==current[:issue_id].to_s }
        if issue && issue[:point_mm].is_a?(Array) && issue[:point_mm].length==3 &&
            issue[:point_mm].all? { |value| value.is_a?(Numeric) && value.finite? }
          color=current[:choice]==:keep_separate ? Sketchup::Color.new(90,150,190) :
            current[:choice]==:connect ? Sketchup::Color.new(30,190,100) : Sketchup::Color.new(235,45,45)
          marker=Geom::Point3d.new(issue[:point_mm][0].mm,issue[:point_mm][1].mm,issue[:point_mm][2].mm)
          view.draw_points([marker],14,4,color)
        end
      end
    end
    def onKeyDown(key,repeat,flags,view)
      case key
      when 76,108 # L: export diagnostics without touching model
        return VectorDiagnostics.export_dialog
      when 74,106 # J: explicit endpoint-to-endpoint alignment, never auto weld
        values=UI.inputbox(
          ['待移动笔画编号（从 1 开始）','待移动端点','目标笔画编号（从 1 开始）','目标端点'],
          [@cursor+1,'终点',@cursor+1==@records.length ? 1 : @cursor+2,'起点'],
          ['', '起点|终点', '', '起点|终点'],
          '手动对齐端点（移动上限 0.10 mm，笔画保持独立群组）'
        )
        return false unless values
        begin
          src=Integer(values[0])-1;dst=Integer(values[2])-1
          raise 'cannot snap an excluded path' if @excluded[src] || @excluded[dst]
          sides = { '起点' => 'start', '终点' => 'end' }
          edit=@review.snap!(from_stroke:src,from_side:sides.fetch(values[1]),to_stroke:dst,to_side:sides.fetch(values[3]))
        @records=@review.records
        @topology=@review.issues
        reset_junction_review_after_geometry_change!
        @draw=@records.map do |r|
          sample_for_display(r[:points],DISPLAY_POINTS_PER_STROKE).map do |p|
            Geom::Point3d.new(p[0].mm,p[1].mm,p[2].mm)
          end
        end
        VectorDiagnostics.extraction!(@data,@cal,@records)
        VectorDiagnostics.topology!(@topology,edits:@review.edits_for_export)
          VectorDiagnostics.mark('manual_endpoint_snap',stroke:edit[:stroke_from],movement_mm:edit[:movement_mm])
        rescue StandardError => e
          VectorDiagnostics.mark('manual_endpoint_snap_rejected',reason:e.class.to_s,detail:e.message)
          UI.messagebox("端点修正未通过检查，SketchUp 几何未修改。 #{Chinese.error(e)}")
          return false
        end
      when 85,117 # U: restore prior preview snapshot, never mutate SketchUp model
        if @review.undo!
          @records=@review.records
          @topology=@review.issues
          reset_junction_review_after_geometry_change!
          @draw=@records.map do |r|
            sample_for_display(r[:points],DISPLAY_POINTS_PER_STROKE).map do |p|
              Geom::Point3d.new(p[0].mm,p[1].mm,p[2].mm)
            end
          end
          VectorDiagnostics.extraction!(@data,@cal,@records)
          VectorDiagnostics.topology!(@topology,edits:@review.edits_for_export)
          VectorDiagnostics.mark('manual_topology_undo',remaining_edits:@review.edits.size)
        end
      when 84,116 # T: inspect categorized and per-issue decisions
        details=@junctions.all.first(24).map do |i|
          spatial=Array(@topology_session[:issues]).find { |item| item[:issue_id].to_s==i[:issue_id].to_s }
          point=spatial && spatial[:point_mm].is_a?(Array) ? "，位置 #{spatial[:point_mm].map { |v| format('%.3f',v) }.join(',')} mm" : ''
          related=Array(spatial && spatial[:related_segment_pairs])
          segment_note=related.length>1 ? "，关联线段组合 #{related.length} 组" : ''
          "#{i[:id]} [#{i[:issue_id] || '无稳定 ID'}] #{Chinese.label(i[:type])}，笔画 #{i[:stroke_a]+1}/#{i[:stroke_b]+1}，线段 #{i[:segment_a]}/#{i[:segment_b]}#{segment_note}#{point}：#{Chinese.label(i[:choice])}"
        end
        action_note=@topology_session[:status]==:reviewed_3d ?
          '三维空间拓扑只允许保持分离，不提供连接操作。' :
          '请求连接后，提交时会检查是否形成共享的 SketchUp 原生顶点。'
        UI.messagebox("连接审核，共 #{@junctions.count} 个问题：#{Chinese.counts(@topology[:counts])}。\n" \
                      "#{details.join("\n")}\n#{action_note}")
      when 78,110 # N: next intersection
        @issue_cursor=@issue_cursor>=@junctions.count ? 1 : @issue_cursor+1 if @junctions.count>0
      when 80,112 # P: previous intersection
        @issue_cursor=@issue_cursor<=1 ? @junctions.count : @issue_cursor-1 if @junctions.count>0
      when 75,107,67,99 # K: explicitly separate / C: request connect
        begin
          choice=(key==75 || key==107) ? :keep_separate : :connect
          if choice==:connect && @topology_session[:status]==:reviewed_3d
            UI.messagebox('三维空间拓扑仅支持人工确认保持分离，不允许请求连接。')
            return false
          end
          @junctions.choose!(@issue_cursor,choice)
          VectorDiagnostics.junctions!(@junctions.snapshot)
          VectorDiagnostics.mark('junction_decision',issue:@issue_cursor,choice:choice)
        rescue StandardError => e
          UI.messagebox("连接决定未通过检查。 #{Chinese.error(e)}")
          return false
        end
      when 66,98 # B: undo last junction decision
        if @junctions.undo!
          VectorDiagnostics.junctions!(@junctions.snapshot)
          VectorDiagnostics.mark('junction_decision_undo')
        end
      when 9 # Tab
        @cursor=(@cursor+1)%@records.length
      when 70,102 # F
        @fallback[@cursor]=!@fallback[@cursor]
        @excluded.delete(@cursor)
      when 88,120 # X
        @excluded[@cursor]=!@excluded[@cursor]
      when 82,114 # R
        @excluded.delete(@cursor);@fallback.delete(@cursor)
      else
        return super
      end
      VectorDiagnostics.decision!(@cursor, @excluded[@cursor] ? :excluded : @fallback[@cursor] ? :fallback : :auto)
      refresh_status
      view.invalidate if view.respond_to?(:invalidate)
      true
    end
    def confirm_warning
      retained=@records.length
      raise 'all paths excluded; refuse empty output' if retained<=0
      actual_arcs=@records.sum do |r|
        fit=r[:fit]
        next 0 unless fit[:accepted]
        fit[:model_type]==:composite ? fit[:segments].count { |part| [:arc,:closed_circle].include?(part[:model_type]) } : ([:arc,:closed_circle].include?(fit[:model_type]) ? 1 : 0)
      end
      omitted=Array(@data['manual_exclusions']).map { |entry| entry[:index] || entry['index'] }
      pages=Array(@data['selected_pages']).join(',')
      topology_mode_note=@topology_session[:status]==:reviewed_3d ?
        '三维空间拓扑仅作只读分类，连接请求禁用，必须保持分离。' :
        '平面连接须逐项审核并通过全局图检查，歧义点保持分离。'
      answer="导入 #{@data['source_format'].to_s.upcase} 矢量文件，页码：#{pages}。" \
        "#{retained}/#{@original_stroke_count || @records.length} 条描边路径已选中。 " \
        "#{actual_arcs} 条原生圆弧候选。\n" \
        "手动排除（保留源文件）：#{omitted.empty? ? '无' : omitted.join(',')}。 " \
        "手动保留源折线：#{@forced_fallback_count || 0} 条。\n" \
        "按筛选条件跳过 #{@data['excluded_by_filter_count'] || 0} 条源路径。 " \
        "已忽略的 DXF 非曲线对象： #{@data['ignored_non_curve_entities'] || {}}. " \
        "连接检查：#{Chinese.counts(@topology[:counts])}。 " \
        "#{TopologyReviewSession.summary(@topology_session)}\n" \
        "已人工审核 #{@data['junction_reviewed_count'] || 0} 个问题。 " \
        "#{topology_mode_note}\n" \
        "手动对齐 #{@review.edits.size} 处，提交时会重新核算误差预算。\n" \
        "图纸实物精度尚未验证。\n" \
        "确认创建独立的导入群组？"
      UI.messagebox(answer,MB_YESNO)==IDYES
    end
    def cancel
      VectorDiagnostics.mark('cancelled')
      super
    end
    def commit
      return false if @done
      # Apply explicit per-path choices to a private candidate list, before any transaction.
      old_records=@records
      old_draw=@draw
      selected=old_records.each_with_index.reject { |_,i| @excluded[i] }
      if selected.empty?
        UI.messagebox('未选择矢量路径，模型未修改。')
        return false
      end
      @review.edits.each do |edit|
        src=edit[:stroke_from]-1;dst=edit[:stroke_to]-1
        raise 'manually aligned source or target is excluded; undo correction or restore both paths' if
          @excluded[src] || @excluded[dst]
      end
      included=@junctions.validate!(
        excluded_indices:@excluded.select { |_i, value| value }.keys,
        allow_native_connections:true
      )
      @data['junction_decisions']=@junctions.snapshot
      @data['junction_reviewed_count']=included.count { |item| item[:choice]!=:undecided }
      @original_stroke_count=old_records.length
      @forced_fallback_count=selected.count { |_,index| @fallback[index] }
      # Audit the *selected* geometry, not omitted paths. Refuse an
      # unreviewable selection rather than silently discarding intersections.
      topology_selected=TopologyReviewSession.analysis(selected.map(&:first))
      @topology=topology_selected
      @data['manual_topology_edits']=@review.edits_for_export
      requests=@junctions.connect_requests
      keep_separate_ids=included.select { |item| item[:choice]==:keep_separate }
        .map { |item| item[:issue_id].to_s }
      @topology_session=TopologyReviewSession.keep_separate(
        @topology_session,keep_separate_ids,actor:'SketchUp user')
      @data['topology_review']={
        segment_count:topology_selected[:segment_count],
        counts:topology_selected[:counts],
        separate_groups_not_welded:true,
        native_requested_junctions:requests.length,
        selected_native_connection_limited_to_one_approved_linear_pair:false,
        native_connection_plan_mode:requests.length>1 ? 'batch_graph' : (requests.empty? ? 'none' : 'single_junction'),
        manual_recertified: @review.edits.all? { |edit| edit[:physical_connection_certified] == false },
        human_acknowledgement_required:topology_selected[:requires_explicit_review]
      }
      VectorDiagnostics.topology!(topology_selected,edits:@review.edits_for_export)
      @records=selected.map do |record,index|
        if @fallback[index]
          copy=record.dup
          copy[:fit]={accepted:false,reason: :user_forced_fallback}
          # Analytic DXF arcs use zero source-discretization error only while
          # the native ArcCurve is retained. If the user explicitly falls back
          # to sampled Edges, charge the preview chord bound to the 0.10 mm gate.
          copy[:vector_flatness_bound_mm]=record[:preview_sampling_bound_mm] if
            record[:fit] && [:dxf_analytic_circle_exact,:dxf_analytic_composite_exact].include?(record[:fit][:algorithm])
          copy
        else
          record
        end
      end
      @draw=selected.map { |_,index|old_draw[index] }
      # Rebase the shared session onto the exact retained stroke list. Stable
      # issue IDs are source-derived, so decisions survive exclusion of unrelated paths.
      @topology_session_records=@records
      @topology_session=TopologyReviewSession.capture(@topology_session_records,source: :vector_import)
      raise "selected topology review blocked: #{@topology_session[:detail]}" unless [:reviewed,:reviewed_3d].include?(@topology_session[:status])
      if requests.any?
        selected_original_indices=selected.map(&:last)
        indices=selected_original_indices.each_with_index.to_h
        selected_issues=@junctions.all.filter_map do |item|
          next if indices[item[:stroke_a]].nil? || indices[item[:stroke_b]].nil?
          item.merge(stroke_a:indices[item[:stroke_a]],
                     stroke_b:indices[item[:stroke_b]])
        end
        selected_requests=requests.map do |item|
          pair=[indices[item[:stroke_a]],indices[item[:stroke_b]]]
          raise 'R8.3 connect selection references excluded stroke' if pair.any?(&:nil?)
          item.merge(stroke_a:pair[0],stroke_b:pair[1],
                     id:item.fetch(:issue_id).to_s)
        end
        approved_ids=selected_requests.map { |item| item.fetch(:issue_id).to_s }
        @topology_session=TopologyReviewSession.approve(
          @topology_session,approved_ids,actor:'SketchUp user')
        if selected_requests.length==1
          @data['native_weld_plan']=R83NativeTopology.prepare_reviewed(
            @records,@topology_session,approved_ids.first)
          @data['native_requested_junction_id']=approved_ids.first
        else
          @data['native_weld_plan']=R83NativeTopology.prepare_batch_reviewed(
            @records,@topology_session,approved_ids)
          @data['native_requested_junction_ids_json']=JSON.generate(approved_ids)
        end
      else
        @data.delete('native_weld_plan')
        @data.delete('native_requested_junction_id')
      end
      # For audit, exclusions are explicit and always preserved as metadata.
      @data['manual_exclusions']=@excluded.keys.sort.map { |i| {index:i+1,path:old_records[i][:source_path],page:old_records[i][:source_page]} }
      result=super
      VectorDiagnostics.mark(result ? 'committed' : 'not_committed', strokes:@records.size)
      result
    rescue StandardError => e
      VectorDiagnostics.mark('commit_rejected', error_class:e.class.to_s, detail:e.message)
      @records=old_records if old_records
      @draw=old_draw if old_draw
      UI.messagebox("无法应用矢量导入预览。 #{Chinese.error(e)}")
      false
    end
  end
end
