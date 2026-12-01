# frozen_string_literal: true

require_relative 'math'

module LinesToArcs
  module Core
    module CircleFit
      extend self
      include MathUtil

      # Hyper fit (Al-Sharadqah & Chernov, 2009): hyperaccurate algebraic initializer.
      # This follows the published moment/root formulation and is only an initializer;
      # the geometric residual gate remains authoritative.
      def hyper(points)
        return nil if points.length < 3
        mx = points.sum { |p| p[0] } / points.length.to_f
        my = points.sum { |p| p[1] } / points.length.to_f
        scale = Math.sqrt(points.sum { |x, y| (x - mx)**2 + (y - my)**2 } / points.length.to_f)
        return nil unless scale.finite? && scale > 1.0e-12
        pts = points.map { |x, y| [(x - mx) / scale, (y - my) / scale] }
        n = pts.length.to_f
        mxx = pts.sum { |x, _y| x * x } / n
        myy = pts.sum { |_x, y| y * y } / n
        mxy = pts.sum { |x, y| x * y } / n
        z = pts.map { |x, y| x * x + y * y }
        mxz = pts.each_with_index.sum { |(x, _y), i| x * z[i] } / n
        myz = pts.each_with_index.sum { |(_x, y), i| y * z[i] } / n
        mzz = z.sum { |value| value * value } / n
        mz = mxx + myy
        cov = mxx * myy - mxy * mxy
        var_z = mzz - mz * mz
        a2 = 4.0 * cov - 3.0 * mz * mz - mzz
        a1 = var_z * mz + 4.0 * cov * mz - mxz * mxz - myz * myz
        a0 = mxz * (mxz * myy - myz * mxy) + myz * (myz * mxx - mxz * mxy) - var_z * cov
        xroot = 0.0
        yroot = a0
        99.times do
          derivative = a1 + xroot * (2.0 * a2 + 16.0 * xroot * xroot)
          break if derivative.abs <= 1.0e-15
          xn = xroot - yroot / derivative
          break unless xn.finite?
          yn = a0 + xn * (a1 + xn * (a2 + 4.0 * xn * xn))
          break if !yn.finite? || yn.abs >= yroot.abs
          delta = (xn - xroot).abs
          xroot = xn
          yroot = yn
          break if yn.abs <= 1.0e-14 || delta <= 1.0e-14
        end
        det = xroot * xroot - xroot * mz + cov
        return nil unless det.finite? && det.abs > 1.0e-14
        cxn = (mxz * (myy - xroot) - myz * mxy) / (2.0 * det)
        cyn = (myz * (mxx - xroot) - mxz * mxy) / (2.0 * det)
        r2 = cxn * cxn + cyn * cyn + mz - 2.0 * xroot
        return nil unless r2.finite? && r2 > 0.0
        [mx + cxn * scale, my + cyn * scale, Math.sqrt(r2) * scale]
      rescue StandardError
        nil
      end

      # Condition number of the geometric circle Jacobian (center-x, center-y, radius).
      # Large values indicate that the observed arc does not constrain the circle well.
      def geometric_condition_number(points, cx, cy)
        return Float::INFINITY if points.length < 3
        jtj = Array.new(3) { Array.new(3, 0.0) }
        points.each do |x, y|
          dx = cx - x
          dy = cy - y
          d = Math.sqrt(dx * dx + dy * dy)
          return Float::INFINITY unless d.finite? && d > 1.0e-14
          row = [dx / d, dy / d, -1.0]
          3.times do |i|
            3.times { |j| jtj[i][j] += row[i] * row[j] }
          end
        end
        eig = MathUtil.symmetric_eigen3(jtj)
        return Float::INFINITY unless eig
        values = eig[0]
        return Float::INFINITY unless values.all?(&:finite?) && values[0] > 1.0e-14
        values[2] / values[0]
      rescue StandardError
        Float::INFINITY
      end

      # Algebraic Kasa fit. Kept as a baseline/initialization comparator, not a final validator.
      def kasa(points)
        return nil if points.length < 3
        mx = points.sum { |p| p[0] } / points.length.to_f
        my = points.sum { |p| p[1] } / points.length.to_f
        scale = Math.sqrt(points.sum { |x, y| (x - mx)**2 + (y - my)**2 } / points.length.to_f)
        return nil unless scale.finite? && scale > 1.0e-12
        normalized = points.map { |x, y| [(x - mx) / scale, (y - my) / scale] }
        ata = Array.new(3) { Array.new(3, 0.0) }
        atb = Array.new(3, 0.0)
        normalized.each do |x, y|
          row = [x, y, 1.0]
          rhs = -(x * x + y * y)
          3.times do |i|
            atb[i] += row[i] * rhs
            3.times { |j| ata[i][j] += row[i] * row[j] }
          end
        end
        sol = MathUtil.solve_linear(ata, atb)
        return nil unless sol
        cxn = -0.5 * sol[0]
        cyn = -0.5 * sol[1]
        r2 = cxn * cxn + cyn * cyn - sol[2]
        return nil unless r2.finite? && r2 > 0.0
        [mx + cxn * scale, my + cyn * scale, Math.sqrt(r2) * scale]
      end

      # Taubin normalized algebraic fit (moment formulation).
      def taubin(points)
        return nil if points.length < 3
        mx = points.sum { |p| p[0] } / points.length.to_f
        my = points.sum { |p| p[1] } / points.length.to_f
        scale = Math.sqrt(points.sum { |x, y| (x - mx)**2 + (y - my)**2 } / points.length.to_f)
        return nil unless scale.finite? && scale > 1.0e-12
        pts = points.map { |x, y| [(x - mx) / scale, (y - my) / scale] }
        n = pts.length.to_f
        mxx = pts.sum { |x, _y| x * x } / n
        myy = pts.sum { |_x, y| y * y } / n
        mxy = pts.sum { |x, y| x * y } / n
        z = pts.map { |x, y| x * x + y * y }
        mxz = pts.each_with_index.sum { |(x, _y), i| x * z[i] } / n
        myz = pts.each_with_index.sum { |(_x, y), i| y * z[i] } / n
        mzz = z.sum { |value| value * value } / n
        mz = mxx + myy
        cov = mxx * myy - mxy * mxy
        var_z = mzz - mz * mz
        a3 = 4.0 * mz
        a2 = -3.0 * mz * mz - mzz
        a1 = var_z * mz + 4.0 * cov * mz - mxz * mxz - myz * myz
        a0 = mxz * (mxz * myy - myz * mxy) + myz * (myz * mxx - mxz * mxy) - var_z * cov
        a22 = 2.0 * a2
        a33 = 3.0 * a3
        xroot = 0.0
        yroot = a0
        99.times do
          derivative = a1 + xroot * (a22 + a33 * xroot)
          break if derivative.abs <= 1.0e-15
          xn = xroot - yroot / derivative
          break unless xn.finite?
          yn = a0 + xn * (a1 + xn * (a2 + xn * a3))
          break if !yn.finite? || yn.abs >= yroot.abs
          delta = (xn - xroot).abs
          xroot = xn
          yroot = yn
          break if yn.abs <= 1.0e-14 || delta <= 1.0e-14
        end
        det = xroot * xroot - xroot * mz + cov
        return nil if det.abs < 1.0e-14
        cxn = (mxz * (myy - xroot) - myz * mxy) / (2.0 * det)
        cyn = (myz * (mxx - xroot) - mxz * mxy) / (2.0 * det)
        r2 = cxn * cxn + cyn * cyn + mz
        return nil unless r2.finite? && r2 > 0.0
        [mx + cxn * scale, my + cyn * scale, Math.sqrt(r2) * scale]
      end

      # Pratt constrained algebraic fit; useful as an independent initializer comparator.
      def pratt(points)
        return nil if points.length < 3
        mx = points.sum { |p| p[0] } / points.length.to_f
        my = points.sum { |p| p[1] } / points.length.to_f
        scale = Math.sqrt(points.sum { |x, y| (x - mx)**2 + (y - my)**2 } / points.length.to_f)
        return nil unless scale.finite? && scale > 1.0e-12
        pts = points.map { |x, y| [(x - mx) / scale, (y - my) / scale] }
        n = pts.length.to_f
        mxx = pts.sum { |x, _y| x * x } / n
        myy = pts.sum { |_x, y| y * y } / n
        mxy = pts.sum { |x, y| x * y } / n
        z = pts.map { |x, y| x * x + y * y }
        mxz = pts.each_with_index.sum { |(x, _y), i| x * z[i] } / n
        myz = pts.each_with_index.sum { |(_x, y), i| y * z[i] } / n
        mzz = z.sum { |value| value * value } / n
        mz = mxx + myy
        cov = mxx * myy - mxy * mxy
        var_z = mzz - mz * mz
        a2 = 4.0 * cov - 3.0 * mz * mz - mzz
        a1 = var_z * mz + 4.0 * cov * mz - mxz * mxz - myz * myz
        a0 = mxz * (mxz * myy - myz * mxy) + myz * (myz * mxx - mxz * mxy) - var_z * cov
        xroot = 0.0
        yroot = a0
        99.times do
          derivative = a1 + xroot * (2.0 * a2 + 16.0 * xroot * xroot)
          break if derivative.abs <= 1.0e-15
          xn = xroot - yroot / derivative
          break unless xn.finite?
          yn = a0 + xn * (a1 + xn * (a2 + 4.0 * xn * xn))
          break if !yn.finite? || yn.abs >= yroot.abs
          delta = (xn - xroot).abs
          xroot = xn
          yroot = yn
          break if yn.abs <= 1.0e-14 || delta <= 1.0e-14
        end
        det = xroot * xroot - xroot * mz + cov
        return nil if det.abs < 1.0e-14
        cxn = (mxz * (myy - xroot) - myz * mxy) / (2.0 * det)
        cyn = (myz * (mxx - xroot) - mxz * mxy) / (2.0 * det)
        r2 = cxn * cxn + cyn * cyn + mz + 2.0 * xroot
        return nil unless r2.finite? && r2 > 0.0
        [mx + cxn * scale, my + cyn * scale, Math.sqrt(r2) * scale]
      end

      def radial_residuals(points, cx, cy, radius)
        points.map { |x, y| Math.sqrt((x - cx)**2 + (y - cy)**2) - radius }
      end

      def geometric_lm(points, initial, weights: nil, max_iterations: 100)
        return nil if points.length < 3 || initial.nil?
        cx, cy, radius = initial
        return nil unless [cx, cy, radius].all?(&:finite?) && radius > 0.0
        weights ||= Array.new(points.length, 1.0 / points.length.to_f)
        weights = MathUtil.normalize_weights(weights)
        return nil unless weights && weights.length == points.length
        eta = Math.log(radius)
        lambda = 1.0e-3
        current = objective(points, cx, cy, eta, weights)
        return nil unless current.finite?
        status = :max_iterations
        iterations = 0
        if Math.sqrt(current) <= 1.0e-12 * [1.0, radius].max
          status = :converged
        end
        max_iterations.times do |iteration|
          break if status == :converged
          iterations = iteration + 1
          r = Math.exp(eta)
          jtj = Array.new(3) { Array.new(3, 0.0) }
          jtr = Array.new(3, 0.0)
          points.each_with_index do |(x, y), i|
            dx = cx - x
            dy = cy - y
            dist = Math.sqrt(dx * dx + dy * dy)
            return nil if dist <= 1.0e-14
            residual = dist - r
            jac = [dx / dist, dy / dist, -r]
            3.times do |a|
              jtr[a] += weights[i] * jac[a] * residual
              3.times { |b| jtj[a][b] += weights[i] * jac[a] * jac[b] }
            end
          end
          if jtr.map(&:abs).max <= 1.0e-12
            status = :converged
            break
          end
          accepted = false
          12.times do
            damped = jtj.each_with_index.map do |row, i|
              row.each_with_index.map { |value, j| i == j ? value + lambda * [jtj[i][i], 1.0e-12].max : value }
            end
            delta = MathUtil.solve_linear(damped, jtr.map { |v| -v })
            break unless delta
            nx = cx + delta[0]
            ny = cy + delta[1]
            ne = eta + delta[2]
            next unless [nx, ny, ne].all?(&:finite?) && ne.abs < 700.0
            candidate = objective(points, nx, ny, ne, weights)
            if candidate < current
              cx = nx; cy = ny; eta = ne; current = candidate
              lambda = [lambda * 0.3, 1.0e-12].max
              accepted = true
              if delta.map(&:abs).max < 1.0e-11
                status = :converged
              end
              break
            end
            lambda = [lambda * 10.0, 1.0e12].min
          end
          break if status == :converged
          unless accepted
            status = :stalled
            break
          end
        end
        r = Math.exp(eta)
        { center: [cx, cy], radius: r, objective: current, rms: Math.sqrt(current), iterations: iterations, status: status }
      end

      def objective(points, cx, cy, eta, weights)
        radius = Math.exp(eta)
        return Float::INFINITY unless radius.finite? && radius > 0.0
        points.each_with_index.inject(0.0) do |sum, ((x, y), i)|
          residual = Math.sqrt((x - cx)**2 + (y - cy)**2) - radius
          sum + weights[i] * residual * residual
        end
      end
    end
  end
end
