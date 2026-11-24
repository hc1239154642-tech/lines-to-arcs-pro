# frozen_string_literal: true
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
        UI.messagebox('Vector PDF import: return to the model root before conversion.')
        return false
      end
      pdf=UI.openpanel('Select vector PDF', '', 'PDF Files|*.pdf||')
      return false unless pdf && !pdf.empty?
      page_selection=UI.inputbox(['PDF page number (1-based)'],[1],'LTA-011 — Vector PDF Page')
      return false unless page_selection
      page=Integer(page_selection[0])
      raise ArgumentError,'page number must be positive' if page < 1
      data=extract_pdf(pdf,page)
      mode_answer=UI.inputbox(['Calibration mode'],['Page width (mm)'],
        ['Page width (mm)|Two known PDF points (mm)|PDF points only (UNCALIBRATED)'],
        'LTA-011 — Vector Scale')
      return false unless mode_answer
      mode=mode_answer[0].to_s
      cal=case mode
      when 'Page width (mm)'
        default=data['page_width_pt']*25.4/72.0
        vals=UI.inputbox(['Actual page width (mm)', 'Reference uncertainty (mm, blank = unknown)'],
                         [default.round(4),''],'LTA-011 — Page Width')
        return false unless vals
        VectorPaths.calibration(data,mode: :page_width_mm,page_width_mm: vals[0], uncertainty_mm:vals[1])
      when 'Two known PDF points (mm)'
        vals=UI.inputbox(['A X (PDF pt)','A Y (PDF pt)','B X (PDF pt)','B Y (PDF pt)',
          'Known distance (mm)','Reference uncertainty (mm, blank = unknown)'],
          [0,0,data['page_width_pt'],0,200,''],'LTA-011 — Two Points')
        return false unless vals
        VectorPaths.calibration(data,mode: :two_point_mm,point_a:[vals[0],vals[1]],
          point_b:[vals[2],vals[3]],reference_distance_mm:vals[4],uncertainty_mm:vals[5])
      when 'PDF points only (UNCALIBRATED)'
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
      UI.messagebox("LTA-011 PDF import rejected without changing model:\n#{e.class}: #{e.message}")
      false
    end
  end

  class VectorPDFPreviewTool
    DISPLAY_POINTS_PER_STROKE = 800
    def initialize(model,entities,pdf,page,data,cal,records,snapshot,root_ids)
      @model,@entities,@pdf,@page,@data,@cal,@records,@snapshot,@root_ids=
        model,entities,pdf,page,data,cal,records,snapshot,root_ids
      @done=false
      @draw=records.map do |r|
        raw=r[:points]
        raw=sample_for_display(raw,DISPLAY_POINTS_PER_STROKE)
        raw.map { |p| Geom::Point3d.new(p[0].mm,p[1].mm,p[2].mm) }
      end
    end

    def activate
      Sketchup.status_text="LTA-011 Vector PDF TEST: #{@records.size} paths. BLUE=certified math fit; ORANGE=source-preserving curve. Enter/click to commit; Esc to cancel."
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
      GeometryIntegrity.verify_preview!(@snapshot)
    end
    def verify_root_after!(group)
      expected=(@root_ids+[GeometryIntegrity.identity(group)]).sort
      raise 'unexpected root model mutation' unless @entities.map { |e| GeometryIntegrity.identity(e) }.sort==expected
      GeometryIntegrity.verify_preview!(@snapshot)
    end
    def confirm_warning
      arcs=@records.count { |r| r[:fit][:accepted] && [:arc,:closed_circle].include?(r[:fit][:model_type]) }
      lines=@records.count { |r| r[:fit][:accepted] && r[:fit][:model_type]==:line }
      fallback=@records.size-arcs-lines
      physical=@cal['physically_calibrated'] ? 'REFERENCE mm scale' : 'UNCALIBRATED drawing units'
      UI.messagebox("Vector PDF page #{@page}: #{@records.size} stroked paths.\n" \
        "Native arc/circle: #{arcs}, line: #{lines}, sampled Bezier/polyline fallback: #{fallback}.\n" \
        "Scale: #{physical}; uncertainty may remain UNKNOWN.\n" \
        "Fill-only paths skipped: #{@data['skipped_fill_only_paths']}.\n" \
        "A blue preview certifies ONLY vector-to-output math, not the source drawing's real-world dimensions.\n" \
        "Generate an isolated group with source metadata?",MB_YESNO)==IDYES
    end
    def commit
      return false if @done
      begin
        verify_root_before!
      rescue StandardError => e
        UI.messagebox("LTA-011 preview invalidated: #{e.message}")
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
        UI.messagebox("LTA-011 before-commit validation failed: #{e.message}")
        cancel
        return false
      end
      @done=true
      began=false
      committed=false
      begin
        began=@model.start_operation('LTA-011 Vector PDF Import TEST',true)
        raise 'cannot start SketchUp transaction' unless began
        verify_root_before!
        group=@entities.add_group
        group.name="LTA Vector: #{File.basename(@pdf)} pages #{@page}"
        dict='LinesToArcs3 VectorImport'
        group.set_attribute(dict,'source_filename',File.basename(@pdf))
        group.set_attribute(dict,'source_format',@data['source_format'] || 'pdf')
        group.set_attribute(dict,'selected_pages_json',JSON.generate(@data['selected_pages'] || [@page]))
        group.set_attribute(dict,'excluded_by_filter_count',@data['excluded_by_filter_count'] || 0)
        group.set_attribute(dict,'ignored_non_curve_entities_json',JSON.generate(@data['ignored_non_curve_entities'] || {}))
        group.set_attribute(dict,'manual_exclusions_json',JSON.generate(@data['manual_exclusions'] || []))
        group.set_attribute(dict,'junction_decisions_json',JSON.generate(@data['junction_decisions'] || {}))
        group.set_attribute(dict,'manual_topology_edits_json',JSON.generate(@data['manual_topology_edits'] || []))
        group.set_attribute(dict,'topology_review_json',JSON.generate(@data['topology_review'] || {}))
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
          stroke.name="Vector stroke #{i+1} page #{r[:source_page] || @page}: #{native ? fit[:model_type] : 'sampled source curve'}"
          movement=r.fetch(:manual_topology_displacement_mm,0.0)
          flatness=r[:vector_flatness_bound_mm]
          raise 'invalid post-edit source/error bound' unless
            movement.is_a?(Numeric) && movement.finite? && movement>=0 &&
            flatness.is_a?(Numeric) && flatness.finite? && flatness>=0 &&
            movement+flatness<=VectorPaths::TOTAL_TOLERANCE_MM+1.0e-10
          if native
            available=VectorPaths::TOTAL_TOLERANCE_MM-flatness-movement
            raise 'post-edit native geometry has no remaining error budget' if available<=0
            created=SketchUpBuilder.create(stroke.entities,fit,tolerance_mm:available)
          else
            pts=r[:points].map { |p| Geom::Point3d.new(p[0].mm,p[1].mm,p[2].mm) }
            created=stroke.entities.add_curve(pts)
            verify_fallback_edges!(created,pts)
          end
          raise "missing PDF geometry output at stroke #{i+1}" unless created && !created.empty? && created.all?(&:valid?)
          if defined?(Sketchup::Face)
            stroke.entities.grep(Sketchup::Face).each(&:erase!)
            raise 'unexpected output Face / edge destruction' unless created.all?(&:valid?) && stroke.entities.grep(Sketchup::Face).empty?
          end
          assert_native_result!(created,fit) if native
          stroke.set_attribute(dict,'source_path',r[:source_path])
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
                             flatness + movement
                           end
          raise 'post-edit geometry bound exceeds 0.10mm' if geometry_bound &&
            geometry_bound>VectorPaths::TOTAL_TOLERANCE_MM+1.0e-10
          stroke.set_attribute(dict,'total_vector_output_bound_mm',geometry_bound) unless geometry_bound.nil?
          certificate = PrecisionCertificate.build(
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
        UI.messagebox("LTA-011: #{@records.size} paths, #{generated} edges generated in one independent group. Physical source accuracy remains UNVERIFIED.")
      rescue StandardError => e
        @model.abort_operation if began && !committed
        UI.messagebox("LTA-011 transaction aborted: #{e.class}: #{e.message}")
      ensure
        @model.select_tool(nil)
      end
      committed
    end
    private
    # Fail closed if an accepted native arc was downgraded to a plain Curve
    # after creation, e.g. by a host-side merge or Face cleanup.
    def assert_native_result!(edges,fit)
      case fit[:model_type]
      when :arc,:closed_circle
        raise 'expected native ArcCurve, got zero Edges' if edges.empty?
        curve=edges.first.respond_to?(:curve) ? edges.first.curve : nil
        raise 'accepted PDF arc has no native ArcCurve' unless curve.is_a?(Sketchup::ArcCurve)
        raise 'not all returned edges belong to same native ArcCurve' unless edges.all? { |e| e.respond_to?(:curve) && e.curve.equal?(curve) }
      when :line
        raise 'PDF line failed to produce exactly one Edge' unless edges.size==1 && edges.first.is_a?(Sketchup::Edge)
      else
        raise 'unexpected native curve classification'
      end
      true
    end
    def verify_fallback_edges!(edges,points)
      raise 'fallback lost PDF segment(s)' unless edges.is_a?(Array) && edges.size==points.size-1
      edges.each_with_index do |edge,i|
        a,b=edge.start.position,edge.end.position
        startp,endp=points[i],points[i+1]
        eps=1e-7.mm
        good=(a.distance(startp)<=eps && b.distance(endp)<=eps) || (a.distance(endp)<=eps && b.distance(startp)<=eps)
        raise "PDF fallback geometry mismatch segment #{i+1}" unless good
      end
      true
    end
    def sample_for_display(arr,max)
      return arr if arr.length<=max
      last=arr.length-1
      (0...max).map { |i| arr[(i*last.to_f/(max-1)).round] }
    end
  end
end
