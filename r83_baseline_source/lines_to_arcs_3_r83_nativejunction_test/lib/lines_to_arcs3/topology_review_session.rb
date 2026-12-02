# frozen_string_literal: true
require_relative 'precision_standard'
# R8 TEST: manual endpoint-to-endpoint alignment with immutable source baseline.
# Does NOT weld across isolated SketchUp Groups or silently close T-junctions.
require_relative 'topology_review'
require_relative 'hybrid_engine'
require_relative 'vector_paths'

module LinesToArcs3
  class TopologyReviewSession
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
      TopologyReview.analyze(@records)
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
      TopologyReview.analyze(@records)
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
      issues=TopologyReview.analyze(candidate)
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
