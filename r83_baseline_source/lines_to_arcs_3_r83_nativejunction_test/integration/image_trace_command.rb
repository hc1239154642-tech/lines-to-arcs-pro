# frozen_string_literal: true
require_relative 'chinese'
require_relative '../lib/lines_to_arcs3/precision_standard'
require 'sketchup.rb'
require 'json'
require_relative '../lib/lines_to_arcs3/image_trace'
require_relative '../lib/lines_to_arcs3/hybrid_engine'
require_relative 'sketchup_builder'
require_relative 'geometry_integrity'

module LinesToArcs3
  module ImageTraceCommands
    module_function

    def parse_optional_uncertainty(value)
      return nil if value.nil? || value.to_s.strip.empty?
      result = Float(value)
      raise ArgumentError, 'calibration uncertainty must be finite and nonnegative' unless result.finite? && result >= 0
      result
    end

    TOLERANCE_MM = PrecisionStandard::LIMIT_MM
    MAX_CHAIN_POINTS = 12_000
    MAX_CERTIFIED_FIT_POINTS = 2_500
    MAX_CHAINS = 200
    MAX_TOTAL_POINTS = 100_000
    PAPER_FORMATS_MM = ScaleCalibration::PAPER_FORMATS_MM

    def trace_image
      model = Sketchup.active_model
      raise 'No active SketchUp model' unless model && model.valid?
      # Do not mutate a shared/component editing context without an explicit
      # uniqueness check; initial release only writes to the model root.
      unless model.active_entities == model.entities && (model.active_path || []).empty?
        UI.messagebox('请先退出群组或组件编辑，返回模型根层级。')
        return false
      end
      image_path = UI.openpanel('选择高对比度线稿（PNG／JPG）', '', '图像文件|*.png;*.jpg;*.jpeg;*.bmp||')
      return false unless image_path && !image_path.empty?
      image = Sketchup::ImageRep.new(image_path)
      mode_answer = UI.inputbox(['标定方式', '线稿明暗'],
                                ['图像宽度（mm）', '浅底深线'],
                                ['图像宽度（mm）|两点标定（mm）|纸张尺寸（mm）|仅像素',
                                 '浅底深线|深底浅线'],
                                '线稿比例及提取方式')
      return false unless mode_answer
      mode = mode_answer[0].to_s
      polarity = case mode_answer[1].to_s
                 when '浅底深线' then :dark_on_light
                 when '深底浅线' then :light_on_dark
                 else raise ArgumentError, 'unknown raster stroke polarity'
                 end
      calibration = case mode
      when '图像宽度（mm）'
        values = UI.inputbox(['图像对应的实际宽度（mm）', '像素阈值（1–254）',
                              '最短笔画（像素）', '参考值不确定度（mm，留空为未知）'],
                             ['', 170, 12, ''],
                             '图像宽度标定')
        return false unless values
        @trace_threshold = Integer(values[1])
        @trace_min_pixels = Integer(values[2])
        ImageTrace.calibration_metadata(source_width: image.width, source_height: image.height, mode: :image_width_mm,
                                        real_width_mm: Float(values[0]),
                                        uncertainty_mm: parse_optional_uncertainty(values[3]))
      when '两点标定（mm）'
        values = UI.inputbox(['A 点 X（像素）', 'A 点 Y（像素）', 'B 点 X（像素）',
                              'B 点 Y（像素）', '已知距离（mm）',
                              '像素阈值（1–254）', '最短笔画（像素）',
                              '标定不确定度（mm，留空为未知）'],
                             [0.0, 0.0, [image.width-1,1].max.to_f, 0.0, '', 170, 12, ''],
                             '图像两点标定')
        return false unless values
        @trace_threshold = Integer(values[5])
        @trace_min_pixels = Integer(values[6])
        a = [Float(values[0]), Float(values[1])]
        b = [Float(values[2]), Float(values[3])]
        unless [a,b].all? { |xy| xy[0].between?(0, image.width - 1) && xy[1].between?(0, image.height - 1) }
          raise ArgumentError, 'two-point calibration pixel coordinates must lie inside the image'
        end
        ImageTrace.calibration_metadata(source_width: image.width, source_height: image.height, mode: :two_point_mm,
                                        point_a: a, point_b: b, distance_mm: Float(values[4]),
                                        uncertainty_mm: parse_optional_uncertainty(values[7]))
      when '纸张尺寸（mm）'
        values = UI.inputbox(
          ['纸张规格', '自定义纸宽（mm）', '自定义纸高（mm）',
           '像素阈值（1–254）', '最短笔画（像素）',
           '纸张边长参考值的最大不确定度（mm，留空为未知）'],
          ['自定义', '', '', 170, 12, ''],
          [PAPER_FORMATS_MM.keys.map { |key| key == 'Custom' ? '自定义' : key }.join('|'), '', '', '', '', ''],
          '按纸张尺寸等比标定（宽高比偏差上限 0.5%）'
        )
        return false unless values
        format=values[0] == '自定义' ? 'Custom' : values[0].to_s
        raise ArgumentError,'unknown paper format' unless PAPER_FORMATS_MM.key?(format)
        dimensions=PAPER_FORMATS_MM[format]
        paper_width,paper_height=dimensions || [Float(values[1]),Float(values[2])]
        @trace_threshold=Integer(values[3])
        @trace_min_pixels=Integer(values[4])
        ImageTrace.calibration_metadata(
          source_width:image.width,source_height:image.height,mode: :paper_size_mm,
          paper_width_mm:paper_width,paper_height_mm:paper_height,
          uncertainty_mm:parse_optional_uncertainty(values[5])
        )
      when '仅像素'
        values = UI.inputbox(['像素阈值（1–254）', '最短笔画（像素）'],
                             [170, 12], '使用像素单位（未标定）')
        return false unless values
        @trace_threshold = Integer(values[0])
        @trace_min_pixels = Integer(values[1])
        ImageTrace.calibration_metadata(source_width: image.width, mode: :pixel_only)
      else
        raise ArgumentError, 'unknown or canceled calibration mode'
      end
      threshold, min_pixels = @trace_threshold, @trace_min_pixels
      raise ArgumentError, 'threshold must be between 1 and 254' unless (1..254).cover?(threshold)
      raise ArgumentError, 'stroke minimum must be 2..10000 pixels' unless (2..10_000).cover?(min_pixels)
      path_context = (model.active_path || []).dup
      before_entities = model.active_entities
      traced = ImageTrace.from_image_rep(image, threshold: threshold, min_pixels: min_pixels,
                                        branch_policy: :split, polarity: polarity)
      # A short/noisy component might be a real line; never silently discard it.
      if traced[:unrepresented_skeleton_pixels].to_i > 0 || traced[:unrepresented_skeleton_edges].to_i > 0
        raise "Image trace incomplete: #{traced[:unrepresented_skeleton_pixels]} source skeleton pixels and " \
              "#{traced[:unrepresented_skeleton_edges]} skeleton connections are not represented; refuse to discard geometry"
      end
      blocking = traced[:rejected].reject { |entry| entry[:reason] == :ambiguous_branch }
      unless blocking.empty?
        raise "Image is not fully traceable (#{blocking.length} unresolved components, " \
              "first: #{blocking.first[:reason]}); crop/clean or inspect source instead of dropping strokes"
      end
      ambiguous = traced[:rejected].count { |r| r[:reason] == :ambiguous_branch }
      junctions = traced[:rejected].select { |r| r[:reason] == :ambiguous_branch }
      junction_count = junctions.sum { |r| r[:junction_pixels].to_i }
      if ambiguous > 0
        # The tracer NEVER decides which arms cross or really join. Each
        # ambiguous skeleton node must be explicitly approved as ISOLATED
        # output; the user may cancel and edit the source instead.
        raise "#{junction_count} ambiguous junction pixels exceed the 24-node review limit; crop image" if junction_count > 24
        raise 'junction coordinate preview incomplete; crop image' unless junctions.all? { |r| r[:junction_pixels].to_i == Array(r[:junction_coordinates]).length }
        # Decisions are requested on COMMIT, after red-X markers have been
        # visible in the viewport; no unreviewed junction can be committed.

      end
      raise 'nothing traceable: no safely extracted segments; no geometry will be created' if traced[:paths].empty?
      raise 'too many separate strokes; crop/clean the image first' if traced[:paths].length > MAX_CHAINS
      total = traced[:paths].sum { |path| path[:pixel_count] }
      raise 'too many centerline pixels; crop/clean without losing strokes' if total > MAX_TOTAL_POINTS
      # For an uncalibrated image, these coordinates are arbitrary display units,
      # NOT a measurement in mm. No claim of physical 0.10 mm is allowed.
      engine = HybridEngine.new(tolerance_mm: TOLERANCE_MM, plane_tolerance_mm: TOLERANCE_MM,
                                enable_helix: false, enable_spline: true)
      skipped_spikes = 0
      records = traced[:paths].filter_map do |path|
        pts = ImageTrace.model_points(path, source_width: traced[:width], source_height: traced[:height],
                                      sampled_width: traced[:sampled_width], sampled_height: traced[:sampled_height],
                                      calibration: calibration)
        raise 'a traced stroke exceeds the safe chain limit' if pts.length > MAX_CHAIN_POINTS
        # Fitting extremely long chains can monopolize SketchUp's UI thread;
        # keep the digitized Curve output but do not claim certified fitting.
        fit = pts.length <= MAX_CERTIFIED_FIT_POINTS ? engine.fit(pts) :
              {accepted: false, reason: :oversized_chain_for_curve_fitting}
        # 'reject' is literal: do not emit a detected spike as a good stroke.
        if fit[:reason] == :suspected_outlier || fit[:reason] == :invalid_input
          skipped_spikes += 1
          next
        end
        fitting_output_bound = nil
        if fit[:accepted]
          begin
            bound = SketchUpBuilder.preflight_total_budget!(fit, tolerance_mm: TOLERANCE_MM)
            fitting_output_bound = bound if bound.is_a?(Numeric) && bound.finite?
          rescue StandardError => e
            fit = fit.merge(accepted: false, reason: :total_error_budget_exceeded, detail: e.message)
          end
        end
        {points: pts, closed: path[:closed], fit: fit,
         source_pixel_count: path[:pixel_count],
         first_pixel: path[:pixels].first, last_pixel: path[:pixels].last,
         requires_review: !!path[:requires_review],
         mathematical_output_bound_mm: fitting_output_bound}
      end
      raise 'unsafe or outlier stroke detected; no geometry will be silently omitted' if skipped_spikes > 0
      raise 'no safe strokes after outlier filtering' if records.empty?
      error_layers = ImageTrace.error_layers(calibration: calibration,
        fit_output_bounds_mm: records.map { |r| r[:mathematical_output_bound_mm] })
      arc_count = records.count { |r| r[:fit][:accepted] && [:arc, :closed_circle].include?(r[:fit][:model_type]) }
      fallback_count = records.count { |r| !r[:fit][:accepted] }
      rejected_count = traced[:rejected].length + skipped_spikes
      pitch = calibration[:model_units_per_pixel]
      units = calibration[:units] == :mm ? 'mm' : '未标定单位'
      half_diag = Math.sqrt(2.0) * pitch * 0.5
      warning = "图像比例 #{pitch.round(6)} #{units}／像素，半像素对角线为 " \
                "#{half_diag.round(6)} #{units}。像素定位与扫描变形误差未知。" \
                "标定参考值不确定度： #{calibration[:uncertainty_mm].nil? ? '未知' : calibration[:uncertainty_mm].to_s + ' mm'}. " \
                "原图实物精度尚未验证。"
      warning += " #{junction_count} 处像素交点已审核，红叉标记，笔画单独输出。" if ambiguous > 0
      warning += " 扫描覆盖： #{traced[:source_scan_pixels]} 个原始像素， #{traced[:source_scan_tiles]} 个分块，保持原始采样分辨率。"
      warning += " 误差分项：图像定位未知，比例参考值为 #{calibration[:uncertainty_mm] || '未知'}, " \
                 "拟合及构造为 #{error_layers[:mathematical_fitting_and_tessellation_bound_mm] || '未验证'}, " \
                 "等待 SketchUp 回读，实物总精度尚未验证。"
      # Unconnected output Groups protect crossing ambiguity from automatic
      # topological merges. Only fitting layer (not raster accuracy) is checked.
      tool = ImageTracePreviewTool.new(model, before_entities, path_context, image_path,
                                       records, traced, [:image_width_mm, :paper_size_mm].include?(calibration[:mode]) ?
                                         pitch * image.width : nil,
                                       arc_count, fallback_count, rejected_count, warning, calibration)
      model.select_tool(tool)
      true
    rescue StandardError => e
      UI.messagebox("无法提取图像线稿。 #{Chinese.error(e)}")
      false
    end
  end

  class ImageTracePreviewTool
    MAX_POINTS_PER_PATH = 1500

    def initialize(model, entities, active_path, filepath, records, trace_info, physical_width_mm,
                   arc_count, fallback_count, rejected_count, warning, calibration = nil)
      @model, @entities, @active_path = model, entities, active_path
      @filepath, @records, @trace_info = filepath, records, trace_info
      @physical_width_mm = physical_width_mm
      @arc_count, @fallback_count, @rejected_count = arc_count, fallback_count, rejected_count
      @warning = warning
      # Legacy preview tests/callers may omit calibration; use display units
      # rather than inventing a physical reference length.
      @calibration = {mode: :pixel_only, units: :uncalibrated_pixel,
                      model_units_per_pixel: 1.0, physically_calibrated: false}.merge(calibration || {})
      @done = false
      # Record the original root model at PREVIEW time, not merely after the
      # confirmation dialog. Model edits between preview and commit are unsafe.
      @root_snapshot = if entities.respond_to?(:grep) && entities.respond_to?(:each)
                         GeometryIntegrity.snapshot_context(entities, [])
                       end
      @root_entity_ids = if @root_snapshot
                           entities.map { |entity| GeometryIntegrity.identity(entity) }.sort
                         end
      @junction_pixels = Array(trace_info[:rejected]).select { |r| r[:reason] == :ambiguous_branch }
                              .flat_map { |r| Array(r[:junction_coordinates]) }.uniq
      @junction_points = @junction_pixels.map do |x, y|
        ImageTrace.model_points({pixels: [[x, y]]},
          source_width: trace_info.fetch(:width), source_height: trace_info.fetch(:height),
          sampled_width: trace_info.fetch(:sampled_width, trace_info.fetch(:width)),
          sampled_height: trace_info.fetch(:sampled_height, trace_info.fetch(:height)),
          calibration: @calibration).first
      end.map { |p| Geom::Point3d.new(p[0].mm, p[1].mm, p[2].mm) }
      @draw_points = records.map do |r|
        points = preview_points(r[:fit], r[:points])
        points = downsample(points, MAX_POINTS_PER_PATH)
        points.map { |p| Geom::Point3d.new(p[0].mm, p[1].mm, p[2].mm) }
      end
    end

    def activate
      Sketchup.status_text = "线稿预览：#{@records.length} 段。蓝色表示通过拟合检查。单击或按 Enter 确认，Esc 取消。"
      @model.active_view.invalidate
    end

    def draw(view)
      view.line_width = 2
      @records.each_with_index do |record, i|
        view.drawing_color = record[:fit][:accepted] ? Sketchup::Color.new(40,125,230) : Sketchup::Color.new(220,135,25)
        view.draw(GL_LINE_STRIP, @draw_points[i]) if @draw_points[i].length >= 2
      end
      # Red X means UNKNOWN crossing topology, not a control point or a
      # promise of automatic connection. Pure viewport drawing, no model edit.
      if !@junction_points.empty? && view.respond_to?(:draw_points)
        view.draw_points(@junction_points, 13, 4, Sketchup::Color.new(220,35,40))
      end
    end

    def getExtents
      bb = Geom::BoundingBox.new
      @draw_points.each { |pts| pts.each { |p| bb.add(p) } }
      @junction_points.each { |p| bb.add(p) }
      bb
    end

    def onLButtonDown(_flags, _x, _y, _view) = commit
    def onKeyDown(key, _repeat, _flags, _view)
      if key == 13 || key == 10
        commit
        true
      elsif key == 27
        cancel
        true
      else
        false
      end
    end
    def onCancel(_reason, _view) = cancel

    def cancel
      return if @done
      @done = true
      @model.select_tool(nil)
    end

    def commit
      return if @done
      unless valid_context?
        UI.messagebox('模型或编辑环境已变化，线稿提取已取消。')
        return cancel
      end
      begin
        verify_root_before_commit!
      rescue StandardError => e
        UI.messagebox("预览后模型已变化。 #{Chinese.error(e)}，操作已取消。")
        return cancel
      end
      @junction_pixels.each do |x, y|
        answer = UI.messagebox("请审核红叉标记的像素交点 (#{x}, #{y}).\n" \
                               "选择「是」可将相交笔画分别输出。\n" \
                               "选择「否」可取消操作并修正原图。", MB_YESNO)
        return cancel unless answer == IDYES
      end
      answer = UI.messagebox(
        "从 #{File.basename(@filepath)} 提取 #{@records.length} 条笔画？\n" \
        "原生圆弧或整圆候选： #{@arc_count}\n" \
        "其他拟合曲线或保留的像素折线： #{@records.length - @arc_count}\n" \
        "已跳过的模糊或噪声区域： #{@rejected_count}\n" \
        "标定：#{Chinese.label(@calibration[:mode])}（#{Chinese.label(@calibration[:units])}）\n#{@warning}\n" \
        "确认创建独立群组？原图及模型原有几何将保留。",
        MB_YESNO
      )
      return cancel unless answer == IDYES
      unless valid_context?
        UI.messagebox('确认时模型或编辑环境已变化，操作已取消。')
        return cancel
      end
      @done = true
      began = false
      committed = false
      begin
        began = @model.start_operation('线转弧 · 提取图像线稿', true)
        raise 'Could not start SketchUp model operation' unless began
        raise 'Model/editing context switched' unless valid_context?
        verify_root_before_commit!
        group = @entities.add_group
        group.name = "图像线稿 · #{File.basename(@filepath)}"
        group.set_attribute('LinesToArcs3 ImageTrace', 'source_filename', File.basename(@filepath))
        group.set_attribute('LinesToArcs3 ImageTrace', 'image_width_mm', @physical_width_mm) if @physical_width_mm
        group.set_attribute('LinesToArcs3 ImageTrace', 'reference_width_mm', @calibration[:reference_width_mm]) unless @calibration[:reference_width_mm].nil?
        group.set_attribute('LinesToArcs3 ImageTrace', 'reference_height_mm', @calibration[:reference_height_mm]) unless @calibration[:reference_height_mm].nil?
        group.set_attribute('LinesToArcs3 ImageTrace', 'paper_aspect_error_ratio', @calibration[:paper_aspect_error_ratio]) unless @calibration[:paper_aspect_error_ratio].nil?
        group.set_attribute('LinesToArcs3 ImageTrace', 'calibration_mode', @calibration[:mode].to_s)
        group.set_attribute('LinesToArcs3 ImageTrace', 'calibration_units', @calibration[:units].to_s)
        group.set_attribute('LinesToArcs3 ImageTrace', 'calibration_units_per_pixel', @calibration[:model_units_per_pixel]) if @calibration[:model_units_per_pixel]
        group.set_attribute('LinesToArcs3 ImageTrace', 'physically_calibrated', @calibration[:physically_calibrated])
        group.set_attribute('LinesToArcs3 ImageTrace', 'calibration_uncertainty_mm', @calibration[:uncertainty_mm]) unless @calibration[:uncertainty_mm].nil?
        group.set_attribute('LinesToArcs3 ImageTrace', 'calibration_reference_pixel_distance', @calibration[:reference_pixel_distance]) if @calibration[:reference_pixel_distance]
        group.set_attribute('LinesToArcs3 ImageTrace', 'calibration_reference_real_distance_mm', @calibration[:reference_real_distance_mm]) if @calibration[:reference_real_distance_mm]
        group.set_attribute('LinesToArcs3 ImageTrace', 'calibration_reference_point_a', @calibration[:reference_point_a]) if @calibration[:reference_point_a]
        group.set_attribute('LinesToArcs3 ImageTrace', 'calibration_reference_point_b', @calibration[:reference_point_b]) if @calibration[:reference_point_b]
        group.set_attribute('LinesToArcs3 ImageTrace', 'calibration_scale_uncertainty_mm_per_pixel', @calibration[:scale_uncertainty_mm_per_pixel]) if @calibration[:scale_uncertainty_mm_per_pixel]
        group.set_attribute('LinesToArcs3 ImageTrace', 'image_localization_certified', false)
        group.set_attribute('LinesToArcs3 ImageTrace', 'unrepresented_skeleton_edges', @trace_info[:unrepresented_skeleton_edges].to_i)
        group.set_attribute('LinesToArcs3 ImageTrace', 'pixel_width', @trace_info[:width])
        group.set_attribute('LinesToArcs3 ImageTrace', 'pixel_height', @trace_info[:height])
        group.set_attribute('LinesToArcs3 ImageTrace', 'source_polarity', @trace_info[:polarity].to_s) if @trace_info[:polarity]
        group.set_attribute('LinesToArcs3 ImageTrace', 'sampling_stride', @trace_info[:pixel_stride])
        group.set_attribute('LinesToArcs3 ImageTrace', 'source_scan_pixels', @trace_info[:source_scan_pixels]) if @trace_info[:source_scan_pixels]
        group.set_attribute('LinesToArcs3 ImageTrace', 'source_scan_tiles', @trace_info[:source_scan_tiles]) if @trace_info[:source_scan_tiles]
        group.set_attribute('LinesToArcs3 ImageTrace', 'source_scan_complete', @trace_info[:all_source_pixels_scanned] == true)
        group.set_attribute('LinesToArcs3 ImageTrace', 'junction_review_policy', 'keep_isolated_no_auto_connect')
        group.set_attribute('LinesToArcs3 ImageTrace', 'junction_locations_pixel_json', JSON.generate(@junction_pixels))
        group.set_attribute('LinesToArcs3 ImageTrace', 'raster_localization_uncertainty_mm', '未知')
        group.set_attribute('LinesToArcs3 ImageTrace', 'physical_total_error_upper_mm', '未知')
        layers = ImageTrace.error_layers(calibration: @calibration,
          fit_output_bounds_mm: @records.map { |r| r[:mathematical_output_bound_mm] })
        group.set_attribute('LinesToArcs3 ImageTrace', 'error_layers_json', JSON.generate(layers))
        group.set_attribute('LinesToArcs3 ImageTrace', 'raster_uncertainty_certified', false)
        fit_bounds = @records.filter_map { |r| r[:mathematical_output_bound_mm] }
        group.set_attribute('LinesToArcs3 ImageTrace', 'mathematical_fit_output_max_bound_mm', fit_bounds.max) unless fit_bounds.empty?
        group.set_attribute('LinesToArcs3 ImageTrace', 'fit_output_uncertified_count', @records.length - fit_bounds.length)
        group.set_attribute('LinesToArcs3 ImageTrace', 'unresolved_junction_count', @junction_pixels.length)
        generated = 0
        @records.each_with_index do |r, i|
          stroke = group.entities.add_group
          stroke.name = "笔画 #{i + 1} · #{r[:fit][:accepted] ? Chinese.label(r[:fit][:model_type]) : '像素折线（拟合未通过）'}"
          if r[:fit][:accepted]
            created = SketchUpBuilder.create(stroke.entities, r[:fit], tolerance_mm: PrecisionStandard::LIMIT_MM)
          else
            # Explicit fallback: preserve the traced pixel-centerline samples
            # without calling them arcs or pretending their error is certified.
            pts = r[:points].map { |p| Geom::Point3d.new(p[0].mm, p[1].mm, p[2].mm) }
            created = stroke.entities.add_curve(pts)
            verify_fallback_edges!(created, pts, closed: r[:closed])
          end
          raise "Stroke #{i + 1}: geometry creation failed" unless created && !created.empty? && created.all?(&:valid?)
          # Some SketchUp native circular operations infer a Face automatically.
          # Remove ONLY output-group faces; never touch the original model.
          if defined?(Sketchup::Face) && stroke.entities.respond_to?(:grep)
            stroke.entities.grep(Sketchup::Face).each(&:erase!)
            raise "Stroke #{i + 1}: Face cleanup damaged curve" unless created.all?(&:valid?)
            raise "Stroke #{i + 1}: unexpected output Face" unless stroke.entities.grep(Sketchup::Face).empty?
          end
          stroke.set_attribute('LinesToArcs3 ImageTrace', 'model_type', r[:fit][:accepted] ? r[:fit][:model_type].to_s : 'pixel_curve_uncertified')
          stroke.set_attribute('LinesToArcs3 ImageTrace', 'fit_layer_accepted', !!r[:fit][:accepted])
          stroke.set_attribute('LinesToArcs3 ImageTrace', 'fit_output_bound_mm', r[:mathematical_output_bound_mm]) if r[:mathematical_output_bound_mm]
          budget = PrecisionStandard.assess({fitting: r[:fit][:accepted] ?
            PrecisionStandard.fitting_bound_mm(r[:fit]) : 0.0, topology: 0.0})
          stroke.set_attribute('LinesToArcs3 ImageTrace', 'pipeline_budget_json', JSON.generate(budget))
          stroke.set_attribute('LinesToArcs3 ImageTrace', 'raster_geometry_certified', false)
          stroke.set_attribute('LinesToArcs3 ImageTrace', 'physical_total_error_certified', false)
          stroke.set_attribute('LinesToArcs3 ImageTrace', 'requires_junction_review', !!r[:requires_review])
          stroke.set_attribute('LinesToArcs3 ImageTrace', 'source_pixel_count', r[:source_pixel_count]) if r[:source_pixel_count]
          stroke.set_attribute('LinesToArcs3 ImageTrace', 'first_pixel', r[:first_pixel]) if r[:first_pixel]
          stroke.set_attribute('LinesToArcs3 ImageTrace', 'last_pixel', r[:last_pixel]) if r[:last_pixel]
          stroke.set_attribute('LinesToArcs3 ImageTrace', 'source_closed', !!r[:closed])
          generated += created.length
        end
        raise 'Model/editing context switched during Image Trace' unless valid_context?
        verify_root_after_creation!(group)
        raise 'No output geometry was generated' if generated.zero?
        raise 'SketchUp failed to commit image trace' unless @model.commit_operation
        committed = true
        UI.messagebox("已创建 #{@records.length} 个独立笔画群组，共 #{generated} 条边。原图已保留，请人工检查有歧义的交点与曲线。")
      rescue StandardError => e
        @model.abort_operation if began && !committed
        UI.messagebox("线稿提取中止，已回滚。 #{Chinese.error(e)}")
      ensure
        @model.select_tool(nil)
      end
    end

    private

    def preview_points(fit, raw)
      return raw unless fit && fit[:accepted]
      case fit[:model_type]
      when :line
        [fit[:start_point], fit[:end_point]]
      when :arc, :closed_circle
        normal, xaxis = fit.values_at(:normal, :xaxis)
        yaxis = SpatialMath.normalize(SpatialMath.cross(normal, xaxis))
        return raw unless yaxis
        sweep = fit[:model_type] == :closed_circle ? 2.0 * Math::PI : fit[:sweep]
        count = [[raw.length / 2, 32].max, 512].min
        (0..count).map do |i|
          a = sweep * i.to_f / count
          SpatialMath.add(fit[:center], SpatialMath.scale(
            SpatialMath.add(SpatialMath.scale(xaxis, Math.cos(a)),
                            SpatialMath.scale(yaxis, Math.sin(a))), fit[:radius]))
        end
      when :helix
        certificate = CurveSampler.helix_with_certificate(fit, tolerance_mm: 0.01)
        certificate[:accepted] ? certificate[:points] : raw
      when :freeform
        certificate = CurveSampler.bspline_with_certificate(fit, flatness_mm: 0.01)
        certificate[:accepted] ? certificate[:points] : raw
      when :composite
        fit.fetch(:segments).flat_map { |segment| preview_points(segment, raw) }
      else
        raw
      end
    rescue StandardError
      # A visualization failure is never permission to construct geometry.
      raw
    end

    def verify_fallback_edges!(edges, sample_points, closed:)
      raise 'raster fallback did not return a complete Edge list' unless edges.is_a?(Array) && edges.length == sample_points.length - 1
      return true unless defined?(Sketchup::Edge) && edges.all? { |e| e.is_a?(Sketchup::Edge) }
      # Check actual SketchUp coordinates: add_curve must not silently merge or
      # omit a raster segment even if every returned Edge remains valid.
      eps = 1.0e-7.mm
      edges.each_with_index do |edge, index|
        expected_a, expected_b = sample_points[index, 2]
        a, b = edge.start.position, edge.end.position
        direct = a.distance(expected_a) <= eps && b.distance(expected_b) <= eps
        reverse = a.distance(expected_b) <= eps && b.distance(expected_a) <= eps
        raise "raster fallback Edge geometry mismatch at #{index}" unless direct || reverse
      end
      raise 'closed raster fallback lost its closure' if closed && sample_points.first != sample_points.last
      true
    end

    def verify_root_before_commit!
      return true unless @root_snapshot
      GeometryIntegrity.verify_preview!(@root_snapshot)
      ids = @entities.map { |entity| GeometryIntegrity.identity(entity) }.sort
      raise 'original model entity set changed since preview' unless ids == @root_entity_ids
      true
    end

    def verify_root_after_creation!(generated_group)
      return true unless @root_snapshot
      # Only ONE new root entity, the output group, may be introduced.
      ids = @entities.map { |entity| GeometryIntegrity.identity(entity) }.sort
      raise 'unexpected changes to model root entities' unless ids == (@root_entity_ids + [GeometryIntegrity.identity(generated_group)]).sort
      # The output is in a nested group, so every original root Edge/Face
      # must still be byte-for-byte equivalent to the preview snapshot.
      GeometryIntegrity.verify_preview!(@root_snapshot)
      true
    end

    def valid_context?
      Sketchup.active_model.equal?(@model) && @model.valid? &&
        @model.active_entities == @entities && (@model.active_path || []) == @active_path
    end

    def downsample(points, max)
      return points if points.length <= max
      last = points.length - 1
      (0...max).map { |i| points[(i * last.to_f / (max - 1)).round] }
    end
  end
end
