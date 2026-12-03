# frozen_string_literal: true
# Lines To Arcs 3.0.0-beta.12 R8.2 TEST
# One explicit human decision per detected vector issue. Identifiers are local
# to the current immutable preview topology, not persisted as SketchUp entity IDs.
module LinesToArcs3
  class JunctionDecisions
    CHOICES = [:keep_separate, :connect].freeze
    CONNECTABLE = [:crossing, :t_junction, :vertex_crossing, :vertex_t_junction, :aligned_endpoints_not_welded].freeze
    # Exact aligned endpoints are safe to keep separate by default. They remain
    # CONNECTABLE, but R83NativeTopology still requires an explicit approval
    # before any native weld is planned.
    REVIEW_REQUIRED = [:crossing, :t_junction, :vertex_crossing, :vertex_t_junction, :self_intersection,
                       :collinear_overlap, :endpoint_gap,
                       :spatial_crossing, :spatial_t_junction,
                       :spatial_vertex_t_junction, :spatial_vertex_crossing,
                       :spatial_aligned_endpoints_not_welded, :spatial_endpoint_gap,
                       :spatial_endpoint_to_segment_gap,
                       :spatial_collinear_overlap, :spatial_self_intersection].freeze
    attr_reader :revision

    def initialize(analysis, stable_issues: nil)
      @revision = 0
      @history = []
      reset!(analysis, initial:true, stable_issues:stable_issues)
    end

    def reset!(analysis, initial:false, stable_issues: nil)
      raise ArgumentError, 'topology analysis is incomplete' unless
        analysis.is_a?(Hash) && analysis[:complete] == true && analysis[:issues].is_a?(Array)
      stable_issues=Array(stable_issues)
      if !stable_issues.empty? && stable_issues.length!=analysis[:issues].length
        raise ArgumentError,'shared topology issue count differs from JunctionDecisions input'
      end
      @issues = analysis[:issues].map.with_index do |issue,i|
        raise ArgumentError, 'invalid topology issue' unless
          issue.is_a?(Hash) && issue[:type] && issue[:stroke_a].is_a?(Integer) &&
          issue[:stroke_b].is_a?(Integer)
        stable=stable_issues[i]
        if stable
          matches=stable[:type].to_s==issue[:type].to_s &&
            stable[:stroke_a]==issue[:stroke_a] && stable[:stroke_b]==issue[:stroke_b] &&
            stable[:segment_a]==issue[:segment_a] && stable[:segment_b]==issue[:segment_b] &&
            stable[:endpoint_a].to_s==issue[:endpoint_a].to_s &&
            stable[:endpoint_b].to_s==issue[:endpoint_b].to_s
          raise ArgumentError,'shared topology issue order/content mismatch' unless matches
        end
        # J-numbers remain convenient for keyboard navigation; issue_id is
        # the cross-entry, source-derived identity used by audit and builders.
        {
          id:"J#{(i+1).to_s.rjust(4,'0')}",
          issue_id:stable && stable[:issue_id],
          type:issue[:type].to_sym,
          stroke_a:issue[:stroke_a], stroke_b:issue[:stroke_b],
          segment_a:issue[:segment_a], segment_b:issue[:segment_b],
          endpoint_a:issue[:endpoint_a],endpoint_b:issue[:endpoint_b],
          gap_mm:issue[:distance_mm]
        }
      end
      @choices={}
      @history=[]
      @revision += 1 unless initial
      self
    end

    def count
      @issues.length
    end

    def issue_at(number)
      i=Integer(number)-1
      raise ArgumentError, 'junction index outside review list' unless i.between?(0,@issues.length-1)
      issue=@issues.fetch(i)
      issue.merge(choice:@choices.fetch(issue[:id],:undecided)).dup
    end

    def all
      (1..count).map { |n| issue_at(n) }
    end

    def choose!(number, choice)
      item=issue_at(number)
      choice=choice.to_sym
      raise ArgumentError, 'unknown junction decision' unless CHOICES.include?(choice)
      if choice == :connect && !CONNECTABLE.include?(item[:type])
        raise ArgumentError, 'this intersection type cannot be joined safely'
      end
      if choice == :connect && item[:stroke_a]==item[:stroke_b]
        raise ArgumentError, 'self-junction requires dedicated split semantics'
      end
      if choice == :connect && item[:gap_mm].is_a?(Numeric) && item[:gap_mm]>1.0e-8
        raise ArgumentError, 'endpoint gap must be explicitly snapped and reanalyzed first'
      end
      return item if @choices[item[:id]]==choice
      @history << @choices.dup
      @choices[item[:id]]=choice
      item.merge(choice:choice)
    end

    def undo!
      return false if @history.empty?
      @choices=@history.pop
      true
    end

    def chosen?(choice)
      @choices.values.include?(choice.to_sym)
    end

    def validate!(excluded_indices:[],allow_native_connections:false)
      excluded=Array(excluded_indices).map { |i| Integer(i) }
      raise ArgumentError, 'negative excluded index' if excluded.any?(&:negative?)
      selected=@issues.reject { |item| excluded.include?(item[:stroke_a]) ||
                                         excluded.include?(item[:stroke_b]) }
      unresolved=selected.select do |item|
        REVIEW_REQUIRED.include?(item[:type]) && @choices.fetch(item[:id],:undecided)==:undecided
      end
      unless unresolved.empty?
        raise ArgumentError, "unreviewed topology issues: #{unresolved.map { |i| i[:id] }.join(', ')}; choose KEEP SEPARATE or CONNECT"
      end
      connected=selected.select { |item| @choices.fetch(item[:id],nil)==:connect }
      raise ArgumentError,'R8.2 can RECORD a CONNECT request but cannot create native welded topology yet' if
        !allow_native_connections && connected.any?
      orphan_connect=@issues.any? do |item|
        @choices[item[:id]]==:connect &&
          (excluded.include?(item[:stroke_a]) || excluded.include?(item[:stroke_b]))
      end
      raise ArgumentError,'cannot exclude a stroke referenced by a CONNECT decision' if orphan_connect
      selected.map do |item|
        item.merge(choice:@choices.fetch(item[:id],:undecided))
      end
    end

    def snapshot
      {
        schema:'lta-r82-human-junction-review-v1', revision:@revision,
        issues:all.map do |i|
          {id:i[:id],type:i[:type].to_s,
           stroke_a:i[:stroke_a]+1, stroke_b:i[:stroke_b]+1,
           segment_a:i[:segment_a],segment_b:i[:segment_b],
           endpoint_a:i[:endpoint_a],endpoint_b:i[:endpoint_b],
           issue_id:i[:issue_id],choice:i[:choice].to_s}
        end,
        native_connection_verified:false
      }
    end

    def connect_requests
      all.select { |i| i[:choice]==:connect }
    end
  end
end
