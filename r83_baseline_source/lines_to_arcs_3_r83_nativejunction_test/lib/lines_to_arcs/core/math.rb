# frozen_string_literal: true

module LinesToArcs
  module Core
    module MathUtil
      module_function

      EPS = 1.0e-12
      MACHINE_EPS = 2.220446049250313e-16

      def finite_number?(x)
        x.is_a?(Numeric) && x.finite?
      end

      def finite_point?(p)
        p.is_a?(Array) && p.length == 3 && p.all? { |x| finite_number?(x) }
      end

      def add(a, b); a.zip(b).map { |x, y| x + y }; end
      def sub(a, b); a.zip(b).map { |x, y| x - y }; end
      def scale(a, s); a.map { |x| x * s }; end
      def dot(a, b); a.zip(b).inject(0.0) { |s, (x, y)| s + x * y }; end
      def cross(a, b)
        [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
      end
      def norm(a); Math.sqrt(dot(a, a)); end
      def distance(a, b); norm(sub(a, b)); end
      def normalize(a)
        n = norm(a)
        return nil unless n.finite? && n > EPS
        scale(a, 1.0 / n)
      end
      def clamp(x, lo, hi); [[x, lo].max, hi].min; end
      def median(values)
        a = values.sort
        return nil if a.empty?
        m = a.length / 2
        a.length.odd? ? a[m] : 0.5 * (a[m - 1] + a[m])
      end
      def percentile(values, q)
        a = values.sort
        return nil if a.empty?
        pos = (a.length - 1) * q
        lo = pos.floor
        hi = pos.ceil
        a[lo] + (a[hi] - a[lo]) * (pos - lo)
      end

      # Gaussian elimination with partial pivoting and scale-relative singularity test.
      def solve_linear(matrix, rhs, relative_pivot: 1.0e-13)
        n = rhs.length
        return nil unless matrix.length == n && matrix.all? { |r| r.length == n }
        a = Array.new(n) { |i| matrix[i].dup + [rhs[i]] }
        scale_ref = a.first(n).map { |r| r.first(n).map(&:abs).max || 0.0 }.max || 0.0
        return nil unless scale_ref.finite? && scale_ref > 0.0
        n.times do |col|
          pivot = (col...n).max_by { |row| a[row][col].abs }
          return nil if a[pivot][col].abs <= scale_ref * relative_pivot
          a[col], a[pivot] = a[pivot], a[col] if pivot != col
          div = a[col][col]
          (col..n).each { |j| a[col][j] /= div }
          n.times do |row|
            next if row == col
            factor = a[row][col]
            next if factor.zero?
            (col..n).each { |j| a[row][j] -= factor * a[col][j] }
          end
        end
        result = a.map { |r| r[n] }
        result.all?(&:finite?) ? result : nil
      end

      # Jacobi eigen decomposition for a real symmetric 3x3 matrix.
      # Returns [eigenvalues, eigenvectors_as_columns], sorted ascending by eigenvalue.
      def symmetric_eigen3(matrix, max_sweeps: 64)
        a = matrix.map(&:dup)
        v = [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]
        scale_ref = a.flatten.map(&:abs).max || 0.0
        return nil unless scale_ref.finite? && scale_ref > 0.0
        max_sweeps.times do
          p, q = [[0, 1], [0, 2], [1, 2]].max_by { |i, j| a[i][j].abs }
          break if a[p][q].abs <= scale_ref * 1.0e-15
          tau = (a[q][q] - a[p][p]) / (2.0 * a[p][q])
          t = (tau >= 0.0 ? 1.0 : -1.0) / (tau.abs + Math.sqrt(1.0 + tau * tau))
          c = 1.0 / Math.sqrt(1.0 + t * t)
          s = t * c
          app = a[p][p] - t * a[p][q]
          aqq = a[q][q] + t * a[p][q]
          a[p][p] = app
          a[q][q] = aqq
          a[p][q] = 0.0
          a[q][p] = 0.0
          3.times do |k|
            next if k == p || k == q
            akp = a[k][p]
            akq = a[k][q]
            a[k][p] = a[p][k] = c * akp - s * akq
            a[k][q] = a[q][k] = s * akp + c * akq
          end
          3.times do |k|
            vkp = v[k][p]
            vkq = v[k][q]
            v[k][p] = c * vkp - s * vkq
            v[k][q] = s * vkp + c * vkq
          end
        end
        order = (0...3).sort_by { |i| a[i][i] }
        values = order.map { |i| a[i][i] }
        vectors = order.map { |i| [v[0][i], v[1][i], v[2][i]] }
        [values, vectors]
      end

      def angle_delta(a, b)
        d = b - a
        d -= 2.0 * Math::PI while d > Math::PI
        d += 2.0 * Math::PI while d < -Math::PI
        d
      end

      def ordered_sweep(angles, closed: false)
        return [nil, false] if angles.length < 3
        deltas = []
        (0...(angles.length - 1)).each do |i|
          d = angle_delta(angles[i], angles[i + 1])
          return [nil, false] if d.abs < 1.0e-10 || (Math::PI - d.abs).abs < 1.0e-8
          deltas << d
        end
        if closed
          d = angle_delta(angles[-1], angles[0])
          return [nil, false] if d.abs < 1.0e-10 || (Math::PI - d.abs).abs < 1.0e-8
          deltas << d
        end
        sign = deltas.sum < 0.0 ? -1.0 : 1.0
        return [nil, false] if deltas.any? { |d| d * sign <= 0.0 }
        sweep = deltas.sum
        [sweep, true]
      end

      def normalize_weights(weights)
        return nil if weights.empty? || weights.any? { |w| !w.finite? || w <= 0.0 }
        sum = weights.sum
        return nil unless sum.finite? && sum > 0.0
        weights.map { |w| w / sum }
      end
    end
  end
end
