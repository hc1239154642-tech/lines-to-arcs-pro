# frozen_string_literal: true
require 'sketchup.rb'
require_relative '../lib/lines_to_arcs3/hybrid_engine'
require_relative '../lib/lines_to_arcs3/curve_sampler'
require_relative '../lib/lines_to_arcs3/failure_reducer'
require_relative 'sketchup_collector'
require_relative 'sketchup_builder'

module LinesToArcs3
  class PreviewTool
    MAX_PREVIEW_POINTS = 2_400
    MAX_HOTSPOTS = 64

    def initialize(model, candidates, skipped, tolerance_mm, initial_selection: nil)
      @model, @candidates, @skipped, @tolerance_mm = model, candidates, skipped, tolerance_mm
      @finished = false
      @active_path = (model.active_path || []).dup
      @selected_edges = (initial_selection || candidates.flat_map { |c| c[:source_edges] }).uniq
      @selected_edge_ids = @selected_edges.map { |e| GeometryIntegrity.identity(e) }.sort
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

    def activate
      prepare_preview_visuals
      Sketchup.status_text = "LTA 3.0 beta.7: #{@candidates.length} accepted; #{@skipped.length} skipped; red X marks suspect points. Click/Enter to convert, Esc cancels."
      @model.active_view.invalidate
    end

    def draw(view)
      prepare_preview_visuals
      view.line_width = 2
      view.drawing_color = Sketchup::Color.new(18, 192, 90)
      @preview_visuals.each do |points|
        view.draw(GL_LINE_STRIP, points) if points.length >= 2
      end
      # This is a read-only diagnostic overlay; no model entities are added.
      unless @rejection_hotspots.empty?
        view.draw_points(@rejection_hotspots, 11, 4, Sketchup::Color.new(230, 52, 52))
      end
    end

    def getExtents
      prepare_preview_visuals
      box = Geom::BoundingBox.new
      @preview_visuals.each { |points| points.each { |p| box.add(p) } }
      @rejection_hotspots.each { |p| box.add(p) }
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
      @rejection_hotspots = @skipped.filter_map do |entry|
        index = entry[:diagnostic_index]
        samples = entry[:points]
        next unless index.is_a?(Integer) && samples.is_a?(Array) && index.between?(0, samples.length - 1)
        coords = samples[index]
        next unless coords.is_a?(Array) && coords.length == 3 && coords.all? { |n| n.is_a?(Numeric) && n.finite? }
        point(coords)
      end.first(MAX_HOTSPOTS)
      true
    end

    def onLButtonDown(_flags, _x, _y, _view)
      commit
    end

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

    def onCancel(_reason, _view)
      cancel
    end

    def cancel
      return if @finished
      @finished = true
      Sketchup.status_text = 'LTA 3.0 beta.7: canceled without model changes.'
      @model.select_tool(nil)
    end

    def commit
      return if @finished
      unless Sketchup.active_model.equal?(@model) && (@model.active_path || []) == @active_path
        UI.messagebox('Model or editing context changed. Conversion canceled.')
        return cancel
      end
      unless @model.selection.to_a.map { |e| GeometryIntegrity.identity(e) }.sort == @selected_edge_ids
        UI.messagebox('Selection changed after preview. Re-run Preview & Convert.')
        return cancel
      end
      begin
        @integrity_snapshots.each_value { |snapshot| GeometryIntegrity.verify_preview!(snapshot) }
      rescue StandardError => e
        UI.messagebox("Geometry changed after preview; conversion canceled: #{e.message}")
        return cancel
      end
      kinds = @candidates.group_by { |c| c[:fit][:model_type] }.map { |type, records| "#{type}: #{records.length}" }.join(', ')
      projection_warnings = @candidates.filter_map { |c| c[:fit][:projection_diagnostic] }
      ellipse_count = projection_warnings.count { |d| d[:kind] == :possible_flattened_ellipse }
      tilt_count = projection_warnings.count { |d| d[:kind] == :measured_3d_circle_plane }
      projection_note = []
      projection_note << "#{tilt_count} tilted 3D circles use their spatial, not projected, radii" if tilt_count > 0
      projection_note << "#{ellipse_count} ellipse-like XY loops: past 3D radius unknown (not auto-recovered)" if ellipse_count > 0
      skipped = @skipped.group_by { |c| c[:reason] }.map { |reason, records| "#{reason}: #{records.length}" }.join(', ')
      answer = UI.messagebox("Convert #{@candidates.length} chains?\nAccepted: #{kinds}\nSkipped: #{skipped.empty? ? 'none' : skipped}\nStrict maximum error: #{@tolerance_mm} mm.\n#{projection_note.empty? ? '' : projection_note.join('; ') + "\n"}This modifies only the current editing context. Use Undo to revert.", MB_YESNO)
      return cancel unless answer == IDYES
      # Check again after modal confirmation; the model/edit path might change
      # through another extension before the operation begins.
      unless Sketchup.active_model.equal?(@model) && (@model.active_path || []) == @active_path
        UI.messagebox('Model or editing context changed during confirmation. Conversion canceled.')
        return cancel
      end
      unless @model.selection.to_a.map { |e| GeometryIntegrity.identity(e) }.sort == @selected_edge_ids
        UI.messagebox('Selection changed during confirmation. Conversion canceled.')
        return cancel
      end
      @finished = true
      begin
        created = SketchUpBuilder.replace_batch_transactionally(@model, @candidates, tolerance_mm: @tolerance_mm, expected_integrity: @integrity_snapshots)
        @model.selection.clear
        @model.selection.add(created.select(&:valid?))
        UI.messagebox("LTA 3.0 beta.7: converted #{@candidates.length} chains / #{created.length} Edges; skipped #{@skipped.length}.")
      rescue StandardError => e
        UI.messagebox("Conversion aborted and rolled back: #{e.class}: #{e.message}")
      ensure
        @model.select_tool(nil)
      end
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
        UI.messagebox('Select ordinary Edges in the current edit context for diagnosis.')
        return
      end
      engine = HybridEngine.new(tolerance_mm: 0.10, plane_tolerance_mm: 0.10)
      results = []
      SketchUpCollector.collect_selection(selected, model: model).each do |entry|
        if !entry[:accepted]
          results << "REJECT #{entry[:reason]}: #{entry[:source_edges].length} edges"
          next
        end
        points = entry[:points]
        fit = engine.fit(points)
        if (advisory = fit[:projection_diagnostic])
          results << "PROJECTION ADVISORY #{advisory[:kind]}: #{advisory[:note]}"
        end
        if fit[:accepted]
          begin
            SketchUpBuilder.preflight_total_budget!(fit, tolerance_mm: 0.10)
            results << "ACCEPT #{fit[:model_type]}: #{points.length} samples, bound #{fit[:max_error].round(6)} mm"
          rescue StandardError => e
            results << "REJECT total_error_budget: #{e.message}"
          end
        else
          report = "REJECT #{fit[:reason]}: #{points.length} points"
          report += ", point #{fit[:index]} (#{fit[:deviation_mm].round(6)} mm)" if fit[:index] && fit[:deviation_mm]
          report += ", detail: #{fit[:detail]}" if fit[:detail]
          if fit[:reason] == :invalid_input
            type_counts = points.group_by { |point| point.class.name }.transform_values(&:length)
            report += ", input_types: #{type_counts.inspect}"
            report += ", first_point: #{points.first.inspect[0, 160]}" unless points.empty?
          end
          if fit[:reason] == :suspected_outlier && points.length <= 128
            reduced = FailureReducer.minimize(points, max_evaluations: 32, min_points: 4) do |subset|
              engine.fit(subset, allow_composite: false)[:reason] == :suspected_outlier
            end
            report += ", minimized to #{reduced[:minimized_count]} points (indices #{reduced[:minimized_indices].join(',')})" if reduced[:reproduced]
          end
          results << report
        end
      end
      message = results.empty? ? 'No ordinary Edge chains found.' : results.first(14).join("\n")
      message += "\n... more chains omitted" if results.length > 14
      UI.messagebox("LTA 3.0 beta.7 read-only diagnosis\n#{message}")
      puts("[Lines To Arcs beta.7] Read-only diagnosis:\n#{results.join("\n")}")
      true
    rescue StandardError => e
      UI.messagebox("Read-only diagnosis failed: #{e.class}: #{e.message}")
      false
    end

    def preview_selection
      model = Sketchup.active_model
      unless model && model.valid?
        UI.messagebox('No valid SketchUp model.')
        return
      end
      selected = model.selection.to_a
      # For beta builds nested instances must be explicitly opened for editing.
      # This prevents changing a component definition via an arbitrary path.
      unless selected.all? { |e| e.is_a?(Sketchup::Edge) }
        UI.messagebox('Beta safety policy: enter the Group/Component edit context and select only Edges.')
        return
      end
      if selected.empty?
        UI.messagebox('Select one or more connected Edge chains first.')
        return
      end
      collected = SketchUpCollector.collect_selection(selected, model: model)
      engine = HybridEngine.new(tolerance_mm: 0.10, plane_tolerance_mm: 0.10)
      accepted = []
      skipped = []
      collected.each do |entry|
        unless entry[:accepted]
          skipped << entry
          next
        end
        unless entry[:entities] == model.active_entities
          skipped << entry.merge(reason: :different_edit_context)
          next
        end
        fit = engine.fit(entry[:points])
        if fit[:accepted] && entry[:source_edges].length == 1 && fit[:model_type] == :line
          skipped << entry.merge(reason: :already_single_edge)
        elsif fit[:accepted]
          begin
            SketchUpBuilder.preflight_total_budget!(fit, tolerance_mm: 0.10)
          rescue StandardError => e
            skipped << entry.merge(reason: :total_error_budget_exceeded, detail: e.message)
            next
          end
          vertices = entry[:source_edges].flat_map { |e| [e.start, e.end] }.uniq
          accepted << entry.merge(fit: fit, source_vertices: vertices,
                                  source_vertex_positions: vertices.map { |v| Geom::Point3d.new(v.position) })
        else
          skipped << entry.merge(reason: fit[:reason], diagnostic_index: fit[:index],
                                 diagnostic_value_mm: fit[:deviation_mm], diagnostic_detail: fit[:detail],
                                 projection_diagnostic: fit[:projection_diagnostic])
        end
      end
      if accepted.empty?
        histogram = skipped.group_by { |s| s[:reason] }.map { |k,v| "#{k}: #{v.length}" }.join("\n")
        projected = skipped.count do |entry|
          diag = entry[:projection_diagnostic]
          diag && diag[:kind] == :possible_flattened_ellipse
        end
        warning = projected > 0 ? "\n#{projected} ellipse-like XY loop(s): historical 3D radius UNKNOWN." : ''
        UI.messagebox("No curves passed the strict 0.10mm certification.\n#{histogram}#{warning}")
        return
      end
      model.select_tool(PreviewTool.new(model, accepted, skipped, 0.10, initial_selection: selected))
    rescue StandardError => e
      UI.messagebox("LTA preview failed: #{e.class}: #{e.message}")
    end
  end
end
