# frozen_string_literal: true

require_relative 'math'

module LinesToArcs
  module Core
    module PlaneFit
      extend self
      include MathUtil

      # Endpoint-constrained plane: plane is forced to contain the exact chord AB.
      # Returns origin, chord axis u, in-plane axis v, normal n and max point-to-plane error.
      def open_chain(points)
        return nil if points.length < 3
        a = points.first
        b = points.last
        chord = MathUtil.sub(b, a)
        u = MathUtil.normalize(chord)
        return nil unless u
        ref = [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]].min_by { |axis| MathUtil.dot(axis, u).abs }
        e1 = MathUtil.normalize(MathUtil.cross(u, ref))
        return nil unless e1
        e2 = MathUtil.normalize(MathUtil.cross(u, e1))
        return nil unless e2
        q = points.map do |p|
          d = MathUtil.sub(p, a)
          perp = MathUtil.sub(d, MathUtil.scale(u, MathUtil.dot(d, u)))
          [MathUtil.dot(perp, e1), MathUtil.dot(perp, e2)]
        end
        m00 = q.sum { |x, _y| x * x }
        m01 = q.sum { |x, y| x * y }
        m11 = q.sum { |_x, y| y * y }
        trace = m00 + m11
        disc = Math.sqrt((m00 - m11)**2 + 4.0 * m01 * m01)
        lmax = 0.5 * (trace + disc)
        lmin = 0.5 * (trace - disc)
        return nil unless lmax.finite? && lmax > 1.0e-20
        # Eigenvector for the smallest eigenvalue of the 2x2 symmetric matrix.
        if m01.abs > 1.0e-20
          n2 = MathUtil.normalize([m01, lmin - m00])
        elsif m00 <= m11
          n2 = [1.0, 0.0]
        else
          n2 = [0.0, 1.0]
        end
        return nil unless n2
        normal = MathUtil.normalize(MathUtil.add(MathUtil.scale(e1, n2[0]), MathUtil.scale(e2, n2[1])))
        return nil unless normal
        v = MathUtil.normalize(MathUtil.cross(normal, u))
        return nil unless v
        # Re-orthogonalize normal to suppress round-off.
        normal = MathUtil.normalize(MathUtil.cross(u, v))
        max_error = points.map { |p| MathUtil.dot(MathUtil.sub(p, a), normal).abs }.max || 0.0
        {
          origin: a.dup, u: u, v: v, normal: normal,
          max_error: max_error, eigenvalues: [lmin, lmax],
          planarity_ratio: lmax > 0.0 ? lmin / lmax : Float::INFINITY
        }
      end

      # Unconstrained PCA plane for closed loops.
      def closed_loop(points)
        return nil if points.length < 3
        origin = 3.times.map { |k| points.sum { |p| p[k] } / points.length.to_f }
        cov = Array.new(3) { Array.new(3, 0.0) }
        points.each do |p|
          d = MathUtil.sub(p, origin)
          3.times { |i| 3.times { |j| cov[i][j] += d[i] * d[j] } }
        end
        eig = MathUtil.symmetric_eigen3(cov)
        return nil unless eig
        vals, vecs = eig
        return nil unless vals.all?(&:finite?) && vals[2] > 1.0e-20
        return nil if vals[1] <= vals[2] * 1.0e-12 # collinear / near-collinear point set
        normal = MathUtil.normalize(vecs[0])
        return nil unless normal
        ref_vec = points.map { |p| MathUtil.sub(p, origin) }.map do |d|
          MathUtil.sub(d, MathUtil.scale(normal, MathUtil.dot(d, normal)))
        end.find { |d| MathUtil.norm(d) > Math.sqrt(vals[2]) * 1.0e-10 }
        u = MathUtil.normalize(ref_vec || [])
        return nil unless u
        v = MathUtil.normalize(MathUtil.cross(normal, u))
        return nil unless v
        max_error = points.map { |p| MathUtil.dot(MathUtil.sub(p, origin), normal).abs }.max || 0.0
        { origin: origin, u: u, v: v, normal: normal, max_error: max_error, eigenvalues: vals }
      end

      def project(points, plane)
        points.map do |p|
          d = MathUtil.sub(p, plane[:origin])
          [MathUtil.dot(d, plane[:u]), MathUtil.dot(d, plane[:v])]
        end
      end
    end
  end
end
