# frozen_string_literal: true
module LinesToArcs3
  module PrecisionStandard
    LIMIT_MM = 0.10
    PDF_FLATNESS_MM = 0.002
    JUNCTION_SEARCH_MM = 0.10
    SNAP_CEILING_MM = 0.10
    NATIVE_MIN_EDGE_MM = 0.10
    NATIVE_MATCH_MM = 1.0e-6
    CONSTRUCTION_RESERVE_MM = 2.0e-6
    PAPER_ASPECT_FRACTION = 0.005
    STAGES = %i[source discretization fitting transform topology native].freeze

    module_function

    def sum_mm(*bounds)
      unless bounds.all? { |value| value.is_a?(Numeric) && value.real? && value.finite? && value >= 0 }
        raise ArgumentError, 'error bounds must be finite nonnegative distances in mm'
      end
      total = bounds.sum
      raise ArgumentError, 'error bounds overflowed' unless total.finite?
      total
    end

    def fitting_bound_mm(fit)
      return nil unless fit[:accepted]
      if fit[:model_type] == :composite
        bounds = fit.fetch(:segments).map { |segment| fitting_bound_mm(segment) }
        return nil if bounds.any?(&:nil?)
        return bounds.max
      end
      certificate = fit[:source_fit_certificate]
      certificate[:max_bound_mm] if certificate && certificate[:certified]
    end

    # All bounds supplied here must already be in the final model frame.
    # Missing stages remain unknown. A known overrun takes precedence.
    def assess(bounds, limit_mm: LIMIT_MM)
      raise ArgumentError, 'invalid error stage' unless (bounds.keys - STAGES).empty?
      limit = sum_mm(limit_mm)
      raise ArgumentError, 'error limit must be positive' unless limit.positive?
      stages = STAGES.to_h { |stage| [stage, bounds[stage]] }
      unknown = stages.keys.select { |stage| stages[stage].nil? }
      subtotal = sum_mm(*stages.values.compact)
      status = if subtotal > limit
                 :fail
               elsif unknown.empty?
                 :pass
               else
                 :unknown
               end
      { stage_bounds_mm: stages, known_subtotal_mm: subtotal,
        total_bound_mm: unknown.empty? ? subtotal : nil, unknown_stages: unknown,
        limit_mm: limit, status: status }
    end

    # For affine x' = Ax + t, sqrt(||A||_1 * ||A||_inf) bounds ||A||_2.
    # Translation does not magnify prior errors. Arithmetic error belongs to E4.
    def propagate_mm(bound_mm, linear)
      return nil if bound_mm.nil?
      unless linear.is_a?(Array) && linear.size == 3 &&
             linear.all? { |row| row.is_a?(Array) && row.size == 3 &&
               row.all? { |v| v.is_a?(Numeric) && v.real? && v.finite? } }
        raise ArgumentError, 'expected a finite 3x3 affine linear part'
      end
      row_max = linear.map { |row| sum_mm(*row.map(&:abs)) }.max
      col_max = linear.transpose.map { |col| sum_mm(*col.map(&:abs)) }.max
      sum_mm(sum_mm(bound_mm) * Math.sqrt(row_max) * Math.sqrt(col_max))
    end
  end
end
