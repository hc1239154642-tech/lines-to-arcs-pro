# frozen_string_literal: true
module LinesToArcs3
  module Chinese
    LABELS = {
      line: '直线', arc: '圆弧', closed_circle: '整圆', helix: '螺旋线',
      freeform: '自由曲线', composite: '组合曲线', branch_topology: '选中边含分支',
      invalid_chain_topology: '边链连接关系无效', chain_order_failed: '无法排列边链',
      face_boundary_protected: '边属于面的边界，已保护',
      unselected_junction_protected: '边链中部连接未选中的边，已保护',
      existing_curve_protected: '已有曲线受保护', native_arc_protected: '已有原生圆弧或整圆，已保护',
      partial_curve_protected: '普通曲线只选中了部分边，请选中整条曲线',
      different_edit_context: '边位于其他编辑环境', already_single_edge: '已经是单条直边',
      total_error_budget_exceeded: '拟合与实体构造合计超过误差上限',
      no_model_within_tolerance: '没有模型满足误差上限', suspected_outlier: '疑似异常尖点',
      insufficient_points: '有效点不足', invalid_input: '输入无效',
      crossing: '交叉点', t_junction: 'T 字分支', endpoint_gap: '端点间隙',
      aligned_endpoints_not_welded: '端点重合但尚未焊接',
      connect: '请求连接', keep: '保留原状', pending: '待审核', undecided: '待审核',
      collinear_overlap: '共线重叠', self_intersection: '自相交',
      possible_flattened_ellipse: '可能是投影椭圆', measured_3d_circle_plane: '已测得空间圆所在平面',
      image_width_mm: '图像宽度标定', two_point_mm: '两点标定',
      paper_size_mm: '纸张尺寸标定', pixel_only: '仅像素', mm: '毫米'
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
