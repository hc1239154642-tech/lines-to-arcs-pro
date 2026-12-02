# frozen_string_literal: true

module LinesToArcs3
  # Deterministic delta debugging for a previously reproducible failed fit.
  # This is a *diagnostic only* operation. It never changes SketchUp geometry.
  # The first and last input points stay fixed to preserve strict endpoints.
  # It does NOT assume that a failure is monotone when removing samples.
  module FailureReducer
    module_function

    def minimize(points, max_evaluations: 80, min_points: 4, &fails)
      raise ArgumentError, 'provide ordered Array points and a failure predicate' unless
        points.is_a?(Array) && points.length >= 2 && fails
      raise ArgumentError, 'max_evaluations must be positive' unless max_evaluations.to_i > 0
      min_points = [[min_points.to_i, 2].max, points.length].min
      current = points.each_with_index.map { |point, index| [point, index] }
      evaluation_count = 0
      evaluate = lambda do |items|
        return false if items.length < min_points || evaluation_count >= max_evaluations
        evaluation_count += 1
        fails.call(items.map(&:first))
      end
      unless evaluate.call(current)
        return { reproduced: false, reason: :failure_not_reproduced,
                 original_count: points.length, evaluations: evaluation_count,
                 minimized_indices: (0...points.length).to_a, points: points }
      end

      # ddmin removes *interior* consecutive chunks while retaining endpoints.
      # A failed reduction only rules out that chunk, not smaller subchunks.
      granularity = 2
      loop do
        interior_count = current.length - 2
        break if interior_count <= min_points - 2 || evaluation_count >= max_evaluations
        chunk_size = (interior_count.to_f / granularity).ceil
        reduced = false
        start = 1
        while start < current.length - 1 && evaluation_count < max_evaluations
          stop = [start + chunk_size, current.length - 1].min
          candidate = current[0...start] + current[stop..-1]
          if evaluate.call(candidate)
            current = candidate
            granularity = [granularity - 1, 2].max
            reduced = true
            break
          end
          start = stop
        end
        unless reduced
          break if granularity >= interior_count
          granularity = [granularity * 2, interior_count].min
        end
      end
      {
        reproduced: true,
        original_count: points.length,
        minimized_count: current.length,
        evaluations: evaluation_count,
        limit_reached: evaluation_count >= max_evaluations,
        minimized_indices: current.map(&:last),
        points: current.map(&:first)
      }
    end
  end
end
