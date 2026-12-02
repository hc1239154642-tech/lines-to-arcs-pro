# frozen_string_literal: true
require_relative 'chinese'
# LTA-011 diagnostics: explicit user-triggered, read-only JSON export.
# No file paths, model geometry, source document contents or system username.
require 'json'
require 'digest'
require 'time'
require_relative '../lib/lines_to_arcs3/precision_certificate'

module LinesToArcs3
  module VectorDiagnostics
    module_function
    VERSION = 'lta011-p1-logexport-1'
    MAX_EVENTS = 200
    MAX_STROKES = 500

    def reset!(source: nil, pages: nil, filters: nil)
      @report = {
        'schema' => 'lta-vector-diagnostic-v1', 'logger_version' => VERSION,
        'created_utc' => Time.now.utc.iso8601, 'stage' => 'source_selected',
        'source' => { 'format' => File.extname(source.to_s).downcase.sub('.', ''),
                      'path' => '[REDACTED]', 'file_sha256' => nil },
        'requested_pages' => pages.to_s[0, 80],
        'filters' => { 'layers' => Array(filters && filters[:layers]).map(&:to_s).join(',')[0, 200],
                       'colors' => Array(filters && filters[:colors]).map(&:to_s).join(',')[0, 200] },
        'calibration' => {}, 'strokes' => [], 'events' => [],
        'host' => { 'sketchup_version' => sketchup_version, 'real_host_verified' => false },
        'physical_source_accuracy_certified' => false
      }
      mark('source_selected')
    end

    def sketchup_version
      defined?(Sketchup) && Sketchup.respond_to?(:version) ? Sketchup.version.to_s[0, 80] : 'unknown'
    rescue StandardError
      'unknown'
    end

    def scrub(value)
      text = value.to_s[0, 400]
      text = text.gsub(%r{(?:[A-Za-z]:[\\/]|/)(?:[^\s:'\"]+[\\/])+[^\s:'\"]+}, '[PATH REDACTED]')
      text.gsub(/(?:C:\\Users\\|\/home\/)[^\s\\\/]+/i, '[USER REDACTED]')
    end

    def mark(code, **details)
      @report ||= nil
      return false unless @report
      data = { 'event' => code.to_s[0, 80], 'utc' => Time.now.utc.iso8601 }
      details.each { |k, v| data[k.to_s] = v.is_a?(Numeric) || v == true || v == false || v.nil? ? v : scrub(v) }
      @report['events'] << data if @report['events'].length < MAX_EVENTS
      @report['stage'] = code.to_s
      true
    end

    def extraction!(data, calibration, records)
      return false unless @report
      @report['source']['file_sha256'] = data['pdf_sha256'].to_s[0, 64]
      @report['source']['format'] = data['source_format'].to_s[0, 16]
      @report['selected_pages'] = Array(data['selected_pages']).first(20)
      @report['excluded_by_filter_count'] = Integer(data['excluded_by_filter_count'] || 0)
      @report['calibration'] = {
        'mode' => calibration['mode'].to_s, 'units' => calibration['units'].to_s,
        'scale_mm_per_source_unit' => calibration['mm_per_pt'],
        'scale_uncertainty_mm' => calibration['scale_uncertainty_mm'],
        'physically_calibrated' => calibration['physically_calibrated'] == true
      }
      @report['strokes'] = records.first(MAX_STROKES).each_with_index.map do |r, i|
        fit = r[:fit] || {}
        movement=r.fetch(:manual_topology_displacement_mm,0.0)
        digital_bound = if fit[:accepted] == true
                          r[:fit_output_bound_mm] && r[:vector_flatness_bound_mm] ?
                            r[:fit_output_bound_mm] + r[:vector_flatness_bound_mm] + movement : nil
                        else
                          r[:vector_flatness_bound_mm] && r[:vector_flatness_bound_mm] + movement
                        end
        precision = PrecisionCertificate.build(
          stage_bounds_mm: {discretization: r[:vector_flatness_bound_mm], topology: movement,
                            fitting: fit[:accepted] ? PrecisionStandard.fitting_bound_mm(fit) : 0.0},
          calibration: calibration, points_mm: r.fetch(:points), geometry_bound_mm: digital_bound,
          source_kind: :vector
        )
        { 'index' => i + 1, 'page' => r[:source_page], 'layer' => r[:source_layer].to_s[0, 90],
          'color_hex' => r[:source_color_hex].to_s[0, 12], 'source_path' => r[:source_path],
          'source_subpath' => r[:subpath], 'point_count' => Array(r[:points]).length,
          'accepted' => fit[:accepted] == true, 'model_type' => fit[:model_type].to_s,
          'reason' => fit[:reason].to_s, 'vector_flatness_bound_mm' => r[:vector_flatness_bound_mm],
          'output_bound_mm' => r[:fit_output_bound_mm],
          'manual_topology_displacement_mm' => movement,
          'manual_recertified' => r[:manual_recertified]==true,
          'reference_scale_error_bound_mm' => precision['reference_scale_error_bound_mm'],
          'known_combined_error_bound_mm' => precision['known_combined_error_bound_mm'],
          'geometry_only_gate_passed' => precision['geometry_gate_passed'],
          'pipeline_budget' => precision['pipeline_budget'],
          'known_combined_gate_passed' => precision['known_combined_gate_passed'],
          'physical_total_error_certified' => false }
      end
      mark('preview_ready', strokes: records.length)
    end

    # No source coordinates or absolute paths are exported by topology review.
    def topology!(analysis, edits: [])
      return false unless @report
      issue_list=Array(analysis[:issues]).map do |issue|
        {'type'=>issue[:type].to_s, 'stroke_a'=>issue[:stroke_a].to_i+1,
         'stroke_b'=>issue[:stroke_b].to_i+1,
         'segment_a'=>issue[:segment_a], 'segment_b'=>issue[:segment_b],
         'gap_mm'=>issue[:distance_mm]}
      end
      @report['topology']={
        'review_complete'=>analysis[:complete]==true,
        'segment_count'=>analysis[:segment_count],
        'issue_counts'=>analysis[:counts],
        'issues'=>issue_list,
        'separate_groups_not_welded'=>true,
        'manual_edits'=>Array(edits).map do |e|
          {'stroke_from'=>e[:stroke_from], 'stroke_to'=>e[:stroke_to],
           'side_from'=>e[:side_from], 'side_to'=>e[:side_to],
           'movement_mm'=>e[:movement_mm],
           'maximum_original_displacement_mm'=>e[:maximum_original_displacement_mm],
           'refit_model_type'=>e[:refit_model_type],
           'refit_accepted'=>e[:refit_accepted],
           'physical_connection_certified'=>false}
        end
      }
      mark('topology_review',segments:analysis[:segment_count],issues:issue_list.size,manual_edits:Array(edits).size)
      true
    end

    def junctions!(snapshot)
      return false unless @report
      # The snapshot contains only event IDs, path indices and explicit choices.
      # It never contains original coordinates or filesystem paths.
      @report['junction_review']=JSON.parse(JSON.generate(snapshot))
      mark('junction_review',issues:Array(snapshot[:issues]).length)
      true
    end

    def decision!(index, choice)
      return unless @report
      record = @report['strokes'][index]
      record['manual_choice'] = choice.to_s if record
      mark('manual_choice', index: index + 1, choice: choice)
    end

    def report
      @report ? Marshal.load(Marshal.dump(@report)) : { 'schema' => 'lta-vector-diagnostic-v1', 'stage' => 'no_session', 'events' => [] }
    end

    def export_dialog
      if @report.nil?
        UI.messagebox('暂无矢量诊断记录，请先导入矢量文件。')
        return false
      end
      destination = UI.savepanel('导出矢量诊断日志（JSON）', '', 'LTA011_diagnostic.json')
      return false if destination.nil? || destination.to_s.empty?
      raise ArgumentError, 'diagnostic export requires .json' unless File.extname(destination).downcase == '.json'
      export!(destination)
      UI.messagebox('已导出诊断 JSON，日志不含源文件路径或图纸坐标。')
      true
    rescue StandardError => e
      UI.messagebox("诊断日志导出失败。 #{Chinese.error(e, detail: scrub(e.message))}")
      false
    end

    def export!(path)
      raise 'no diagnostic session' unless @report
      # Never include the destination itself in the export; write atomically in target dir.
      temp = File.join(File.dirname(path), ".lta011-log-#{Process.pid}-#{Thread.current.object_id}.tmp")
      begin
        File.open(temp, 'w:UTF-8') { |f| f.write(JSON.pretty_generate(@report)); f.write("\n"); f.flush; f.fsync }
        File.rename(temp, path)
      ensure
        File.delete(temp) if File.file?(temp)
      end
      true
    end
  end
end
