# frozen_string_literal: true
require 'json'
require 'digest'
require_relative 'topology_review'

module LinesToArcs3
  # Shared, read-only topology review contract for Vector Import and
  # imported Group/Component recovery. It never welds or edits model geometry.
  module TopologyReviewSession
    module_function

    SCHEMA = 'lta-topology-review-session-v1'.freeze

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

    def fingerprint(records)
      Digest::SHA256.hexdigest(JSON.generate(normalized_records(records)))
    end

    def capture(records, source:)
      normalized=normalized_records(records)
      digest=Digest::SHA256.hexdigest(JSON.generate(normalized))
      base={schema:SCHEMA,source:source.to_s,input_sha256:digest,
            record_count:normalized.length,decisions:[]}
      return base.merge(status: :empty,issues:[],complete:true) if normalized.empty?

      all_points=normalized.flat_map { |record| record[:points] }
      z_values=all_points.map { |point| point[2] }
      planar=z_values.all? { |z| (z-z_values.first).abs<=TopologyReview::EPS }
      unless planar
        return base.merge(status: :not_applicable_3d,issues:[],complete:false,
          detail:'Shared topology review currently certifies horizontal planar contacts only; 3D fitting/recovery remains separate.')
      end

      analysis_records=normalized.map do |record|
        {points:record[:points],closed:record[:closed]}
      end
      analysis=TopologyReview.analyze(analysis_records)
      issues=analysis.fetch(:issues).map do |issue|
        stable={type:issue[:type].to_s,stroke_a:issue[:stroke_a],
          stroke_b:issue[:stroke_b],segment_a:issue[:segment_a],
          segment_b:issue[:segment_b],distance_mm:issue[:distance_mm]}
        id=Digest::SHA256.hexdigest(JSON.generate([digest,stable]))[0,20]
        stable.merge(issue_id:id)
      end
      base.merge(status: :reviewed,issues:issues,counts:analysis[:counts],
        segment_count:analysis[:segment_count],
        requires_explicit_review:analysis[:requires_explicit_review],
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

    def approved_issue!(session, issue_id)
      id=issue_id.to_s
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
      when :not_applicable_3d
        '拓扑复核：当前输入为非水平共面几何，未执行平面拓扑判定；不改变 3D 曲线处理。'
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
end
