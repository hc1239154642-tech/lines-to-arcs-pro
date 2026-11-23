# frozen_string_literal: true

module LinesToArcs3
  module SpatialMath
    module_function

    EPS = 1.0e-12

    def add(a,b); a.zip(b).map { |x,y| x+y }; end
    def sub(a,b); a.zip(b).map { |x,y| x-y }; end
    def scale(a,s); a.map { |x| x*s }; end
    def dot(a,b); a.zip(b).sum { |x,y| x*y }; end
    def cross(a,b); [a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0]]; end
    def norm(a); Math.sqrt(dot(a,a)); end
    def normalize(a); n=norm(a); n > EPS && n.finite? ? scale(a,1.0/n) : nil; end
    def distance(a,b); norm(sub(a,b)); end
    def clamp(x,lo,hi); [[x,lo].max,hi].min; end
    def finite_point?(p); p.is_a?(Array) && p.length==3 && p.all? { |x| x.is_a?(Numeric) && x.finite? }; end

    def solve_linear(a,b, rel_eps: 1.0e-13)
      n=b.length
      return nil unless a.length==n && a.all? { |r| r.length==n }
      m=Array.new(n) { |i| a[i].map(&:to_f)+[b[i].to_f] }
      s=a.flatten.map(&:abs).max || 0.0
      return nil if s <= EPS
      n.times do |k|
        p=(k...n).max_by { |i| m[i][k].abs }
        return nil if m[p][k].abs <= s*rel_eps
        m[k],m[p]=m[p],m[k] if p!=k
        d=m[k][k]; (k..n).each { |j| m[k][j]/=d }
        n.times do |i|
          next if i==k
          f=m[i][k]
          (k..n).each { |j| m[i][j]-=f*m[k][j] }
        end
      end
      x=m.map { |r| r[n] }
      x.all?(&:finite?) ? x : nil
    end

    def point_segment_distance(p,a,b)
      ab=sub(b,a); den=dot(ab,ab)
      return distance(p,a) if den <= EPS
      t=[[dot(sub(p,a),ab)/den,0.0].max,1.0].min
      distance(p,add(a,scale(ab,t)))
    end

    def polyline_distance(p, points)
      return distance(p,points[0]) if points.length==1
      points.each_cons(2).map { |a,b| point_segment_distance(p,a,b) }.min
    end

    def chord_parameters(points)
      lengths=points.each_cons(2).map { |a,b| distance(a,b) }
      total=lengths.sum
      return nil if total <= EPS
      acc=0.0; u=[0.0]
      lengths.each { |l| acc+=l; u << acc/total }
      u
    end

    def linear_regression(x,y)
      n=x.length.to_f
      sx=x.sum; sy=y.sum; sxx=x.sum { |v| v*v }; sxy=x.zip(y).sum { |a,b| a*b }
      den=n*sxx-sx*sx
      return nil if den.abs <= EPS
      slope=(n*sxy-sx*sy)/den
      intercept=(sy-slope*sx)/n
      [intercept,slope]
    end

    def median(values)
      a=values.sort; return nil if a.empty?
      k=a.length/2; a.length.odd? ? a[k] : 0.5*(a[k-1]+a[k])
    end
  end
end
