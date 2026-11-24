# frozen_string_literal: true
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
      mode_result=UI.inputbox(['Scale mode'],['Page width (mm)'],
        ['Page width (mm)|Two known points (mm)|Declare source unit (explicit 1:1 assumption)|Source units only (UNVERIFIED)'],
        'LTA-011 P1 — Scale')
      return nil unless mode_result
      case mode_result[0]
      when 'Page width (mm)'
        suggested=data['suggested_page_width_mm']
        suggested = '' if suggested.nil? # DXF/SVG without physical units: user MUST supply scale
        values=UI.inputbox(['Drawing page/unit-bounds width (mm)','Scale uncertainty (mm; blank = UNKNOWN)'],
          [suggested == '' ? '' : suggested.round(5),''],'LTA-011 — Width Calibration')
        return nil unless values
        VectorPaths.calibration(data,mode: :page_width_mm,page_width_mm:values[0],uncertainty_mm:values[1])
      when 'Two known points (mm)'
        values=UI.inputbox(['A X (source units)','A Y (source units)','B X (source units)','B Y (source units)',
          'Known distance (mm)','Reference uncertainty (mm; blank = UNKNOWN)'],
          [0,0,data['page_width_pt'],0,'',''],'LTA-011 — Two-Point Calibration')
        return nil unless values
        VectorPaths.calibration(data,mode: :two_point_mm,point_a:[values[0],values[1]],point_b:[values[2],values[3]],
          reference_distance_mm:values[4],uncertainty_mm:values[5])
      when 'Declare source unit (explicit 1:1 assumption)'
        unit_result=UI.inputbox(
          ['One source coordinate unit equals','Reference uncertainty (mm; blank = UNKNOWN)'],
          ['Select unit',''],
          ['Select unit|mm|cm|m|inch|foot|PDF point|CSS pixel',''],
          'LTA-011 — Explicit Source Unit (does NOT infer plot scale)'
        )
        return nil unless unit_result
        unit={'mm'=>'mm','cm'=>'cm','m'=>'m','inch'=>'inch','foot'=>'foot',
              'PDF point'=>'pdf_pt','CSS pixel'=>'css_px'}[unit_result[0].to_s]
        VectorPaths.calibration(data,mode: :source_unit_mm,source_unit:unit,
                                uncertainty_mm:unit_result[1])
      when 'Source units only (UNVERIFIED)'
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
      source=UI.openpanel('Vector PDF / SVG / DXF', '', 'Vector Files|*.pdf;*.svg;*.dxf||')
      return false unless source && !source.empty?
      pages='1'
      if File.extname(source).downcase=='.pdf'
        answer=UI.inputbox(['PDF pages (e.g. 1,3-5; max 20, equal sizes)'],['1'],'LTA-011 P1 — Batch Pages')
        return false unless answer
        pages=answer[0].to_s.strip
      end
      filters=UI.inputbox(['Layer names (comma-separated; blank=all)','Stroke colors #RRGGBB (comma-separated; blank=all)'],
        ['',''],'LTA-011 P1 — Vector Filters')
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
      UI.messagebox("LTA-011 P1 import rejected without model changes:\n#{e.class}: #{e.message}")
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
      @junctions=JunctionDecisions.new(@topology)
      @issue_cursor=1
      VectorDiagnostics.topology!(@topology)
      VectorDiagnostics.junctions!(@junctions.snapshot)
    end
    def reset_junction_review_after_geometry_change!
      prior=@junctions.all.any? { |issue| issue[:choice]!=:undecided }
      @junctions.reset!(@topology)
      @issue_cursor=1
      VectorDiagnostics.junctions!(@junctions.snapshot)
      if prior
        UI.messagebox('R8.2 geometry changed: previous junction decisions invalidated. Please re-review each new issue.')
      end
    end
    def activate
      refresh_status
      @model.active_view.invalidate
    end
    def refresh_status
      return if @records.empty?
      rec=@records[@cursor]
      state=@excluded[@cursor] ? 'EXCLUDED by user' : (@fallback[@cursor] ? 'SOURCE POLYLINE (user)' : rec[:fit][:accepted] ? rec[:fit][:model_type] : 'SOURCE POLYLINE')
      counts=@topology[:counts]
      topostatus=counts.empty? ? 'no detected topology events' : counts.map { |k,v| "#{k}=#{v}" }.join(',')
      issue_label=@junctions.count>0 ? "Issue #{@issue_cursor}/#{@junctions.count}: #{@junctions.issue_at(@issue_cursor)[:choice]}" : 'no junction issue'
      Sketchup.status_text="LTA R8.2: #{@records.length} strokes | #{@cursor+1} #{state} | #{topostatus} | #{issue_label} | N/P issue, K keep, C request connect, B undo choice; J snap, U undo snap, T inspect, L log, Enter"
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
    end
    def onKeyDown(key,repeat,flags,view)
      case key
      when 76,108 # L: export diagnostics without touching model
        return VectorDiagnostics.export_dialog
      when 74,106 # J: explicit endpoint-to-endpoint alignment, never auto weld
        values=UI.inputbox(
          ['Move stroke index (1-based)','Move endpoint','Target stroke index (1-based)','Target endpoint'],
          [@cursor+1,'end',@cursor+1==@records.length ? 1 : @cursor+2,'start'],
          ['', 'start|end', '', 'start|end'],
          'R8 Manual Endpoint Alignment — max 0.10 mm; coordinates remain separate Groups'
        )
        return false unless values
        begin
          src=Integer(values[0])-1;dst=Integer(values[2])-1
          raise 'cannot snap an excluded path' if @excluded[src] || @excluded[dst]
          edit=@review.snap!(from_stroke:src,from_side:values[1],to_stroke:dst,to_side:values[3])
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
          UI.messagebox("R8 manual endpoint correction rejected. No SketchUp geometry changed: #{e.message}")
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
          "#{i[:id]} #{i[:type]} stroke #{i[:stroke_a]+1}/#{i[:stroke_b]+1} seg #{i[:segment_a]}/#{i[:segment_b]}: #{i[:choice]}"
        end
        UI.messagebox("R8.2 topology review, #{@junctions.count} issues: #{@topology[:counts]}.\n" \
                      "#{details.join("\n")}\n" \
                      "CONNECT is a request only; no native weld until R8.3 verified.")
      when 78,110 # N: next intersection
        @issue_cursor=@issue_cursor>=@junctions.count ? 1 : @issue_cursor+1 if @junctions.count>0
      when 80,112 # P: previous intersection
        @issue_cursor=@issue_cursor<=1 ? @junctions.count : @issue_cursor-1 if @junctions.count>0
      when 75,107,67,99 # K: explicitly separate / C: request connect
        begin
          choice=(key==75 || key==107) ? :keep_separate : :connect
          @junctions.choose!(@issue_cursor,choice)
          VectorDiagnostics.junctions!(@junctions.snapshot)
          VectorDiagnostics.mark('junction_decision',issue:@issue_cursor,choice:choice)
        rescue StandardError => e
          UI.messagebox("R8.2 decision rejected: #{e.message}")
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
      actual_arcs=@records.count { |r| r[:fit][:accepted] && [:arc,:closed_circle].include?(r[:fit][:model_type]) }
      omitted=Array(@data['manual_exclusions']).map { |entry| entry[:index] || entry['index'] }
      pages=Array(@data['selected_pages']).join(',')
      answer="Vector #{@data['source_format'].to_s.upcase} import. Pages: #{pages}. " \
        "#{retained}/#{@original_stroke_count || @records.length} stroked paths selected. " \
        "#{actual_arcs} native arc candidates.\n" \
        "Manual omissions (source unchanged): #{omitted.empty? ? 'NONE' : omitted.join(',')}. " \
        "Forced source-chain fallbacks: #{@forced_fallback_count || 0}.\n" \
        "Automatic filters excluded #{@data['excluded_by_filter_count'] || 0} source paths. " \
        "Ignored DXF non-text points: #{@data['ignored_non_curve_entities'] || {}}. " \
        "R8.2 topology event counts: #{@topology[:counts]}. " \
        "Human-reviewed issues: #{@data['junction_reviewed_count'] || 0}. " \
        "R8.3 CONNECT requires ONE eligible linear junction, exact same planar context, and real Vertex readback.\n" \
        "Manual endpoint alignments: #{@review.edits.size}; error-budget recertification mandatory.\n" \
        "Source geometric/physical accuracy NOT certified.\n" \
        "Create one independent group with separately grouped strokes?"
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
        UI.messagebox('No vector paths selected; nothing was changed.')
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
      topology_selected=TopologyReview.analyze(selected.map(&:first))
      @topology=topology_selected
      @data['manual_topology_edits']=@review.edits_for_export
      requests=@junctions.connect_requests
      @data['topology_review']={
        segment_count:topology_selected[:segment_count],
        counts:topology_selected[:counts],
        separate_groups_not_welded:true,
        native_requested_junctions:requests.length,
        selected_native_connection_limited_to_one_approved_linear_pair:true,
        manual_recertified: @review.edits.all? { |edit| edit[:physical_connection_certified] == false },
        human_acknowledgement_required:topology_selected[:requires_explicit_review]
      }
      VectorDiagnostics.topology!(topology_selected,edits:@review.edits_for_export)
      @records=selected.map do |record,index|
        if @fallback[index]
          copy=record.dup;copy[:fit]={accepted:false,reason: :user_forced_fallback}
          copy
        else
          record
        end
      end
      @draw=selected.map { |_,index|old_draw[index] }
      if requests.any?
        raise 'R8.3 TEST currently supports exactly ONE approved native junction per import' unless requests.length==1
        request=requests.first
        selected_original_indices=selected.map(&:last)
        indices=selected_original_indices.each_with_index.to_h
        assert_pair=[indices[request[:stroke_a]],indices[request[:stroke_b]]]
        raise 'R8.3 connect selection references excluded stroke' if assert_pair.any?(&:nil?)
        selected_issues=@junctions.all.filter_map do |item|
          next if indices[item[:stroke_a]].nil? || indices[item[:stroke_b]].nil?
          item.merge(stroke_a:indices[item[:stroke_a]],
                     stroke_b:indices[item[:stroke_b]])
        end
        selected_request=request.merge(stroke_a:assert_pair[0],stroke_b:assert_pair[1])
        @data['native_weld_plan']=R83NativeTopology.prepare(
          @records,selected_request,other_issues:selected_issues)
        @data['native_requested_junction_id']=request[:id]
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
      UI.messagebox("P1 preview commit rejected: #{e.class}: #{e.message}")
      false
    end
  end
end
