# frozen_string_literal: true
require_relative '../lib/lines_to_arcs3/precision_standard'
require 'sketchup.rb'
require 'json'
require_relative '../lib/lines_to_arcs3/hybrid_engine'
require_relative '../lib/lines_to_arcs3/curve_sampler'
require_relative '../lib/lines_to_arcs3/failure_reducer'
require_relative 'sketchup_collector'
require_relative 'sketchup_builder'
require_relative 'chinese'
require_relative '../lib/lines_to_arcs3/topology_review_session'

module LinesToArcs3
  class PreviewTool
    MAX_PREVIEW_POINTS = 2_400
    MAX_HOTSPOTS = 64

    def initialize(model, candidates, skipped, tolerance_mm, initial_selection: nil)
      @model, @candidates, @skipped, @tolerance_mm = model, candidates, skipped, tolerance_mm
      @copy_only = candidates.any? { |candidate| candidate[:copy_only] }
      @finished = false
      @focusable_chains = (candidates + skipped).select do |record|
        points = record[:points]
        next true if Array(record[:source_edges]).any?
        points.is_a?(Array) && points.length >= 2 && points.all? do |coords|
          coords.is_a?(Array) && coords.length == 3 && coords.all? { |value| value.is_a?(Numeric) && value.finite? }
        end
      end.sort_by { |record| record.fetch(:preview_chain_index, 0) }
      @focused_chain_index = -1
      @active_path = (model.active_path || []).dup
      @selection_entities = (initial_selection || candidates.flat_map { |c| c[:source_edges] }).uniq
      @group_recovery = @selection_entities.any? { |entity| entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance) }
      @topology_session_records = candidates.map do |candidate|
        candidate.merge(source_edges:candidate[:source_edges])
      end
      @topology_session = TopologyReviewSession.capture(@topology_session_records,
        source:@group_recovery ? :imported_group_recovery : :selected_edge_recovery)
      unless candidates.empty? || (@topology_session[:complete] && [:reviewed,:reviewed_3d].include?(@topology_session[:status]))
        raise "topology review blocked: #{@topology_session[:detail] || @topology_session[:status]}"
      end
      @topology_decisions={}
      @topology_decision_history=[]
      @topology_issue_cursor=1
      @selected_edge_ids = @selection_entities.map { |entity| GeometryIntegrity.identity(entity) }.sort
      grouped = candidates.group_by { |c| c[:entities] }
      @integrity_snapshots = grouped.to_h do |entities, records|
        source = records.flat_map { |r| r[:source_edges] }.uniq
        [entities, GeometryIntegrity.snapshot_context(entities, source)]
      end
      # Previews are visual aids, not the geometry certification itself.
      # Cache their certified-sampler output so screen repaints, getExtents,
      # and SketchUp's mouse events do not repeatedly refit/sample B-Splines.
      @preview_visuals = nil
      @rejection_hotspots = nil
    end

    def mode_label
      return '非破坏性曲线副本' if @copy_only
      if @group_recovery
        @tolerance_mm > PrecisionStandard::LIMIT_MM ? '已导入群组近似恢复' : '已导入群组曲线恢复'
      else
        @tolerance_mm > PrecisionStandard::LIMIT_MM ? '近似转换（超出 0.10 mm 标准上限）' : '标准转换'
      end
    end

    def activate
      prepare_preview_visuals
      refresh_topology_status
      @model.active_view.invalidate
    end

    def refresh_topology_status
      issues=Array(@topology_session[:issues])
      if issues.empty?
        if @candidates.empty?
          reasons = @skipped.group_by { |entry| entry[:reason] }
            .map { |reason, entries| "#{Chinese.label(reason)}：#{entries.length}" }.join('，')
          review_note = "没有可审查的拟合候选。#{reasons.empty? ? '' : "跳过原因：#{reasons}"}"
        else
          review_note=TopologyReviewSession.summary(@topology_session)
        end
      else
        item=issues.fetch([@topology_issue_cursor-1,issues.length-1].min)
        choice=@topology_decisions.fetch(item[:issue_id].to_s,'未审核')
        location=item[:point_mm].is_a?(Array) ? " · #{item[:point_mm].map { |v| format('%.3f',v) }.join(',')} mm" : ''
        review_note="拓扑问题 #{@topology_issue_cursor}/#{issues.length} · #{Chinese.label(item[:type].to_sym)} · #{item[:issue_id]} · #{choice}#{location}"
      end
      focus_note = @focused_chain_label ? " · #{@focused_chain_label}" : ''
      if @tolerance_panel
        context = {chain: @focused_chain_label, topology: review_note}
        @tolerance_panel[:dialog].execute_script("showContext(#{JSON.generate(context)})")
      end
      Sketchup.status_text="#{mode_label} · 可转换 #{@candidates.length} 条，跳过 #{@skipped.length} 条。#{review_note} · #{@tolerance_mm} mm#{focus_note} · Tab 下一条，S 容差滑杆，E 调整偏差，R 推荐偏差，D 查看拟合，N/P 切换问题，T 查看拓扑，K 保持分离，B 撤销决定，Enter/单击确认，Esc 取消。"
    end

    def inspect_topology_issues
      issues=Array(@topology_session[:issues])
      if issues.empty?
        reasons = @skipped.first(24).map do |entry|
          detail = entry[:diagnostic_detail] || entry[:detail]
          "边链 #{entry.fetch(:preview_chain_index, '?')}：#{Chinese.label(entry[:reason])} · #{detail}"
        end
        return UI.messagebox([TopologyReviewSession.summary(@topology_session),
          '当前没有可审查的拟合候选。', *reasons].compact.join("\n"))
      end
      details=issues.first(24).map do |item|
        choice=@topology_decisions.fetch(item[:issue_id].to_s,'未审核')
        point=item[:point_mm] ? "，位置 #{item[:point_mm].map { |v| format('%.3f',v) }.join(',')}" : ''
        related=Array(item[:related_segment_pairs])
        segment_note=related.length>1 ? " · 关联线段组合 #{related.length} 组" : ''
        "#{item[:issue_id]} · #{Chinese.label(item[:type].to_sym)} · 笔画 #{item[:stroke_a]+1}/#{item[:stroke_b]+1} · 线段 #{item[:segment_a]}/#{item[:segment_b]}#{segment_note}#{point} · #{choice}"
      end
      UI.messagebox("#{TopologyReviewSession.summary(@topology_session)}\n#{details.join("\n")}#{issues.length>24 ? "\n其余 #{issues.length-24} 项使用 N/P 逐项查看。" : ''}")
    end

    def keep_current_topology_issue_separate
      issues=Array(@topology_session[:issues])
      return false if issues.empty?
      item=issues.fetch(@topology_issue_cursor-1)
      id=item[:issue_id].to_s
      @topology_decision_history << @topology_decisions.dup
      @topology_decisions[id]='keep_separate'
      sync_topology_session_decisions!
      VectorDiagnostics.mark('topology_issue_decision',issue_id:id,decision:'keep_separate') if defined?(VectorDiagnostics)
      true
    end

    def sync_topology_session_decisions!
      source=@topology_session[:source] || :selected_edge_recovery
      @topology_session=TopologyReviewSession.capture(@topology_session_records,source:source)
      rows=@topology_decisions.map do |issue_id,decision|
        {issue_id:issue_id,choice:decision}
      end
      @topology_session=TopologyReviewSession.apply_decisions(
        @topology_session,rows,actor:'SketchUp user')
    end

    def undo_topology_issue_decision
      return false if @topology_decision_history.empty?
      @topology_decisions=@topology_decision_history.pop
      sync_topology_session_decisions!
      VectorDiagnostics.mark('topology_issue_decision_undo') if defined?(VectorDiagnostics)
      true
    end

    def unresolved_topology_issues
      Array(@topology_session[:issues]).reject do |item|
        @topology_decisions[item[:issue_id].to_s]=='keep_separate'
      end
    end

    def focus_next_chain(view)
      return if @focusable_chains.empty?
      @focused_chain_index = (@focused_chain_index + 1) % @focusable_chains.length
      record = @focusable_chains.fetch(@focused_chain_index)
      samples = record[:points]
      @focused_chain_mode = samples && samples.length >= 2 ? GL_LINE_STRIP : GL_LINES
      @focused_chain_points = if @focused_chain_mode == GL_LINE_STRIP
        samples.map { |coords| point(coords) }
      else
        transform = record[:transform] || Geom::Transformation.new
        record.fetch(:source_edges).select(&:valid?).flat_map do |edge|
          [edge.start.position.transform(transform), edge.end.position.transform(transform)]
        end
      end
      return if @focused_chain_points.empty?
      bounds = Geom::BoundingBox.new
      @focused_chain_points.each { |coords| bounds.add(coords) }
      camera = view.camera
      offset = bounds.center - camera.target
      forward = camera.direction
      depth = offset.dot(forward)
      pan = Geom::Vector3d.new(offset.x - depth * forward.x,
                               offset.y - depth * forward.y,
                               offset.z - depth * forward.z)
      camera.set(camera.eye + pan, camera.target + pan, camera.up)
      view.camera = camera

      candidate_index = @candidates.index(record)
      status = if candidate_index
        deferred = TopologyReviewSession.deferred_recovery_indices(
          @topology_session_records, unresolved_topology_issues, tolerance_mm: @tolerance_mm)
        deferred.include?(candidate_index) ? '等待拓扑审核' : '拟合通过'
      else
        "跳过：#{Chinese.label(record[:reason])}"
      end
      number = record.fetch(:preview_chain_index, @focused_chain_index + 1)
      @focused_chain_label = "边链 #{number}（#{@focused_chain_index + 1}/#{@focusable_chains.length}）#{status}"
    end

    def draw(view)
      prepare_preview_visuals
      view.line_width = 2
      view.drawing_color = @tolerance_mm > PrecisionStandard::LIMIT_MM ? Sketchup::Color.new(232, 146, 32) : Sketchup::Color.new(18, 192, 90)
      @preview_visuals.each do |points|
        view.draw(GL_LINE_STRIP, points) if points.length >= 2
      end
      if @focused_chain_points
        view.line_width = 5
        view.drawing_color = Sketchup::Color.new(45, 155, 255)
        view.draw(@focused_chain_mode, @focused_chain_points) if @focused_chain_points.length >= 2
      end
      # This is a read-only diagnostic overlay; no model entities are added.
      unless @rejection_hotspots.empty?
        view.draw_points(@rejection_hotspots, 11, 4, Sketchup::Color.new(230, 52, 52))
      end
      issue=Array(@topology_session[:issues])[@topology_issue_cursor-1]
      if issue && issue[:point_mm].is_a?(Array) && issue[:point_mm].length==3 &&
          issue[:point_mm].all? { |value| value.is_a?(Numeric) && value.finite? }
        decision=@topology_decisions[issue[:issue_id].to_s]
        color=decision=='keep_separate' ? Sketchup::Color.new(90,150,190) : Sketchup::Color.new(235,45,45)
        view.draw_points([point(issue[:point_mm])],14,4,color)
      end
    end

    def getExtents
      prepare_preview_visuals
      box = Geom::BoundingBox.new
      @preview_visuals.each { |points| points.each { |p| box.add(p) } }
      @rejection_hotspots.each { |p| box.add(p) }
      @focused_chain_points&.each { |p| box.add(p) }
      issue=Array(@topology_session[:issues])[@topology_issue_cursor-1]
      if issue && issue[:point_mm].is_a?(Array) && issue[:point_mm].length==3 &&
          issue[:point_mm].all? { |value| value.is_a?(Numeric) && value.finite? }
        box.add(point(issue[:point_mm]))
      end
      box
    end

    def prepare_preview_visuals
      return if @preview_visuals
      @preview_visuals = @candidates.filter_map do |item|
        raw = preview_points(item[:fit])
        next if !raw.is_a?(Array) || raw.length < 2
        next unless raw.all? { |v| v.is_a?(Array) && v.length == 3 && v.all? { |n| n.is_a?(Numeric) && n.finite? } }
        # Visual simplification must never alter the precision of output geometry.
        if raw.length > MAX_PREVIEW_POINTS
          last = raw.length - 1
          raw = (0...MAX_PREVIEW_POINTS).map { |i| raw[(last * i / (MAX_PREVIEW_POINTS - 1.0)).round] }
        end
        raw.map { |v| point(v) }
      end
      diagnostic_coords = (@skipped + @candidates.select { |entry| entry[:copy_only] })
        .flat_map do |entry|
          coords = Array(entry[:diagnostic_points]).select do |value|
            value.is_a?(Array) && value.length == 3 && value.all? { |n| n.is_a?(Numeric) && n.finite? }
          end
          index = entry[:diagnostic_index]
          samples = entry[:points]
          if index.is_a?(Integer) && samples.is_a?(Array) && index.between?(0, samples.length - 1)
            coords << samples[index]
          end
          coords
        end
      @rejection_hotspots = diagnostic_coords.uniq.first(MAX_HOTSPOTS).map { |coords| point(coords) }
      true
    end

    def inspect_fits
      deferred = TopologyReviewSession.deferred_recovery_indices(
        @topology_session_records, unresolved_topology_issues, tolerance_mm: @tolerance_mm)
      details = @candidates.each_with_index.map do |candidate, index|
        status = deferred.include?(index) ? '拟合通过，等待拓扑审核' : '拟合通过'
        status += ' · 非破坏性副本' if candidate[:copy_only]
        detail = candidate[:diagnostic_detail]
        format('边链 %d：%s，误差上界 %.6f mm%s', candidate.fetch(:preview_chain_index),
               status, candidate.fetch(:preview_error_bound_mm), detail && !detail.empty? ? " · #{detail}" : '')
      end
      details.concat(@skipped.map do |entry|
        reason = Chinese.label(entry[:reason])
        detail = entry[:detail] || entry[:diagnostic_detail]
        "边链 #{entry.fetch(:preview_chain_index)}：跳过 · #{[reason, detail].compact.join(' · ')}"
      end)
      bounds = @candidates.map { |candidate| candidate.fetch(:preview_error_bound_mm) }
      average = bounds.empty? ? '无通过边链' : format('已通过边链的误差上界均值：%.6f mm', bounds.sum / bounds.length)
      UI.messagebox("最大允许偏差：#{@tolerance_mm} mm\n#{average}\n#{details.join("\n")}")
    end

    def show_tolerance_panel
      return @tolerance_panel[:dialog].bring_to_front if @tolerance_panel
      dialog = UI::HtmlDialog.new(dialog_title: '线转弧 · 转换预览', width: 455, height: 420,
                                  style: UI::HtmlDialog::STYLE_DIALOG)
      panel = {dialog: dialog, owner: self, pending: false}
      @tolerance_panel = panel
      dialog.add_action_callback('ready') do
        panel[:owner].update_tolerance_panel
        panel[:owner].refresh_topology_status
      end
      dialog.add_action_callback('action') do |_context, key|
        owner = panel[:owner]
        owner.onKeyDown(key, 1, 0, @model.active_view) if [9, 13, 27, 66, 68, 75, 78, 80, 82, 84].include?(key)
      end
      dialog.add_action_callback('pending') do |_context, revision|
        panel[:pending] = revision
        panel[:revision] = revision
      end
      dialog.add_action_callback('preview') do |_context, input, revision|
        panel[:owner].apply_panel_tolerance(input, panel, revision)
      end
      dialog.set_on_closed do
        panel[:pending] = false
        panel[:owner].detach_tolerance_panel(panel)
      end
      dialog.set_file(File.join(__dir__, 'tolerance_preview.html'))
      dialog.show
    end

    def detach_tolerance_panel(panel)
      @tolerance_panel = nil if @tolerance_panel.equal?(panel)
    end

    def deactivate(_view)
      panel = @tolerance_panel
      panel[:dialog].close if panel && panel[:owner].equal?(self)
    end

    def update_tolerance_panel(error = nil, revision = nil)
      return unless @tolerance_panel
      data = {tolerance: @tolerance_mm, passed: @candidates.length, skipped: @skipped.length,
              error: error, revision: revision || @tolerance_panel[:revision]}
      @tolerance_panel[:dialog].execute_script("showPreview(#{JSON.generate(data)})")
    end

    def apply_panel_tolerance(input, panel, revision)
      return if @finished || !@tolerance_panel.equal?(panel) || panel[:pending] != revision
      tolerance = Float(input, exception: false)
      raise ArgumentError, '请输入大于零的有限偏差。' unless tolerance&.finite? && tolerance.positive?
      if tolerance != @tolerance_mm
        raise '模型、编辑环境或选择已变化，请重新启动预览。' unless preview_context_current?
        collected = SketchUpCollector.collect_selection(@selection_entities, model: @model)
        candidates, skipped = Commands.fit_preview_candidates(@model, collected, tolerance)
        tool = PreviewTool.new(@model, candidates, skipped, tolerance, initial_selection: @selection_entities)
        install_preview(tool)
      end
      panel[:owner].update_tolerance_panel(nil, revision)
    rescue StandardError => e
      panel[:owner].update_tolerance_panel(Chinese.error(e), revision)
    ensure
      panel[:pending] = false if panel[:pending] == revision
    end

    def install_preview(tool)
      panel = @tolerance_panel
      tool.attach_tolerance_panel(panel) if panel
      @model.select_tool(tool)
      panel ? tool.update_tolerance_panel : tool.show_tolerance_panel
    rescue StandardError
      panel[:owner] = self if panel
      raise
    end

    def attach_tolerance_panel(panel)
      @tolerance_panel = panel
      panel[:owner] = self
    end

    def preview_context_current?
      Sketchup.active_model.equal?(@model) && (@model.active_path || []) == @active_path &&
        @model.selection.to_a.map { |entity| GeometryIntegrity.identity(entity) }.sort == @selected_edge_ids
    end

    def repreview_with_tolerance(recommend: false)
      return if @finished || (@tolerance_panel && @tolerance_panel[:pending])
      label = recommend ? '推荐搜索的最大几何偏差（mm）' : '最大允许几何偏差（mm）'
      tolerance = Commands.prompt_preview_tolerance(@tolerance_mm, label: label)
      return unless tolerance && (recommend || tolerance != @tolerance_mm)
      unless preview_context_current?
        UI.messagebox('模型、编辑环境或选择已变化，请重新启动预览。')
        return
      end
      if recommend
        collected = SketchUpCollector.collect_selection(@selection_entities, model: @model)
        return Commands.recommend_preview(@model, @selection_entities, collected, @tolerance_mm, tolerance) do |tool|
          install_preview(tool)
        end
      end
      command = @group_recovery ? :preview_imported_groups : :preview_selection
      Commands.public_send(command, tolerance_mm: tolerance)
    rescue StandardError => e
      UI.messagebox("重新预览失败。 #{Chinese.error(e)}")
      false
    end

    def onLButtonDown(_flags, _x, _y, _view)
      commit
    end

    def onKeyDown(key, _repeat, _flags, view)
      return false if @finished
      case key
      when 9 # Tab
        focus_next_chain(view)
      when 83,115 # S: open the tolerance slider
        show_tolerance_panel
      when 69,101 # E: refit with a different tolerance
        return true if repreview_with_tolerance
      when 82,114 # R: recommend a tolerance within a user-provided ceiling
        return true if repreview_with_tolerance(recommend: true)
      when 68,100 # D: show fit results
        inspect_fits
      when 78,110 # N: next topology issue
        count=Array(@topology_session[:issues]).length
        @topology_issue_cursor=@topology_issue_cursor>=count ? 1 : @topology_issue_cursor+1 if count>0
      when 80,112 # P: previous topology issue
        count=Array(@topology_session[:issues]).length
        @topology_issue_cursor=@topology_issue_cursor<=1 ? count : @topology_issue_cursor-1 if count>0
      when 84,116 # T: inspect topology evidence
        inspect_topology_issues
      when 75,107 # K: keep current issue separate
        if keep_current_topology_issue_separate
          UI.messagebox('已记录保持分离；没有修改几何或创建连接。')
        end
      when 66,98 # B: undo last issue decision
        undo_topology_issue_decision
      when 13,10
        commit
      when 27
        cancel
      else
        return false
      end
      refresh_topology_status
      view.invalidate if view.respond_to?(:invalidate)
      true
    end

    def onCancel(_reason, _view)
      cancel
    end

    def cancel
      return if @finished
      @finished = true
      Sketchup.status_text = '已取消，模型未修改。'
      @model.select_tool(nil)
    end

    def commit
      return if @finished
      if @tolerance_panel && @tolerance_panel[:pending]
        UI.messagebox('请等待滑杆的新预览完成，再确认转换。')
        return false
      end
      if @candidates.empty?
        reasons = @skipped.group_by { |entry| entry[:reason] }
          .map { |reason, entries| "#{Chinese.label(reason)}：#{entries.length}" }.join('，')
        UI.messagebox("当前没有可转换的边链。#{reasons.empty? ? '' : "跳过原因：#{reasons}"}\n拓扑保护不是拟合容差问题；按 Tab 聚焦跳过边链，按 D 查看拟合诊断，按 T 查看拓扑证据。")
        return false
      end
      unless Sketchup.active_model.equal?(@model) && (@model.active_path || []) == @active_path
        UI.messagebox('模型或编辑环境已变化，转换已取消。')
        return cancel
      end
      unless @model.selection.to_a.map { |e| GeometryIntegrity.identity(e) }.sort == @selected_edge_ids
        command_name=@group_recovery ? '恢复已导入群组曲线' : '预览并转换'
        UI.messagebox("预览后选区已变化，请重新执行「#{command_name}」。")
        return cancel
      end
      begin
        TopologyReviewSession.verify!(@topology_session,@topology_session_records)
        @integrity_snapshots.each_value { |snapshot| GeometryIntegrity.verify_preview!(snapshot) }
      rescue StandardError => e
        UI.messagebox("预览后几何已变化，转换已取消。 #{Chinese.error(e)}")
        return cancel
      end
      unresolved = unresolved_topology_issues
      deferred = TopologyReviewSession.deferred_recovery_indices(
        @topology_session_records, unresolved, tolerance_mm: @tolerance_mm)
      candidates = @candidates.each_with_index.filter_map { |record, index| record unless deferred.include?(index) }
      if candidates.empty?
        UI.messagebox("当前边链都涉及待审核拓扑或与其相邻。请使用 N/P 切换问题，K 明确保持分离，T 查看详情。")
        return false
      end
      review_session = @topology_session
      integrity_snapshots = @integrity_snapshots
      if deferred.any?
        review_session = TopologyReviewSession.capture(candidates, source: @topology_session[:source])
        unless review_session[:complete] && review_session[:issues].all? { |issue|
          @topology_decisions[issue[:issue_id].to_s] == 'keep_separate'
        }
          UI.messagebox('独立边链重新审核后仍有未确认的拓扑关系，模型未修改。')
          return false
        end
        ids = review_session[:issues].map { |issue| issue[:issue_id] }
        review_session = TopologyReviewSession.keep_separate(review_session, ids, actor: 'SketchUp user') unless ids.empty?
        integrity_snapshots = candidates.group_by { |record| record[:entities] }.to_h do |entities, records|
          edges = records.flat_map { |record| record[:source_edges] }.uniq
          [entities, GeometryIntegrity.snapshot_context(entities, edges)]
        end
      end
      deferred_note = if deferred.any?
        numbers = deferred.map { |index| @candidates.fetch(index)[:preview_chain_index] || index + 1 }
        "等待拓扑审核并保留原样：边链 #{numbers.join('、')}。\n"
      end
      kinds = candidates.group_by { |c| c[:fit][:model_type] }.map { |type, records| "#{Chinese.label(type)}：#{records.length}" }.join(', ')
      projection_warnings = candidates.filter_map { |c| c[:fit][:projection_diagnostic] }
      ellipse_count = projection_warnings.count { |d| d[:kind] == :possible_flattened_ellipse }
      tilt_count = projection_warnings.count { |d| d[:kind] == :measured_3d_circle_plane }
      projection_note = []
      projection_note << "#{tilt_count} 个倾斜圆使用空间半径" if tilt_count > 0
      projection_note << "#{ellipse_count} 个疑似投影椭圆的闭环，原始空间半径未知" if ellipse_count > 0
      skipped = @skipped.group_by { |c| c[:reason] }.map { |reason, records| "#{Chinese.label(reason)}：#{records.length}" }.join(', ')
      scope_note = if @copy_only
        '本次只在独立新群组中创建曲线副本；原始边、面、分支连接及属性保持不变。'
      elsif @group_recovery
        '仅修改选定群组或已确认唯一的组件定义；可使用撤销恢复。'
      else
        '仅修改当前编辑环境，可使用撤销恢复。'
      end
      answer = UI.messagebox("#{mode_label}：转换 #{candidates.length} 条边链？\n" \
        "拟合结果：#{kinds}\n跳过：#{skipped.empty? ? '无' : skipped}\n" \
        "#{deferred_note}几何误差上限：#{@tolerance_mm} mm\n#{projection_note.join('，')}\n" \
        "#{scope_note}\n#{TopologyReviewSession.summary(review_session)}\n已逐项确认保持分离：#{@topology_decisions.length} 项；此入口不执行跨笔画焊接。", MB_YESNO)
      return cancel unless answer == IDYES
      # Check again after modal confirmation; the model/edit path might change
      # through another extension before the operation begins.
      unless Sketchup.active_model.equal?(@model) && (@model.active_path || []) == @active_path
        UI.messagebox('确认时模型或编辑环境已变化，转换已取消。')
        return cancel
      end
      unless @model.selection.to_a.map { |e| GeometryIntegrity.identity(e) }.sort == @selected_edge_ids
        UI.messagebox('确认时选区已变化，转换已取消。')
        return cancel
      end
      begin
        TopologyReviewSession.verify!(@topology_session,@topology_session_records)
        @integrity_snapshots.each_value { |snapshot| GeometryIntegrity.verify_preview!(snapshot) }
      rescue StandardError => e
        UI.messagebox("拓扑审核快照已失效，转换已取消。 #{Chinese.error(e)}")
        return cancel
      end
      @finished = true
      begin
        review_json=JSON.generate(TopologyReviewSession.report(review_session))
        decisions_json=JSON.generate({
          schema:'lta-r3-topology-human-decisions-v1',
          decisions:@topology_decisions.select { |issue_id, _|
            review_session[:issues].any? { |issue| issue[:issue_id].to_s == issue_id }
          }.map { |issue_id,decision|
            {issue_id:issue_id,decision:decision,actor:'SketchUp user',geometry_changed:false}
          }
        })
        candidates.each do |candidate|
          candidate[:topology_review_session_json]=review_json
          candidate[:topology_review_decisions_json]=decisions_json
        end
        started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        show_conversion_progress(0, candidates.length, started_at, '检查并准备')
        copy_result = nil
        if @copy_only
          copy_result = SketchUpBuilder.copy_batch_transactionally(@model, candidates,
            tolerance_mm: @tolerance_mm, expected_integrity: integrity_snapshots) do |done|
            stage = done == candidates.length ? '验证副本并提交' : '创建独立曲线副本'
            show_conversion_progress(done, candidates.length, started_at, stage)
          end
          created = copy_result.fetch(:edges)
        else
          created = SketchUpBuilder.replace_batch_transactionally(@model, candidates,
            tolerance_mm: @tolerance_mm, expected_integrity: integrity_snapshots) do |done|
            stage = done == candidates.length ? '验证模型并提交' : '写入曲线'
            show_conversion_progress(done, candidates.length, started_at, stage)
          end
        end
        elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at
        Sketchup.status_text = format('%s：%d/%d 条 · %.2f 秒', @copy_only ? '副本创建完成' : '转换完成',
          candidates.length, candidates.length, elapsed)
        @model.selection.clear
        if @copy_only
          @model.selection.add(copy_result.fetch(:group)) if copy_result.fetch(:group).valid?
        elsif @group_recovery
          @model.selection.add(@selection_entities.select(&:valid?))
        else
          @model.selection.add(created.select(&:valid?))
        end
        if @copy_only
          UI.messagebox("非破坏性副本创建完成：复制 #{candidates.length} 条边链，生成 #{created.length} 条边，已放入独立群组。原始边、面和分支连接未修改。\n保留 #{@skipped.length + deferred.length} 条未转换边链。\n耗时 #{format('%.2f', elapsed)} 秒。")
        else
          UI.messagebox("#{mode_label}完成：转换 #{candidates.length} 条边链，生成 #{created.length} 条边，保留 #{@skipped.length + deferred.length} 条边链。\n耗时 #{format('%.2f', elapsed)} 秒。")
        end
      rescue StandardError => e
        Sketchup.status_text = '转换中止。'
        UI.messagebox("转换中止，已回滚。 #{Chinese.error(e)}")
      ensure
        @model.select_tool(nil)
      end
    end

    def show_conversion_progress(done, total, started_at, stage)
      now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      return if done.positive? && done < total && @last_progress_refresh && now - @last_progress_refresh < 0.10
      @last_progress_refresh = now
      elapsed = now - started_at
      filled = [done * 10 / total, 9].min
      bar = '█' * filled + '░' * (10 - filled)
      message = format('%s %s · %d/%d 条 · 已用 %.2f 秒', stage, bar, done, total, elapsed)
      Sketchup.status_text = message
      @tolerance_panel&.fetch(:dialog)&.execute_script("showProgress(#{JSON.generate(message)})")
      @model.active_view.refresh
    rescue StandardError => e
      warn("Lines To Arcs progress display: #{e.message}")
    end

    def preview_points(result)
      case result[:model_type]
      when :line then [result[:start_point], result[:end_point]]
      when :arc, :closed_circle
        count = [[result[:source_point_count].to_i * 3, 24].max, 360].min
        normal, xaxis = result.values_at(:normal, :xaxis)
        yaxis = SpatialMath.normalize(SpatialMath.cross(normal, xaxis))
        return [] unless yaxis
        (0..count).map do |i|
          a = result[:sweep] * i.to_f / count
          SpatialMath.add(result[:center], SpatialMath.scale(SpatialMath.add(
            SpatialMath.scale(xaxis, Math.cos(a)), SpatialMath.scale(yaxis, Math.sin(a))), result[:radius]))
        end
      when :helix
        CurveSampler.helix_with_certificate(result, tolerance_mm: @tolerance_mm / 10.0)[:points] || []
      when :freeform
        CurveSampler.bspline_with_certificate(result, flatness_mm: @tolerance_mm / 10.0)[:points] || []
      when :composite
        result[:segments].flat_map { |s| preview_points(s) }
      else []
      end
    end

    def point(coords)
      Geom::Point3d.new(coords[0].mm, coords[1].mm, coords[2].mm)
    end
  end

  module Commands
    module_function

    # A deliberately read-only, on-demand diagnosis. No model operation, no
    # file writes, no expensive background tasks, and no hidden point deletion.
    # For isolated spike failures we can safely ask ddmin to reduce interior
    # vertices while preserving the first/last endpoint constraints.
    def diagnose_selection
      model = Sketchup.active_model
      selected = model.selection.to_a
      unless !selected.empty? && selected.all? { |e| e.is_a?(Sketchup::Edge) }
        UI.messagebox('请在当前编辑环境中选择边，再运行诊断。')
        return
      end
      engine = HybridEngine.new(tolerance_mm: PrecisionStandard::LIMIT_MM, plane_tolerance_mm: PrecisionStandard::LIMIT_MM)
      results = []
      collected = SketchUpCollector.collect_selection(selected, model: model)
      collected.each do |entry|
        if !entry[:accepted]
          detail = entry[:diagnostic_detail] || entry[:detail]
          results << "跳过：#{Chinese.label(entry[:reason])}（#{entry[:source_edges].length} 条边）#{detail && !detail.empty? ? "；#{detail}" : ''}"
          next
        end
        points = entry[:points]
        fit = engine.fit(points)
        if (advisory = fit[:projection_diagnostic])
          results << "投影提示：#{Chinese.label(advisory[:kind])}"
        end
        if fit[:accepted]
          begin
            SketchUpBuilder.preflight_total_budget!(fit, tolerance_mm: PrecisionStandard::LIMIT_MM)
            copy_note = entry[:copy_only] ? "；非破坏性副本#{Array(entry[:copy_only_reasons]).map { |reason| Chinese.label(reason) }.join('、')}" : ''
            detail_note = entry[:diagnostic_detail].to_s.empty? ? '' : "；#{entry[:diagnostic_detail]}"
            results << "通过：#{Chinese.label(fit[:model_type])}，#{points.length} 个采样点，拟合误差上界 #{fit[:max_error].round(6)} mm#{copy_note}#{detail_note}"
          rescue StandardError => e
            results << "跳过：误差预算检查未通过。 #{Chinese.error(e)}"
          end
        else
          report = "跳过：#{Chinese.label(fit[:reason])}，#{points.length} 个点"
          report += "；阶段：#{fit[:failure_stage]}" if fit[:failure_stage]
          report += "；原因：#{fit[:detail]}" if fit[:detail]
          report += "；位置：#{fit[:source_locations].join(' -> ')}" if fit[:source_locations]
          report += "，点号 #{fit[:index]} (#{fit[:deviation_mm].round(6)} mm)" if fit[:index] && fit[:deviation_mm]
          if fit[:reason] == :suspected_outlier && points.length <= 128
            reduced = FailureReducer.minimize(points, max_evaluations: 32, min_points: 4) do |subset|
              engine.fit(subset, allow_composite: false)[:reason] == :suspected_outlier
            end
            report += "，复现所需 #{reduced[:minimized_count]} 个点（编号 #{reduced[:minimized_indices].join(',')})" if reduced[:reproduced]
          end
          results << report
        end
      end
      message = results.empty? ? '未找到可诊断的边链。' : results.first(14).join("\n")
      message += "\n……其余边链详见 Ruby 控制台" if results.length > 14
      UI.messagebox("线转弧 · 只读诊断\n#{message}")
      collector_source = SketchUpCollector.method(:collect_selection).source_location
      validator_source = HybridEngine.instance_method(:validate).source_location
      hybrid_source = HybridEngine.instance_method(:fit_core).source_location
      puts("[Lines To Arcs beta.12 R8.3] VERSION=#{LinesToArcs3::VERSION}")
      puts("[Lines To Arcs beta.12 R8.3] Collector=#{collector_source.inspect}")
      puts("[Lines To Arcs beta.12 R8.3] Validator=#{validator_source.inspect} FitCore=#{hybrid_source.inspect}")
      puts("[Lines To Arcs beta.12 R8.3] 选中Edge=#{selected.length}")
      collected.each_with_index do |entry, index|
        if entry[:accepted]
          probe = SketchUpCollector.point_diagnostics(entry[:points])
          puts("[Lines To Arcs beta.12 R8.3] INPUT[#{index}]=#{JSON.generate(probe)}")
        else
          puts("[Lines To Arcs beta.12 R8.3] COLLECTOR[#{index}]=#{JSON.generate({
            reason: entry[:reason], edge_ids: Array(entry[:source_edges]).map { |edge| GeometryIntegrity.identity(edge) },
            diagnostic_detail: entry[:diagnostic_detail], diagnostic_points: entry[:diagnostic_points]
          })}")
        end
      end
      puts("[Lines To Arcs beta.12 R8.3] 只读诊断：\n#{results.join("\n")}")
      true
    rescue StandardError => e
      UI.messagebox("只读诊断失败。 #{Chinese.error(e)}")
      false
    end

    def preview_selection(tolerance_mm: nil)
      model=Sketchup.active_model
      unless model && model.valid?
        UI.messagebox('当前没有可用的 SketchUp 模型。')
        return
      end
      selected=model.selection.to_a
      if selected.empty?
        UI.messagebox('请先选择一条或多条连通的边链。')
        return
      end
      unless selected.all? { |entity| entity.is_a?(Sketchup::Edge) }
        UI.messagebox('普通边链转换请只选择 Edge；已导入群组请使用「恢复已导入群组曲线」。')
        return
      end
      tolerance_mm ||= PrecisionStandard::LIMIT_MM
      collected=SketchUpCollector.collect_selection(selected,model:model)
      preview_collected(model,selected,collected,tolerance_mm)
    rescue StandardError => e
      UI.messagebox("预览失败。 #{Chinese.error(e)}")
    end

    # Read-only collection and preflight for a selected Group/ComponentInstance.
    # The source container is never exploded; nested transforms are retained.
    # Shared component definitions remain protected by the Builder gate.
    def preview_imported_groups(tolerance_mm: nil)
      model=Sketchup.active_model
      unless model && model.valid?
        UI.messagebox('当前没有可用的 SketchUp 模型。')
        return
      end
      selected=model.selection.to_a
      if selected.empty? || !selected.all? { |entity| entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance) }
        UI.messagebox('请只选择一个或多个已导入的群组/组件，再执行曲线恢复。')
        return
      end
      tolerance_mm ||= PrecisionStandard::LIMIT_MM
      collected=SketchUpCollector.collect_selection(selected,model:model)
      preview_collected(model,selected,collected,tolerance_mm)
    rescue StandardError => e
      UI.messagebox("群组曲线恢复预览失败。 #{Chinese.error(e)}")
    end

    def prompt_preview_tolerance(current, label: '最大允许几何偏差（mm）')
      values = UI.inputbox([label], [format('%.12g', current)], '曲线转换 · 拟合容差')
      return unless values
      tolerance = Float(values.first, exception: false)
      return tolerance if tolerance && tolerance.finite? && tolerance.positive?
      UI.messagebox('请输入大于零的有限数值（mm）。')
      nil
    end

    def recommend_preview(model, selection, collected, current, ceiling)
      # Engine model selection can change with tolerance. Evaluate each sample
      # directly and do not assume that pass counts increase monotonically.
      tolerances = (1..8).map { |step| ceiling * (step / 8.0) }
      tolerances << current if current <= ceiling
      evaluated = {}
      evaluate = lambda do |tolerance|
        evaluated[tolerance] ||= fit_preview_candidates(model, collected, tolerance)
      end
      tolerances.select(&:positive?).uniq.sort.each { |tolerance| evaluate.call(tolerance) }
      # Refine the first interval leading to the best observed pass count.
      # Sampling four interior values keeps fitting work bounded.
      ranking = ->(entry) { [-entry.last.first.length, entry.first] }
      best_value, = evaluated.to_a.min_by(&ranking)
      lower = evaluated.keys.select { |value| value < best_value }.max || 0.0
      if evaluated.fetch(best_value).first.any?
        (1..4).each { |step| evaluate.call(lower + (best_value - lower) * (step / 5.0)) }
      end
      tolerance, (candidates, skipped) = evaluated.to_a.min_by(&ranking)
      samples = evaluated.sort.map do |value, (passed, _skipped)|
        format('%.8g mm：%d/%d 条', value, passed.length, collected.length)
      end
      if candidates.empty?
        UI.messagebox("搜索范围内没有边链通过拟合和输出误差检查。\n#{samples.join("\n")}")
        return false
      end
      tool = PreviewTool.new(model, candidates, skipped, tolerance, initial_selection: selection)
      message = format("推荐 %.8g mm · %d/%d 条通过拟合和输出误差检查。\n", tolerance, candidates.length, collected.length)
      message += "推荐值为已测试容差中达到最高通过数的最小值。应用后须完成拓扑审核。\n\n#{samples.join("\n")}\n\n应用到预览？"
      return false unless UI.messagebox(message, MB_YESNO) == IDYES
      if block_given?
        yield(tool)
      else
        model.select_tool(tool)
        tool.show_tolerance_panel
      end
      true
    end

    def fit_preview_candidates(model, collected, tolerance_mm)
      engine=HybridEngine.new(tolerance_mm:tolerance_mm,plane_tolerance_mm:tolerance_mm)
      copy_mode = collected.any? { |entry| entry[:accepted] && entry[:copy_only] }
      accepted=[]
      skipped=[]
      collected.each_with_index do |entry, index|
        entry = entry.merge(preview_chain_index: index + 1)
        unless entry[:accepted]
          skipped << entry
          next
        end
        begin
          # Include the active edit path as well as nested Group/Component path.
          full_path=(model.active_path || [])+Array(entry[:path])
          entry=entry.merge(path:full_path)
          # Detached copy mutates only the current output context; replacement
          # must validate the source container and its complete instance path.
          if copy_mode
            SketchUpBuilder.assert_mutation_context_safe!(model.active_entities,path:model.active_path || [])
          else
            SketchUpBuilder.assert_mutation_context_safe!(entry[:entities],path:full_path)
          end
        rescue StandardError => e
          skipped << entry.merge(reason: :mutation_context_protected,detail:e.message)
          next
        end
        fit=engine.fit(entry[:points])
        if fit[:accepted] && entry[:source_edges].length==1 && fit[:model_type]==:line
          skipped << entry.merge(reason: :already_single_edge)
        elsif fit[:accepted]
          begin
            error_bound = SketchUpBuilder.preflight_total_budget!(fit,tolerance_mm:tolerance_mm)
          rescue StandardError => e
            skipped << entry.merge(reason: :total_error_budget_exceeded,detail:e.message)
            next
          end
          vertices=entry[:source_edges].flat_map { |edge| [edge.start,edge.end] }.uniq
          accepted << entry.merge(fit:fit,copy_only:copy_mode,preview_error_bound_mm:error_bound,source_vertices:vertices,
            source_vertex_positions:vertices.map { |vertex| Geom::Point3d.new(vertex.position) })
        else
          skipped << entry.merge(reason:fit[:reason],diagnostic_index:fit[:index],
            diagnostic_value_mm:fit[:deviation_mm],diagnostic_detail:fit[:detail],
            projection_diagnostic:fit[:projection_diagnostic])
        end
      end
      [accepted, skipped]
    end

    def preview_collected(model,selection_entities,collected,tolerance_mm)
      accepted, skipped = fit_preview_candidates(model, collected, tolerance_mm)
      tool = PreviewTool.new(model, accepted, skipped, tolerance_mm, initial_selection: selection_entities)
      model.select_tool(tool)
      tool.show_tolerance_panel
      true
    end
  end
end
