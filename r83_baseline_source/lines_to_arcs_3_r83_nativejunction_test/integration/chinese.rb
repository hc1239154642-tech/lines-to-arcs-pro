# frozen_string_literal: true
module LinesToArcs3
  module Chinese
    LABELS = {
      line: '直线', arc: '圆弧', closed_circle: '整圆', helix: '螺旋线',
      freeform: '自由曲线', composite: '组合曲线', branch_topology: '选中边含分支',
      invalid_chain_topology: '边链连接关系无效', chain_order_failed: '无法排列边链',
      face_boundary_protected: '边属于面的边界，已保护；仅允许非破坏性副本',
      unselected_junction_protected: '边链中部连接未选中的边，已保护',
      mutation_context_protected: '共享或活动组件定义受保护，已跳过',
      existing_curve_protected: '已有曲线受保护', native_arc_protected: '已有原生圆弧或整圆，已保护',
      partial_curve_protected: '普通曲线只选中了部分边，请选中整条曲线',
      different_edit_context: '边位于其他编辑环境', already_single_edge: '已经是单条直边',
      total_error_budget_exceeded: '拟合与实体构造合计超过误差上限',
      no_model_within_tolerance: '没有模型满足误差上限', suspected_outlier: '疑似异常尖点',
      insufficient_points: '有效点不足', invalid_input: '输入无效',
      fit_execution_error: '拟合计算或精度认证异常',
      crossing: '交叉点', t_junction: 'T 字分支', endpoint_gap: '端点间隙',
      aligned_endpoints_not_welded: '端点重合但尚未焊接',
      connect: '请求连接', keep: '保留原状', keep_separate: '保持分离',
      pending: '待审核', undecided: '待审核',
      collinear_overlap: '共线重叠', self_intersection: '自相交',
      spatial_crossing: '三维空间交叉', spatial_t_junction: '三维空间 T 形连接',
      spatial_vertex_t_junction: '三维空间顶点 T 形连接',
      spatial_vertex_crossing: '三维空间顶点交叉',
      spatial_aligned_endpoints_not_welded: '三维端点重合但未焊接',
      spatial_endpoint_gap: '三维空间端点间隙',
      spatial_endpoint_to_segment_gap: '三维端点至线段间隙',
      spatial_collinear_overlap: '三维空间共线重叠',
      spatial_self_intersection: '三维空间自相交',
      possible_flattened_ellipse: '可能是投影椭圆', measured_3d_circle_plane: '已测得空间圆所在平面',
      image_width_mm: '图像宽度标定', two_point_mm: '两点标定',
      paper_size_mm: '纸张尺寸标定', pixel_only: '仅像素', mm: '毫米',
      ambiguous_branch: '分支关系存在歧义',
      ambiguous_or_reversed_circle_segment: '圆弧方向或圆段不明确',
      axis_degenerate: '轴向退化',
      bezier_bound_not_certified: '贝塞尔误差上界未能认证',
      certification_exception: '精度认证发生异常',
      circle_certificate_exception: '圆弧认证异常',
      composite_g1_discontinuity: '组合曲线切向不连续',
      composite_no_valid_partition: '未找到有效分段组合',
      composite_forced_breaks_invalid: '强制分段角点无效',
      composite_not_detected: '未识别出组合曲线',
      composite_segmentation_exception: '组合曲线分段异常',
      composite_tolerance_exceeded: '组合曲线误差超限',
      degenerate_chord: '弦长退化',
      degenerate_input: '输入几何退化',
      degenerate_line: '直线退化',
      degree_mismatch: '节点度数不匹配',
      failure_not_reproduced: '未能复现原始失败',
      geometric_optimization_failed: '几何优化失败',
      helix_fit_exception: '螺旋线拟合异常',
      helix_not_identified: '未识别为螺旋线',
      helix_prefilter_rejected: '螺旋线预筛选未通过',
      helix_sampling_exception: '螺旋线采样异常',
      helix_tolerance_exceeded: '螺旋线误差超限',
      ill_conditioned_circle_fit: '圆拟合数值条件不良',
      incomplete_traversal: '边链遍历不完整',
      initial_fit_failed: '初始拟合失败',
      interval_limit_exceeded: '区间细分数量超限',
      invalid_arc_frame: '圆弧坐标系无效',
      invalid_certificate_depth: '认证细分深度无效',
      invalid_certificate_tolerance: '认证误差阈值无效',
      invalid_circle_frame: '圆坐标系无效',
      invalid_helix_parameters: '螺旋线参数无效',
      invalid_helix_tolerance: '螺旋线误差阈值无效',
      invalid_points: '采样点数据无效',
      invalid_radius: '半径无效',
      invalid_source_parameters: '源曲线参数无效',
      invalid_start_axis: '起始轴向无效',
      invalid_sweep: '圆弧扫掠角无效',
      invalid_topology: '拓扑结构无效',
      line_projection_not_monotone: '直线投影参数不单调',
      line_tolerance_exceeded: '直线拟合误差超限',
      manual_fit_exceeds_remaining_budget: '手动调整后剩余误差预算不足',
      manual_source_polyline: '手动保留原始折线',
      max_3d_error_exceeded: '三维误差超限',
      near_linear: '接近直线，圆弧拟合不稳定',
      no_bezier_spans: '未提取到贝塞尔曲线段',
      non_monotone_circle_parameter: '圆参数不单调',
      non_monotonic_sweep: '圆弧扫掠方向不单调',
      not_full_circle: '输入未构成完整圆',
      optimization_failed: '优化未收敛',
      output_error_budget_exceeded: '输出离散化误差预算超限',
      oversized_chain_for_curve_fitting: '边链过长，超出拟合上限',
      parameter_partition_gap: '参数分段存在缺口',
      plane_degenerate: '拟合平面退化',
      plane_error_exceeded: '平面偏差超限',
      segment_limit_exceeded: '分段数量超限',
      short_or_noise: '线段过短或属于噪声',
      source_fit_certificate_exception: '源曲线精度认证异常',
      spline_exception: '样条拟合异常',
      spline_fit_failed: '样条拟合失败',
      spline_tolerance_exceeded: '样条误差超限',
      user_forced_fallback: '用户选择保留原始折线',
      vertex_crossing: '已有顶点交叉',
      vertex_t_junction: '已有顶点 T 形连接'
    }.freeze

    module_function

    def label(key)
      LABELS.fetch(key, '未分类')
    end

    def error(exception, detail: exception.message)
      warn "[线转弧] #{exception.class}: #{detail}"
      detail.match?(/\p{Han}/) ? detail : '技术详情见 Ruby 控制台。'
    end

    def counts(values)
      values.map { |key, value| "#{label(key)}：#{value}" }.join('，')
    end
  end
end
