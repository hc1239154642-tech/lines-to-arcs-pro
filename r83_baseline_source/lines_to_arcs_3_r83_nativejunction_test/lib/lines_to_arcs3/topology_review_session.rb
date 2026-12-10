# frozen_string_literal: true
require_relative 'precision_standard'
require 'json'
require 'digest'
# R8 TEST: manual endpoint-to-endpoint alignment with immutable source baseline.
# Does NOT weld across isolated SketchUp Groups or silently close T-junctions.
require_relative 'topology_review'
require_relative 'topology_review_3d'
require_relative 'hybrid_engine'
require_relative 'vector_paths'

module LinesToArcs3
  class TopologyReviewSession
    SCHEMA = 'lta-topology-review-session-v1'.freeze

    class << self
      def source_identity(record)
        handles=Array(record[:source_entity_handles]).map(&:to_s).reject(&:empty?).uniq.sort
        edge_ids=Array(record[:source_edges]).filter_map do |edge|
          edge.persistent_id if edge.respond_to?(:persistent_id)
        end.map(&:to_i).sort
        entity_types=Array(record[:source_entity_types]).map(&:to_s).reject(&:empty?).uniq.sort
        segment_indices=Array(record[:source_entity_segment_indices]).map { |value| Integer(value) }
        {source_path:record[:source_path],source_page:record[:source_page],
         source_subpath:record[:subpath],source_handle:record[:source_handle],
         source_entity_handles:handles,source_entity_types:entity_types,
         source_entity_segment_indices:segment_indices,
         source_edge_persistent_ids:edge_ids}
      end

      def normalized_records(records)
        raise ArgumentError,'topology session records must be an Array' unless records.is_a?(Array)
        records.map do |record|
          raise ArgumentError,'topology session record must be a Hash' unless record.is_a?(Hash)
          points=record.fetch(:points).map { |point| TopologyReview.finite_point!(point) }
          raise ArgumentError,'topology session stroke needs at least two points' if points.length<2
          {points:points,closed:record[:closed]==true || record[:topology]==:closed,
           source:source_identity(record)}
        end
      end

      def planar?(records)
        normalized=normalized_records(records)
        return false if normalized.empty?
        z_values=normalized.flat_map { |record| record[:points].map { |point| point[2] } }
        z_values.all? { |z| (z-z_values.first).abs<=TopologyReview::EPS }
      end

      def analysis(records)
        normalized=normalized_records(records)
        raise ArgumentError,'topology analysis requires at least one stroke' if normalized.empty?
        analysis_records=normalized.map do |record|
          {points:record[:points],closed:record[:closed]}
        end
        if planar?(records)
          TopologyReview.analyze(analysis_records)
        else
          TopologyReview3D.analyze(analysis_records)
        end
      end

      def fingerprint(records)
        Digest::SHA256.hexdigest(JSON.generate(normalized_records(records)))
      end

      # Defer the entire neighborhood of each unresolved contact. Expanded
      # source bounds include the maximum possible output displacement, so a
      # fit cannot create a new contact with geometry deferred by this plan.
      def deferred_recovery_indices(records, unresolved, tolerance_mm:)
        deferred = unresolved.flat_map { |issue| issue.values_at(:stroke_a, :stroke_b) }.uniq
        return deferred if deferred.empty?
        padding = tolerance_mm + PrecisionStandard::JUNCTION_SEARCH_MM
        bounds = normalized_records(records).map do |record|
          record.fetch(:points).transpose.map { |axis| axis.minmax }
        end
        remaining = bounds.each_index.to_a - deferred
        cursor = 0
        while cursor < deferred.length
          left = bounds.fetch(deferred[cursor])
          adjacent, remaining = remaining.partition do |index|
            left.zip(bounds.fetch(index)).all? do |(low, high), (other_low, other_high)|
              low - 2 * padding <= other_high && other_low - 2 * padding <= high
            end
          end
          deferred.concat(adjacent)
          cursor += 1
        end
        deferred.sort
      end

      def capture(records, source:)
        normalized=normalized_records(records)
        digest=Digest::SHA256.hexdigest(JSON.generate(normalized))
        base={schema:SCHEMA,source:source.to_s,input_sha256:digest,
              record_count:normalized.length,decisions:[]}
        return base.merge(status: :empty,issues:[],complete:false,
          detail:'No valid strokes were supplied for topology review.') if normalized.empty?

        analysis=analysis(records)
        spatial=analysis[:status]==:reviewed_3d
        stroke_ids=normalized.map do |record|
          Digest::SHA256.hexdigest(JSON.generate(record))
        end
        issues=analysis.fetch(:issues).map do |issue|
          a=issue.fetch(:stroke_a);b=issue.fetch(:stroke_b)
          stable={type:issue[:type].to_s,stroke_a:a,stroke_b:b,
            segment_a:issue[:segment_a],segment_b:issue[:segment_b],
            endpoint_a:issue[:endpoint_a],endpoint_b:issue[:endpoint_b],
            parameter_a:issue[:parameter_a],parameter_b:issue[:parameter_b],
            segment_a_indices:issue[:segment_a_indices],
            segment_b_indices:issue[:segment_b_indices],
            related_segment_pairs:issue[:related_segment_pairs],
            point_mm:issue[:point_mm],distance_mm:issue[:distance_mm]}
          pair=[
            [stroke_ids.fetch(a),issue[:segment_a],issue[:endpoint_a],issue[:parameter_a]],
            [stroke_ids.fetch(b),issue[:segment_b],issue[:endpoint_b],issue[:parameter_b]]
          ]
          id=Digest::SHA256.hexdigest(JSON.generate([stable[:type],pair,stable[:point_mm],stable[:distance_mm]]))[0,20]
          stable.merge(issue_id:id)
        end
        base.merge(status:spatial ? :reviewed_3d : :reviewed,issues:issues,
          counts:analysis[:counts],segment_count:analysis[:segment_count],
          requires_explicit_review:analysis[:requires_explicit_review],
          coordinate_space:spatial ? 'world_mm_3d' : 'world_mm_xy',
          native_connection_supported:!spatial,
          group_geometry_welded:false,complete:analysis[:complete])
      rescue StandardError => e
        base ||= {schema:SCHEMA,source:source.to_s,decisions:[]}
        base.merge(status: :blocked,issues:[],complete:false,
          detail:"#{e.class}: #{e.message}")
      end

      def approve(session, issue_ids, actor: 'user')
        raise ArgumentError,'topology session is not completely reviewed' unless session[:complete] && session[:status]==:reviewed
        ids=Array(issue_ids).map(&:to_s).uniq
        known=Array(session[:issues]).map { |issue| issue[:issue_id] }
        unknown=ids-known
        raise ArgumentError,"unknown topology issue IDs: #{unknown.join(',')}" unless unknown.empty?
        decisions=Array(session[:decisions]).reject { |item| ids.include?(item[:issue_id]) }
        ids.each do |id|
          decisions << {issue_id:id,decision:'explicitly_approved_for_followup',
            actor:actor.to_s,geometry_changed:false}
        end
        session.merge(decisions:decisions)
      end

      def keep_separate(session, issue_ids, actor: 'user')
        unless session[:complete] && [:reviewed,:reviewed_3d].include?(session[:status])
          raise ArgumentError,'topology session is not completely reviewed'
        end
        ids=Array(issue_ids).map(&:to_s).uniq
        known=Array(session[:issues]).map { |issue| issue[:issue_id] }
        unknown=ids-known
        raise ArgumentError,"unknown topology issue IDs: #{unknown.join(',')}" unless unknown.empty?
        decisions=Array(session[:decisions]).reject { |item| ids.include?(item[:issue_id]) }
        ids.each do |id|
          decisions << {issue_id:id,decision:'keep_separate',
            actor:actor.to_s,geometry_changed:false}
        end
        session.merge(decisions:decisions)
      end

      # Reapply explicit human decisions after a preview is rebased onto the
      # exact selected stroke set. Stable issue IDs survive exclusion of unrelated
      # strokes; silently dropping KEEP SEPARATE here would make reviewed native
      # connections fail closed at the final graph preflight.
      def apply_decisions(session, decisions, actor: 'user')
        rows=if decisions.is_a?(Hash)
          decisions[:issues] || decisions['issues']
        else
          decisions
        end
        raise ArgumentError,'topology decisions must be an Array or issue snapshot' unless rows.is_a?(Array)
        choices={}
        rows.each do |item|
          raise ArgumentError,'topology decision row must be a Hash' unless item.is_a?(Hash)
          id=(item[:issue_id] || item['issue_id']).to_s
          choice=(item[:choice] || item['choice']).to_s
          next if choice.empty? || choice=='undecided'
          raise ArgumentError,'topology decision is missing a stable issue ID' if id.empty?
          raise ArgumentError,'unknown topology decision choice' unless ['connect','keep_separate'].include?(choice)
          if choices.key?(id) && choices[id]!=choice
            raise ArgumentError,"conflicting topology decisions for issue #{id}"
          end
          choices[id]=choice
        end
        keep_ids=choices.select { |_id,choice| choice=='keep_separate' }.keys
        connect_ids=choices.select { |_id,choice| choice=='connect' }.keys
        result=session
        result=keep_separate(result,keep_ids,actor:actor) unless keep_ids.empty?
        result=approve(result,connect_ids,actor:actor) unless connect_ids.empty?
        result
      end

      def approved_issue!(session, issue_id)
        id=issue_id.to_s
        raise ArgumentError,'native approval is not available for 3D spatial review' unless session[:status]==:reviewed
        issue=Array(session[:issues]).find { |item| item[:issue_id].to_s==id }
        raise ArgumentError,'unknown topology issue ID' unless issue
        approved=Array(session[:decisions]).any? do |decision|
          decision[:issue_id].to_s==id &&
            decision[:decision]=='explicitly_approved_for_followup' &&
            decision[:geometry_changed]==false
        end
        raise ArgumentError,'topology issue has no explicit approval decision' unless approved
        issue.merge(id:id)
      end

      def verify!(session, records)
        actual=fingerprint(records)
        raise ArgumentError,'topology review session is stale; source geometry changed after preview' unless
          actual==session.fetch(:input_sha256)
        true
      end

      def summary(session)
        case session[:status]
        when :reviewed
          count=Array(session[:issues]).length
          count.zero? ? '拓扑复核：未发现跨笔画交叉或端点间隙；未自动焊接。' :
            "拓扑复核：发现 #{count} 处交叉/接触/端点间隙；未自动焊接，须独立确认。"
        when :reviewed_3d
          count=Array(session[:issues]).length
          count.zero? ? '三维空间拓扑复核完成：未发现精确空间接触或端点间隙；仅分类，不自动焊接。' :
            "三维空间拓扑复核：发现 #{count} 处空间交叉/接触/端点间隙/重叠；仅分类，禁止自动焊接。"
        when :not_applicable_3d
          '拓扑复核：三维空间复核不适用，未生成连接结论。'
        when :blocked
          "拓扑复核未完成：#{session[:detail]}；不生成拓扑连接结论。"
        else
          '拓扑复核：没有可审查的有效笔画。'
        end
      end

      def report(session)
        JSON.parse(JSON.generate(session))
      end
    end

    MAX_SNAP_MM = PrecisionStandard::SNAP_CEILING_MM
    attr_reader :records
    def edits
      @edits.map(&:dup).freeze
    end

    def initialize(records)
      raise ArgumentError, 'R8 requires at least one stroke' unless records.is_a?(Array) && !records.empty?
      @baseline = clone_records(records)
      @baseline.each do |r|
        r[:points].each(&:freeze)
        r[:points].freeze
        r[:fit].freeze
        r.freeze
      end
      @baseline.freeze
      @records = clone_records(records)
      @history = []
      @edits = []
      self.class.analysis(@records)
    end

    def clone_records(records)
      records.map do |r|
        copy=r.dup
        copy[:points]=r.fetch(:points).map { |p| p.dup }
        copy[:fit]=r.fetch(:fit).dup
        copy
      end
    end

    def issues
      self.class.analysis(@records)
    end

    def side_index(record, side)
      raise ArgumentError, 'manual join supports only open strokes' if record[:closed] == true ||
        TopologyReview.length(record[:points].first, record[:points].last) <= TopologyReview::EPS
      case side.to_s.downcase
      when 'start','s' then 0
      when 'end','e' then record[:points].length-1
      else raise ArgumentError, 'endpoint must be START or END'
      end
    end

    def displacement_from_source(stroke, points)
      originals=@baseline.fetch(stroke)[:points]
      raise ArgumentError, 'source point count mutated' unless points.length==originals.length
      points.each_with_index.map { |p,i| TopologyReview.length(p,originals[i]) }.max
    end

    def recertify!(record)
      bound=record[:vector_flatness_bound_mm]
      raise ArgumentError,'unknown source flatness error bound' unless bound.is_a?(Numeric) && bound.finite? && bound>=0
      adjustment=record.fetch(:manual_topology_displacement_mm,0.0)
      raise ArgumentError,'nonfinite or negative manual displacement' unless adjustment.is_a?(Numeric) && adjustment.finite? && adjustment>=0
      budget=PrecisionStandard::LIMIT_MM - PrecisionStandard.sum_mm(bound, adjustment)
      raise ArgumentError,format('edited stroke exceeds 0.10 mm source-to-output budget: %.9f mm',bound+adjustment) if budget < 0
      engine=HybridEngine.new(tolerance_mm:VectorPaths::TOTAL_TOLERANCE_MM,
                              plane_tolerance_mm:VectorPaths::TOTAL_TOLERANCE_MM,
                              enable_helix:false,enable_spline:false)
      candidate=engine.fit(record[:points],allow_composite:false)
      if candidate[:accepted] && [:line,:arc,:closed_circle].include?(candidate[:model_type]) && budget>0
        begin
          # R8 preview refit must pass the same tessellation budget as actual
          # SketchUpBuilder.create at commit. Do not use a Math fit alone.
          native_bound=SketchUpBuilder.preflight_total_budget!(candidate,tolerance_mm:budget)
          record[:fit]=candidate
          record[:fit_output_bound_mm]=native_bound
        rescue StandardError
          record[:fit]={accepted:false,reason: :manual_fit_exceeds_remaining_budget}
          record.delete(:fit_output_bound_mm)
        end
      else
        record[:fit]={accepted:false,reason: :manual_source_polyline}
        record.delete(:fit_output_bound_mm)
      end
      record[:manual_recertified]=true
      record
    end

    def snap!(from_stroke:,from_side:,to_stroke:,to_side:,max_snap_mm:MAX_SNAP_MM)
      from_stroke=Integer(from_stroke)
      to_stroke=Integer(to_stroke)
      raise ArgumentError,'source and target stroke must differ' if from_stroke==to_stroke
      raise ArgumentError,'source index outside bounds' unless from_stroke.between?(0,@records.length-1)
      raise ArgumentError,'target index outside bounds' unless to_stroke.between?(0,@records.length-1)
      raise ArgumentError,'snap budget must be finite, >0 and <=0.10mm' unless max_snap_mm.is_a?(Numeric) &&
        max_snap_mm.finite? && max_snap_mm>0 && max_snap_mm<=MAX_SNAP_MM
      raise ArgumentError,'manual endpoint snap is currently limited to horizontal planar topology; 3D spatial review is classification-only' unless self.class.planar?(@records)
      source=@records[from_stroke]
      target=@records[to_stroke]
      src_index=side_index(source,from_side)
      tgt_index=side_index(target,to_side)
      a=TopologyReview.finite_point!(source[:points][src_index])
      b=TopologyReview.finite_point!(target[:points][tgt_index])
      d=TopologyReview.length(a,b)
      raise ArgumentError,'snap must move an endpoint by a nonzero distance' if d<=TopologyReview::EPS
      raise ArgumentError,format('manual snap %.7fmm exceeds %.7fmm ceiling',d,max_snap_mm) if d>max_snap_mm
      # Build a complete private candidate and check EVERY global topology pair,
      # including limits, before changing the active preview session.
      candidate=clone_records(@records)
      candidate[from_stroke][:points][src_index]=b.dup
      displaced=displacement_from_source(from_stroke,candidate[from_stroke][:points])
      raise ArgumentError,'cumulative movement from original source exceeds 0.10 mm' if displaced>MAX_SNAP_MM
      candidate[from_stroke][:manual_topology_displacement_mm]=displaced
      recertify!(candidate[from_stroke])
      issues=self.class.analysis(candidate)
      event={stroke_from:from_stroke+1,side_from:from_side.to_s.downcase,
             stroke_to:to_stroke+1,side_to:to_side.to_s.downcase,
             movement_mm:d.round(9),maximum_original_displacement_mm:displaced.round(9),
             refit_model_type:candidate[from_stroke][:fit][:model_type].to_s,
             refit_accepted:candidate[from_stroke][:fit][:accepted]==true,
             topology_issue_count:issues[:issues].length,
             physical_connection_certified:false}
      @history << clone_records(@records)
      @records=candidate
      @edits << event
      event.dup
    end

    def undo!
      return false if @history.empty?
      @records=@history.pop
      @edits.pop
      true
    end

    def edited?
      !@edits.empty?
    end

    def edits_for_export
      @edits.map(&:dup) # no source coordinates or file system paths
    end
  end
end
