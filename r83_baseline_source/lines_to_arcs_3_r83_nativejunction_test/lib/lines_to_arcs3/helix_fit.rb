# frozen_string_literal: true
require_relative 'precision_standard'
require_relative 'spatial_math'
require_relative '../lines_to_arcs/core/math'
require_relative '../lines_to_arcs/core/circle_fit'

module LinesToArcs3
  module HelixFit
    module_function

    # Multi-seed cylinder-axis search with ordered 3D geometric least-squares
    # refinement. This is a practical local optimizer, not a certified global TLS solver.
    def fit(points, tolerance: PrecisionStandard::LIMIT_MM)
      return failure(:insufficient_points) if points.length < 6
      origin=Array.new(3) { |k| points.sum { |p| p[k] }/points.length.to_f }
      cov=Array.new(3) { Array.new(3,0.0) }
      points.each do |p|
        d=SpatialMath.sub(p,origin)
        3.times { |i| 3.times { |j| cov[i][j]+=d[i]*d[j] } }
      end
      eig=LinesToArcs::Core::MathUtil.symmetric_eigen3(cov)
      return failure(:axis_degenerate) unless eig
      nonplanarity=eig[0][0]/[eig[0].sum.abs,1.0e-18].max
      return failure(:helix_prefilter_rejected) if nonplanarity < 1.0e-5
      axes=axis_seeds(points,origin,eig[1])
      return failure(:helix_prefilter_rejected) if axes.empty? || axes.first[:ratio] > 0.25
      candidates=[]
      axes.first(3).each do |axis_info|
        # Fast candidate from the algebraic cylinder estimate. Only accepted if
        # the full ordered 3D residual and endpoint constraints pass.
        quick=candidate_for_axis(points,origin,axis_info[:axis],axis_info[:u],axis_info[:v],
                                 axis_info[:cx],axis_info[:cy],axis_info[:radius],tolerance)
        return quick if quick && quick[:accepted]

        optimized=optimize_cylinder_axis(points,origin,axis_info[:axis],tolerance:tolerance)
        next unless optimized
        refined=candidate_for_axis(points,origin,optimized[:axis],optimized[:u],optimized[:v],
                                   optimized[:cx],optimized[:cy],optimized[:radius],tolerance)
        return refined if refined && refined[:accepted]
        candidates << refined if refined
      end
      best=candidates.compact.min_by { |c| c[:max_error] }
      return failure(:helix_not_identified) unless best
      failure(:helix_tolerance_exceeded,max_error:best[:max_error],rms_error:best[:rms_error],candidate:best)
    rescue StandardError => e
      failure(:helix_fit_exception,detail:"#{e.class}: #{e.message}")
    end

    def candidate_for_axis(points,origin,axis,u,v,cx,cy,radius,tolerance)
      xy=points.map do |p|
        d=SpatialMath.sub(p,origin)
        [SpatialMath.dot(d,u),SpatialMath.dot(d,v)]
      end
      angles=xy.map { |q| Math.atan2(q[1]-cy,q[0]-cx) }
      unwrapped=[angles.first]
      (1...angles.length).each do |i|
        d=angles[i]-angles[i-1]
        d-=2.0*Math::PI while d>Math::PI
        d+=2.0*Math::PI while d < -Math::PI
        unwrapped << unwrapped[-1]+d
      end
      deltas=unwrapped.each_cons(2).map { |a,b| b-a }
      sign=deltas.sum<0 ? -1.0 : 1.0
      return nil if deltas.any? { |d| d*sign <= 1.0e-7 }
      axial=points.map { |p| SpatialMath.dot(SpatialMath.sub(p,origin),axis) }
      regression=SpatialMath.linear_regression(unwrapped,axial)
      return nil unless regression
      _intercept,pitch=regression
      axis_origin=SpatialMath.add(origin,SpatialMath.add(SpatialMath.scale(u,cx),
        SpatialMath.add(SpatialMath.scale(v,cy),SpatialMath.scale(axis,axial[0]))))
      radial0=SpatialMath.sub(points.first,axis_origin)
      radial0=SpatialMath.sub(radial0,SpatialMath.scale(axis,SpatialMath.dot(radial0,axis)))
      radial_u=SpatialMath.normalize(radial0)
      return nil unless radial_u
      radial_v=SpatialMath.scale(SpatialMath.normalize(SpatialMath.cross(axis,radial_u)),sign)
      return nil unless radial_v
      model={type: :helix,axis_origin:axis_origin,axis:axis,radius:radius,pitch_per_radian:pitch,
             handedness:pitch*sign>=0 ? :right : :left,radial_u:radial_u,radial_v:radial_v,
             theta_start:0.0,theta_end:unwrapped[-1]-unwrapped[0],
             theta_values:unwrapped.map { |a| a-unwrapped[0] },start_point:points.first.dup,
             end_point:points.last.dup,start_correction:[0.0,0.0,0.0],end_correction:[0.0,0.0,0.0]}
      model[:start_correction]=SpatialMath.sub(points.first,base_evaluate(model,0.0))
      model[:end_correction]=SpatialMath.sub(points.last,base_evaluate(model,model[:theta_end]))
      residuals=points.zip(model[:theta_values].map { |theta| evaluate(model,theta) }).map { |a,b| SpatialMath.distance(a,b) }
      estimated_max_error=residuals.max || Float::INFINITY
      rms=Math.sqrt(residuals.sum { |e| e*e }/residuals.length.to_f)
      certificate=source_polyline_certificate(points,model,residuals)
      return nil unless certificate[:certified]
      max_error=certificate[:max_bound_mm]
      model.merge(max_error:max_error,estimated_max_error:estimated_max_error,rms_error:rms,
                  objective:residuals.sum { |e| e * e },
                  source_fit_certificate:certificate,accepted:max_error<=tolerance,
                  validation_method: :same_parameter_second_derivative_bound,
                  algorithm: :ordered_3d_geometric_helix_least_squares)
    end



    # Source polyline and fitted helix are paired by each ordered sample angle.
    # On an interval theta(t)=theta_i+delta*t, the helix second derivative
    # has norm R*delta^2; the source segment is linear. The standard linear
    # interpolation remainder is therefore bounded by R*delta^2/8. Endpoint
    # residual interpolation contributes at most max(e_i,e_{i+1}).
    def source_polyline_certificate(points, model, residuals)
      theta_values=model[:theta_values]
      return {certified:false,reason: :invalid_helix_parameters} unless theta_values && theta_values.length==points.length
      bounds=[]
      curvature_bounds=[]
      theta_values.each_cons(2).with_index do |(a,b),i|
        delta=(b-a).abs
        endpoint_error=[residuals[i],residuals[i+1]].max
        curvature_bound=model[:radius].abs*delta*delta/8.0
        curvature_bounds << curvature_bound
        bounds << endpoint_error + curvature_bound
      end
      scale=[1.0,model[:radius].abs,points.flatten.map(&:abs).max || 1.0].max
      margin=8.0*(points.length*32.0)*Float::EPSILON*scale
      max_bound=(bounds.max || Float::INFINITY)+margin
      {certified:max_bound.finite?,max_bound_mm:max_bound,
       vertex_max_mm:residuals.max || 0.0,
       curvature_interpolation_bound_mm:curvature_bounds.max || 0.0,
       numeric_margin_mm:margin,segment_count:bounds.length,
       certificate: :helix_second_derivative_same_parameter_bound,
       two_sided_hausdorff_bound:true, formal_interval_arithmetic:false,
       roundoff_model: :scale_dependent_float_epsilon_margin}
    end

    def axis_seeds(points,origin,eigenvectors)
      seeds=eigenvectors.dup
      chord=SpatialMath.normalize(SpatialMath.sub(points.last,points.first))
      seeds << chord if chord
      seeds.uniq.map do |axis_raw|
        axis=SpatialMath.normalize(axis_raw)
        u,v=perpendicular_basis(axis)
        next unless u && v
        xy=points.map do |p|
          d=SpatialMath.sub(p,origin); [SpatialMath.dot(d,u),SpatialMath.dot(d,v)]
        end
        initial=LinesToArcs::Core::CircleFit.hyper(xy) || LinesToArcs::Core::CircleFit.taubin(xy) || LinesToArcs::Core::CircleFit.pratt(xy)
        next unless initial
        cx,cy,r=initial
        residuals=xy.map { |q| Math.sqrt((q[0]-cx)**2+(q[1]-cy)**2)-r }
        ratio=Math.sqrt(residuals.sum { |e| e*e }/residuals.length.to_f)/[r.abs,1.0e-12].max
        {axis:axis,u:u,v:v,cx:cx,cy:cy,radius:r,ratio:ratio}
      end.compact.sort_by { |v| v[:ratio] }
    end

    def optimize_cylinder_axis(points,origin,axis_seed,tolerance:PrecisionStandard::LIMIT_MM)
      base=SpatialMath.normalize(axis_seed)
      return nil unless base
      e1,e2=perpendicular_basis(base)
      return nil unless e1 && e2
      objective=lambda do |x|
        axis=SpatialMath.normalize(SpatialMath.add(base,SpatialMath.add(SpatialMath.scale(e1,x[0]),SpatialMath.scale(e2,x[1]))))
        next {objective: 1.0e100} unless axis
        u,v=perpendicular_basis(axis)
        next {objective: 1.0e100} unless u && v
        xy=points.map do |p|
          d=SpatialMath.sub(p,origin); [SpatialMath.dot(d,u),SpatialMath.dot(d,v)]
        end
        initial=LinesToArcs::Core::CircleFit.hyper(xy) || LinesToArcs::Core::CircleFit.taubin(xy) || LinesToArcs::Core::CircleFit.pratt(xy)
        next {objective: 1.0e100} unless initial
        fit=LinesToArcs::Core::CircleFit.geometric_lm(xy,initial)
        next {objective: 1.0e100} unless fit && [:converged, :stalled].include?(fit[:status]) && fit[:center] && fit[:radius].to_f>0.0
        cx,cy=fit[:center]
        errors=xy.map { |q| Math.sqrt((q[0]-cx)**2+(q[1]-cy)**2)-fit[:radius] }
        candidate=candidate_for_axis(points,origin,axis,u,v,cx,cy,fit[:radius],Float::INFINITY)
        next {objective: 1.0e100} unless candidate
        {axis:axis,u:u,v:v,cx:cx,cy:cy,radius:fit[:radius],
         objective:candidate[:objective],radial_objective:errors.sum { |e| e*e }}
      end
      simplex=[[0.0,0.0],[0.12,0.0],[0.0,0.12]]
      values=simplex.map { |x| objective.call(x) }
      return nil if values.all? { |v| v[:objective] >= 1.0e99 }
      35.times do
        order=(0...3).sort_by { |i| values[i][:objective] }
        simplex=order.map { |i| simplex[i] }; values=order.map { |i| values[i] }
        spread=SpatialMath.distance([simplex[0][0],simplex[0][1],0.0],[simplex[2][0],simplex[2][1],0.0])
        objective_spread=(values.map { |v| v[:objective] }.max-values.map { |v| v[:objective] }.min).abs
        break if spread < 1.0e-7 || objective_spread < 1.0e-13
        centroid=[(simplex[0][0]+simplex[1][0])*0.5,(simplex[0][1]+simplex[1][1])*0.5]
        worst=simplex[2]
        reflected=[centroid[0]+(centroid[0]-worst[0]),centroid[1]+(centroid[1]-worst[1])]
        fr=objective.call(reflected)
        if fr && fr[:objective] < values[0][:objective]
          expanded=[centroid[0]+2.0*(reflected[0]-centroid[0]),centroid[1]+2.0*(reflected[1]-centroid[1])]
          fe=objective.call(expanded)
          if fe && fe[:objective] < fr[:objective]
            simplex[2]=expanded; values[2]=fe
          else
            simplex[2]=reflected; values[2]=fr
          end
        elsif fr && fr[:objective] < values[1][:objective]
          simplex[2]=reflected; values[2]=fr
        else
          contracted=[centroid[0]+0.5*(worst[0]-centroid[0]),centroid[1]+0.5*(worst[1]-centroid[1])]
          fc=objective.call(contracted)
          if fc && fc[:objective] < values[2][:objective]
            simplex[2]=contracted; values[2]=fc
          else
            (1..2).each do |i|
              simplex[i]=[simplex[0][0]+0.5*(simplex[i][0]-simplex[0][0]),simplex[0][1]+0.5*(simplex[i][1]-simplex[0][1])]
              values[i]=objective.call(simplex[i])
            end
          end
        end
        return nil if values.all? { |v| v[:objective] >= 1.0e99 }
      end
      values.min_by { |v| v[:objective] }
    end

    def perpendicular_basis(axis)
      seed=[[1.0,0.0,0.0],[0.0,1.0,0.0],[0.0,0.0,1.0]].min_by { |v| SpatialMath.dot(v,axis).abs }
      u=SpatialMath.normalize(SpatialMath.sub(seed,SpatialMath.scale(axis,SpatialMath.dot(seed,axis))))
      v=SpatialMath.normalize(SpatialMath.cross(axis,u))
      [u,v]
    end

    def base_evaluate(model,theta)
      radial=SpatialMath.add(SpatialMath.scale(model[:radial_u],Math.cos(theta)),SpatialMath.scale(model[:radial_v],Math.sin(theta)))
      SpatialMath.add(model[:axis_origin],SpatialMath.add(SpatialMath.scale(model[:axis],model[:pitch_per_radian]*theta),SpatialMath.scale(radial,model[:radius])))
    end

    def evaluate(model,theta)
      base=base_evaluate(model,theta)
      span=model[:theta_end].to_f
      return base if span.abs<=1.0e-12
      t=theta/span
      correction=SpatialMath.add(SpatialMath.scale(model[:start_correction],1.0-t),SpatialMath.scale(model[:end_correction],t))
      SpatialMath.add(base,correction)
    end

    def failure(reason,extra={}); {accepted:false,reason:reason}.merge(extra); end
  end
end
