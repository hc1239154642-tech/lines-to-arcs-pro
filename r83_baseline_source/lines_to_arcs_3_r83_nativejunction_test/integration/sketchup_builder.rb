# frozen_string_literal: true
require_relative '../lib/lines_to_arcs3/precision_standard'
# Loaded only inside SketchUp. Freeform and helix outputs are sampled connected
# Edge Curve chains, not native editable NURBS entities.
require 'sketchup.rb'
require 'json'
require_relative '../lib/lines_to_arcs3/curve_sampler'
require_relative 'geometry_integrity'
require_relative 'sketchup_collector'

module LinesToArcs3
  module SketchUpBuilder
    module_function

    # Enforce a *single* error budget for source polyline -> fitted model ->
    # actual SketchUp polygonization. Fitting to 0.10 mm and then allowing
    # another 0.01 mm of tessellation would silently break the user contract.
    CONSTRUCTION_RESERVE_MM = PrecisionStandard::CONSTRUCTION_RESERVE_MM

    def validate_total_error_budget!(result, tessellation_bound_mm, tolerance_mm)
      source = result[:source_fit_certificate]
      source_bound = source && source[:max_bound_mm]
      source_bound ||= result[:max_error]
      vals = [source_bound, tessellation_bound_mm, tolerance_mm]
      raise 'missing or invalid source-to-curve certificate' unless vals.all? do |v|
        v.is_a?(Numeric) && v.finite? && v >= 0.0
      end
      total = PrecisionStandard.sum_mm(source_bound, tessellation_bound_mm, CONSTRUCTION_RESERVE_MM)
      raise "global 3D error budget exceeded (#{total.round(7)} mm > #{tolerance_mm} mm)" if total > tolerance_mm
      total
    end

    # Stable for very fine segments and large radii (avoids 1 - cos(x)
    # cancellation at small angles).
    def sagitta_bound_mm(radius_mm, sweep_radians, segments)
      2.0 * radius_mm * Math.sin(sweep_radians.abs / (4.0 * segments))**2
    end

    def source_bound_mm!(result)
      source = result[:source_fit_certificate]
      value = (source && source[:max_bound_mm]) || result[:max_error]
      raise 'missing source error certificate' unless value.is_a?(Numeric) && value.finite? && value >= 0.0
      value
    end

    def tessellation_budget_mm(tolerance_mm, source_bound_mm)
      raise ArgumentError, 'invalid error budget' unless [tolerance_mm, source_bound_mm].all? { |x| x.is_a?(Numeric) && x.finite? && x >= 0.0 } && tolerance_mm > 0.0
      remaining = tolerance_mm - source_bound_mm - CONSTRUCTION_RESERVE_MM
      raise 'source curve leaves no tessellation error budget' if remaining <= 0.0
      # Preserve beta.5 visual smoothness in ordinary cases. Near the strict
      # limit, increase tessellation density rather than falsely rejecting a
      # curve with enough remaining total error headroom.
      [[tolerance_mm / 10.0, 0.01].min, remaining * 0.90].min
    end

    # Used by the UI before green preview, and again by create() before writing
    # geometry. Composite candidates are checked individually (no averaged
    # error allows an over-tolerance segment through).
    def preflight_total_budget!(result, tolerance_mm: PrecisionStandard::LIMIT_MM)
      raise 'unaccepted candidate' unless result && result[:accepted]
      case result[:model_type]
      when :line
        validate_total_error_budget!(result, 0.0, tolerance_mm)
      when :arc, :closed_circle
        closed = result[:model_type] == :closed_circle
        sweep = closed ? 2.0 * Math::PI : result[:sweep]
        count = arc_segment_count(result[:radius], sweep, tolerance_mm, closed: closed,
                                  source_bound_mm: source_bound_mm!(result))
        validate_total_error_budget!(result, sagitta_bound_mm(result[:radius], sweep, count), tolerance_mm)
      when :helix
        certificate = CurveSampler.helix_with_certificate(result, tolerance_mm: tolerance_mm / 10.0)
        raise 'helix export certificate unavailable' unless certificate[:accepted]
        validate_total_error_budget!(result, certificate.fetch(:max_bound_mm), tolerance_mm)
      when :freeform
        certificate = CurveSampler.bspline_with_certificate(result, flatness_mm: tolerance_mm / 10.0)
        raise 'spline export certificate unavailable' unless certificate[:accepted]
        validate_total_error_budget!(result, certificate.fetch(:max_bound_mm), tolerance_mm)
      when :composite
        raise 'empty composite result' if result[:segments].nil? || result[:segments].empty?
        result[:segments].map { |segment| preflight_total_budget!(segment, tolerance_mm: tolerance_mm) }.max
      else
        raise 'unsupported model type in total error budget'
      end
    end

    def create(entities, result, tolerance_mm: PrecisionStandard::LIMIT_MM, transform: nil, budget_prechecked: false)
      raise ArgumentError, 'fit result was not accepted' unless result && result[:accepted]
      preflight_total_budget!(result, tolerance_mm: tolerance_mm) unless budget_prechecked
      transform ||= Geom::Transformation.new
      inverse = transform.inverse
      case result[:model_type]
      when :line
        start_point = local_point(result[:start_point], inverse)
        end_point = local_point(result[:end_point], inverse)
        edge = entities.add_line(start_point, end_point)
        raise 'line creation failed' unless edge && edge.valid?
        a, b = [edge.start, edge.end].map do |vertex|
          SketchUpCollector.world_point_mm(vertex.position, transform)
        end
        p, q = result.values_at(:start_point, :end_point)
        endpoint_error = [
          [SpatialMath.distance(a, p), SpatialMath.distance(b, q)].max,
          [SpatialMath.distance(a, q), SpatialMath.distance(b, p)].max
        ].min
        raise '直线端点回读偏差超限' unless endpoint_error <= CONSTRUCTION_RESERVE_MM
        validate_total_error_budget!(result, 0.0, tolerance_mm)
        [edge]
      when :arc
        scale = similarity_scale!(transform)
        local = local_circle_result(result, inverse, scale)
        local_source_bound = source_bound_mm!(result) / scale
        segments = arc_segment_count(local[:radius], local[:sweep], tolerance_mm / scale,
                                     source_bound_mm: local_source_bound)
        edges = entities.add_arc(local[:center], local[:xaxis], local[:normal],
                                 local[:radius].mm, 0.0, local[:sweep], segments)
        validate_arc!(edges, local, tolerance_mm / scale, source_bound_mm: local_source_bound)
        edges
      when :closed_circle
        scale = similarity_scale!(transform)
        local = local_circle_result(result, inverse, scale)
        local_source_bound = source_bound_mm!(result) / scale
        count = arc_segment_count(local[:radius], 2.0 * Math::PI, tolerance_mm / scale, closed: true,
                                  source_bound_mm: local_source_bound)
        edges = entities.add_circle(local[:center], local[:normal], local[:radius].mm, count)
        curve = validate_curve!(edges, Sketchup::ArcCurve)
        validate_native_arc_parameters!(curve, local, tolerance_mm / scale, closed: true)
        assert_curve_chain_topology!(edges, closed: true)
        assert_native_arc_edge_geometry!(edges, local, tolerance_mm / scale,
                                         source_bound_mm: local_source_bound)
        edges
      when :helix
        certificate = CurveSampler.helix_with_certificate(result, tolerance_mm: tolerance_mm / 10.0)
        raise "helix tessellation certification failed: #{certificate[:reason]}" unless certificate[:accepted]
        raise 'helix export bound exceeded' if certificate[:max_bound_mm] > tolerance_mm / 10.0
        create_polycurve(entities, certificate[:points], inverse)
      when :freeform
        certificate = CurveSampler.bspline_with_certificate(result, flatness_mm: tolerance_mm / 10.0)
        raise "B-Spline tessellation certification failed: #{certificate[:reason]}" unless certificate[:accepted]
        raise 'B-Spline export bound exceeded' if certificate[:max_bound_mm] > tolerance_mm / 10.0
        create_polycurve(entities, certificate[:points], inverse)
      when :composite
        result[:segments].flat_map do |segment|
          create(entities, segment, tolerance_mm: tolerance_mm, transform: transform,
                 budget_prechecked: budget_prechecked)
        end
      else
        raise "unsupported output type: #{result[:model_type].inspect}"
      end
    end

    # Selected interior vertices must not carry edges outside the replacement
    # set. Otherwise the converted curve could disconnect a neighboring branch.
    def assert_source_topology_safe!(source_edges)
      selected = source_edges.to_h { |edge| [edge, true] }
      degrees = Hash.new(0)
      reason = SketchUpCollector.curve_protection_reason(source_edges)
      raise reason.to_s if reason
      source_edges.each do |edge|
        degrees[edge.start] += 1
        degrees[edge.end] += 1
      end
      raise 'source branch topology is protected' if degrees.values.any? { |degree| degree > 2 }
      degrees.each do |vertex, degree|
        next if degree == 1 # external connections at the two endpoints are retained
        if vertex.respond_to?(:edges) && vertex.edges.any? { |edge| !selected.key?(edge) }
          raise 'unselected adjacent Edge at an interior source vertex is protected'
        end
      end
      true
    end

    def assert_single_chain_connected!(edges)
      raise 'empty source chain' if edges.empty?
      adjacency = Hash.new { |h, key| h[key] = [] }
      edges.each do |edge|
        adjacency[edge.start] << edge
        adjacency[edge.end] << edge
      end
      endpoints = adjacency.values.count { |incident| incident.length == 1 }
      raise 'source selection is not a simple open or closed chain' unless endpoints == 0 || endpoints == 2
      raise 'source selection includes a branch' if adjacency.values.any? { |incident| incident.length > 2 }
      visited = {}
      stack = [edges.first]
      until stack.empty?
        edge = stack.pop
        next if visited[edge]
        visited[edge] = true
        [edge.start, edge.end].each do |vertex|
          adjacency[vertex].each { |neighbor| stack << neighbor unless visited[neighbor] }
        end
      end
      raise 'source selection includes disconnected edges' unless visited.length == edges.length
      true
    end

    # Protect existing, unselected Edges in the owning Entities collection.
    # Geometry creation can merge/split coincident or intersecting edges even
    # if the extension never explicitly deletes those edges.
    def protected_edges(entities, source_edges)
      return [] unless entities.respond_to?(:grep) && defined?(Sketchup::Edge)
      selected = source_edges.to_h { |edge| [edge, true] }
      entities.grep(Sketchup::Edge).reject { |edge| selected.key?(edge) }
    end

    def assert_no_collateral_edge_mutation!(before, created)
      raise 'generated geometry reused an unselected Edge' unless (before & created).empty?
      raise 'generated geometry invalidated an unselected Edge' unless before.all?(&:valid?)
      true
    end

    def replace_transactionally(model, entities, source_edges, result, tolerance_mm: PrecisionStandard::LIMIT_MM,
                                transform: nil, preserve_attributes: true, expected_integrity: nil)
      transform ||= Geom::Transformation.new
      raise 'empty source edge set' if source_edges.nil? || source_edges.empty?
      source_edges = source_edges.uniq
      raise 'source edges do not belong to target Entities context' unless source_edges.all? do |edge|
        edge.parent == entities.parent
      end
      assert_mutation_context_safe!(entities)
      raise 'face boundary conversion is protected' if source_edges.any? { |edge| !edge.faces.empty? }
      raise 'invalid source edge' unless source_edges.all?(&:valid?)
      assert_source_topology_safe!(source_edges)
      assert_single_chain_connected!(source_edges)
      preflight_total_budget!(result, tolerance_mm: tolerance_mm)
      snapshots = preserve_attributes ? snapshot_attributes(source_edges) : []
      untouched = protected_edges(entities, source_edges)
      GeometryIntegrity.verify_preview!(expected_integrity) if expected_integrity
      integrity = if defined?(Sketchup::Edge) && entities.respond_to?(:grep)
                    GeometryIntegrity.snapshot_context(entities, source_edges)
                  end
      context = capture_edit_context(model)
      started = model.start_operation('Lines To Arcs 3.0', true)
      raise 'could not start SketchUp operation' unless started
      begin
        verify_edit_context!(model, context)
        # SketchUp merges geometrically coincident edges. Creating an output
        # over the still-present source may reuse/split those source edges.
        # Remove source *inside the undoable operation*, then create/validate;
        # abort_operation restores source geometry on any failure.
        entities.erase_entities(source_edges)
        created = create(entities, result, tolerance_mm: tolerance_mm, transform: transform,
                         budget_prechecked: true)
        raise 'no output geometry created' if created.nil? || created.empty?
        created.each { |edge| raise 'created edge invalid' unless edge.valid? }
        assert_no_collateral_edge_mutation!(untouched, created)
        apply_attributes(created, snapshots) if preserve_attributes
        GeometryIntegrity.verify_protected!(integrity, created) if integrity
        verify_edit_context!(model, context)
        raise 'SketchUp failed to commit the operation' unless model.commit_operation
        created
      rescue StandardError
        model.abort_operation if started != false
        raise
      end
    end

    # Editing a shared component definition changes every instance. Refuse
    # destructive replacement unless the definition is unique in the used model
    # hierarchy. Live/procedural components are also protected from direct edits.
    # SketchUp operations cannot be nested and changing the editing path may
    # split a user's intended single Undo operation into transparent operations.
    # Only observe the context here; never switch it while the transaction runs.
    def capture_edit_context(model)
      return nil unless model.respond_to?(:active_entities)
      {
        entities: model.active_entities,
        path: model.respond_to?(:active_path) ? (model.active_path || []).map { |item| GeometryIntegrity.identity(item) } : nil
      }
    end

    def verify_edit_context!(model, expected)
      return true unless expected
      actual = capture_edit_context(model)
      raise 'SketchUp editing context changed during conversion' unless actual &&
        actual[:entities].equal?(expected[:entities]) && actual[:path] == expected[:path]
      true
    end

    def assert_mutation_context_safe!(entities,path: [])
      owner = entities.parent
      if owner.respond_to?(:live_component?) && owner.live_component?
        raise 'live component definitions are protected from direct geometry replacement'
      end
      if owner.respond_to?(:procedural?) && owner.procedural?
        raise 'procedural component definitions are protected from direct geometry replacement'
      end
      if owner.respond_to?(:count_used_instances)
        used_instances = owner.count_used_instances
        if used_instances && used_instances > 1
          raise "shared component definition is protected (used instances: #{used_instances}); make the instance unique first"
        end
      end
      # A nested Group may be owned by a Group object even though it lives
      # inside a shared ComponentDefinition. Check every ComponentInstance
      # along the selected/active path, not only Entities#parent.
      if defined?(Sketchup::ComponentInstance)
        Array(path).each do |instance|
          next unless instance.is_a?(Sketchup::ComponentInstance)
          definition=instance.definition
          if definition.respond_to?(:live_component?) && definition.live_component?
            raise 'live component definitions are protected from nested Group recovery'
          end
          if definition.respond_to?(:procedural?) && definition.procedural?
            raise 'procedural component definitions are protected from nested Group recovery'
          end
          if definition.respond_to?(:count_used_instances)
            used=definition.count_used_instances
            if used && used>1
              raise "nested shared component definition is protected (used instances: #{used}); make the instance unique first"
            end
          end
        end
      end
      true
    end

    def create_polycurve(entities, world_points_mm, inverse_transform)
      raise 'polycurve requires at least two points' if world_points_mm.length < 2
      local_points = world_points_mm.map { |p| local_point(p, inverse_transform) }
      edges = entities.add_curve(local_points)
      curve = validate_curve!(edges, Sketchup::Curve)
      raise 'polycurve endpoint count mismatch' if curve.count_edges != edges.length
      # add_curve normally returns its Edges in creation order. Verify each
      # corresponding endpoint rather than scanning every vertex against all
      # generated vertices (the former code was quadratic).
      raise 'polycurve Edge count mismatch' unless edges.length == local_points.length - 1
      eps = 1.0e-7.mm
      edges.each_with_index do |edge, i|
        a, b = local_points[i], local_points[i + 1]
        actual_a, actual_b = edge.start.position, edge.end.position
        direct = actual_a.distance(a) <= eps && actual_b.distance(b) <= eps
        reversed = actual_a.distance(b) <= eps && actual_b.distance(a) <= eps
        raise "polycurve vertex reconstruction mismatch at segment #{i}" unless direct || reversed
      end
      edges
    end


    # For native arcs the displayed Edge chain has a separate chord approximation
    # error. Never silently rely on SketchUp's default 12 segments.
    def arc_segment_count(radius_mm, sweep_radians, tolerance_mm, closed: false, source_bound_mm: nil)
      raise ArgumentError, 'invalid arc tessellation data' unless
        [radius_mm, sweep_radians, tolerance_mm].all? { |v| v.is_a?(Numeric) && v.finite? } &&
        radius_mm > 0.0 && tolerance_mm > 0.0 && sweep_radians.abs > 0.0
      budget = source_bound_mm.nil? ? [tolerance_mm / 10.0, 0.01].min :
               tessellation_budget_mm(tolerance_mm, source_bound_mm)
      raise 'tessellation budget too small' if budget <= 0.0
      # s = 2 R sin^2(delta / 4), using asin to avoid cancellation.
      max_angle = 4.0 * Math.asin(Math.sqrt([budget / (2.0 * radius_mm), 1.0].min))
      raise 'tessellation angle underflow' if max_angle <= 0.0
      count = (sweep_radians.abs / max_angle).ceil
      count = [count, closed ? 24 : 3].max
      # Tighten at floating-point boundary, never undersegment.
      count += 1 while count <= 20_000 && sagitta_bound_mm(radius_mm, sweep_radians, count) > budget
      raise 'native arc requires more than 20,000 segments' if count > 20_000
      count
    end

    # Batch commitment is atomic: every candidate is preflighted against the same
    # model and active context before any destructive edit. No nested operations.
    def replace_batch_transactionally(model, records, tolerance_mm: PrecisionStandard::LIMIT_MM, expected_integrity: nil)
      raise 'empty batch' if records.nil? || records.empty?
      all_edges = []
      edges_by_entities = Hash.new { |h, k| h[k] = [] }
      records.each do |record|
        entities = record.fetch(:entities)
        edges = record.fetch(:source_edges)
        result = record.fetch(:fit)
        raise 'unaccepted candidate' unless result[:accepted]
        preflight_total_budget!(result, tolerance_mm: tolerance_mm)
        raise 'invalid or empty source edges' if edges.empty? || !edges.all?(&:valid?)
        assert_mutation_context_safe!(entities,path:record[:path])
        raise 'face boundary conversion is protected' if edges.any? { |e| !e.faces.empty? }
        raise 'source edges belong to a different target context' unless edges.all? { |e| e.parent == entities.parent }
        assert_single_chain_connected!(edges)
        raise 'duplicate source edges among batch candidates' unless (all_edges & edges).empty?
        all_edges.concat(edges)
        edges_by_entities[entities].concat(edges)
        snapshot = record[:source_vertex_positions]
        if snapshot
          raise 'source geometry changed since preview' unless snapshot.length == record[:source_vertices].length
          record[:source_vertices].each_with_index do |v, i|
            raise 'source vertex invalidated' unless v.valid?
            raise 'source geometry changed since preview' if v.position.distance(snapshot[i]) > 1.0e-7.mm
          end
        end
      end
      # Check the union of selected edges in each context. This permits several
      # accepted chains to share a terminal vertex while protecting junctions
      # connected to unselected source geometry.
      edges_by_entities.each do |entities, edges|
        assert_source_topology_safe!(edges)
        assert_mutation_context_safe!(entities)
      end
      # A preview snapshot already contains a complete immutable Edge inventory.
      # Validate it *again* immediately before opening the operation, then
      # reuse its recorded protected set instead of copying every dictionary
      # and geometry field a second time. SketchUp's Ruby mutation here runs
      # synchronously on its UI thread; later transaction checks catch changes.
      expected_integrity&.each_value { |snapshot| GeometryIntegrity.verify_preview!(snapshot) }
      integrity = edges_by_entities.each_with_object({}) do |(entities, edges), memo|
        next unless defined?(Sketchup::Edge) && entities.respond_to?(:grep)
        snapshot = expected_integrity && expected_integrity[entities]
        if expected_integrity && snapshot.nil?
          raise 'missing preview snapshot for target Entities context'
        end
        if snapshot
          raise 'preview snapshot source set differs from batch' unless
            snapshot[:source_ids] == GeometryIntegrity.edge_identity_set(edges)
          memo[entities] = snapshot
        else
          memo[entities] = GeometryIntegrity.snapshot_context(entities, edges)
        end
      end
      untouched = edges_by_entities.to_h do |entities, edges|
        snapshot = integrity[entities]
        [entities, snapshot ? snapshot.fetch(:protected_refs) : protected_edges(entities, edges)]
      end
      # Attribute snapshots must be captured before any deletion/creation.
      snapshots = records.map { |record| snapshot_attributes(record[:source_edges]) }
      context = capture_edit_context(model)
      started = model.start_operation('线转弧 · 批量转换', true)
      raise 'cannot begin conversion operation' unless started
      begin
        verify_edit_context!(model, context)
        # Delete the full batch before construction, to avoid one output merging
        # with a still-present source Edge belonging to another candidate.
        edges_by_entities.each { |entities, edges| entities.erase_entities(edges) }
        untouched.each_value do |before|
          assert_no_collateral_edge_mutation!(before, [])
        end
        created = []
        created_seen = {}
        created_by_entities = Hash.new { |h, k| h[k] = [] }
        records.each_with_index do |record, index|
          new_edges = create(record[:entities], record[:fit],
                             tolerance_mm: tolerance_mm, transform: record[:transform],
                             budget_prechecked: true)
          raise 'output invalid or missing' if new_edges.nil? || new_edges.empty? || !new_edges.all?(&:valid?)
          # O(output edges), not O(number of candidates * entire context).
          new_edges.each do |edge|
            key = GeometryIntegrity.identity(edge)
            raise 'two converted chains generated overlapping Edges' if created_seen[key]
            created_seen[key] = true
          end
          apply_attributes(new_edges, snapshots[index])
          apply_source_provenance(new_edges, record, snapshots[index])
          fit = record.fetch(:fit)
          budget = PrecisionStandard.assess({source: 0.0, discretization: 0.0,
            fitting: PrecisionStandard.fitting_bound_mm(fit), topology: 0.0})
          new_edges.each do |edge|
            edge.set_attribute('LinesToArcs3 Precision', 'pipeline_budget_json', JSON.generate(budget))
            edge.set_attribute('LinesToArcs3 Precision', 'conversion_limit_mm', tolerance_mm)
            edge.set_attribute('LinesToArcs3 Precision', 'approximate', tolerance_mm > PrecisionStandard::LIMIT_MM)
          end
          created.concat(new_edges)
          created_by_entities[record[:entities]].concat(new_edges)
        end
        raise 'a generated Edge was invalidated by another candidate' unless created.all?(&:valid?)
        untouched.each_value { |before| assert_no_collateral_edge_mutation!(before, created) }
        # Compare the output inventory against the correct owning Entities,
        # not all created Edges across potentially different edit contexts.
        integrity.each do |entities, snapshot|
          GeometryIntegrity.verify_protected!(snapshot, created_by_entities[entities])
        end
        verify_edit_context!(model, context)
        raise 'SketchUp failed to commit the operation' unless model.commit_operation
        created
      rescue StandardError
        model.abort_operation
        raise
      end
    end

    def local_circle_result(result, inverse_transform, scale)
      {
        center: local_point(result[:center], inverse_transform),
        xaxis: local_vector(result[:xaxis], inverse_transform),
        normal: local_vector(result[:normal], inverse_transform),
        radius: result[:radius] / scale,
        sweep: result[:sweep],
        start_point: local_point(result[:start_point], inverse_transform),
        end_point: local_point(result[:end_point], inverse_transform)
      }
    end

    def validate_arc!(edges, result, tolerance_mm, source_bound_mm: nil)
      curve = validate_curve!(edges, Sketchup::ArcCurve)
      validate_native_arc_parameters!(curve, result, tolerance_mm, closed: false)
      ends = assert_curve_chain_topology!(edges, closed: false)
      targets = [result[:start_point], result[:end_point]]
      endpoint_error = targets.map { |target| ends.map { |v| v.position.distance(target) }.min }.max
      raise 'ArcCurve endpoint mismatch' if endpoint_error > [1.0e-6, tolerance_mm * 1.0e-3].min.mm
      assert_native_arc_edge_geometry!(edges, result, tolerance_mm, source_bound_mm: source_bound_mm)
      curve
    end

    def validate_curve!(edges, klass)
      raise 'SketchUp returned no edges' unless edges.is_a?(Array) && !edges.empty?
      raise 'invalid generated edge' unless edges.all?(&:valid?)
      curve = edges.first.curve
      raise "curve type mismatch: #{curve.class}" unless curve.is_a?(klass)
      raise 'generated Edges are not all part of one Curve' unless edges.all? { |edge| edge.curve.equal?(curve) }
      raise 'curve edge count mismatch' unless curve.count_edges == edges.length
      curve
    end

    # Independent acceptance of the returned native ArcCurve data, beyond
    # simply checking that Entities#add_arc or #add_circle returned Edges.
    def validate_native_arc_parameters!(curve, local, tolerance_mm, closed:)
      # Geometry construction should consume a small fraction of the 0.10mm
      # global allowance. Do not use the entire tolerance for center and radius.
      construction_eps_mm = [tolerance_mm * 0.001, 1.0e-6].min
      raise 'ArcCurve center mismatch' if curve.center.distance(local[:center]) > construction_eps_mm.mm
      raise 'ArcCurve radius mismatch' if (curve.radius - local[:radius].mm).abs > construction_eps_mm.mm
      normal = curve.normal
      expected = local[:normal]
      alignment = normal.dot(expected) / (normal.length * expected.length)
      raise 'ArcCurve normal reversed or incorrect' unless alignment.finite? && alignment >= 1.0 - 1.0e-7
      if closed
        raise 'created circle is not circular' unless curve.circular?
      else
        raise 'open arc unexpectedly circular' if curve.circular?
        actual_sweep = curve.end_angle - curve.start_angle
        raise 'ArcCurve sweep angle mismatch' unless actual_sweep.finite? &&
          (actual_sweep - local[:sweep]).abs <= 1.0e-6
      end
      true
    end

    # The input start/end of an open arc must be the degree-1 chain terminals,
    # not just two arbitrary points somewhere in the returned Edge array.
    def assert_curve_chain_topology!(edges, closed:)
      degrees = Hash.new(0)
      edges.each do |edge|
        degrees[edge.start] += 1
        degrees[edge.end] += 1
      end
      raise 'native ArcCurve has a branch' if degrees.values.any? { |n| n != 1 && n != 2 }
      terminals = degrees.select { |_vertex, degree| degree == 1 }.keys
      if closed
        raise 'native circle did not form a closed ring' unless terminals.empty? && degrees.values.all? { |n| n == 2 }
      else
        raise 'native ArcCurve is not an open chain' unless terminals.length == 2
      end
      terminals
    end

    # Detects SketchUp edge splitting, re-welding or a non-circular segment.
    # A tessellation certificate is not enough when other model geometry can
    # interfere with construction.
    def assert_native_arc_edge_geometry!(edges, local, tolerance_mm, source_bound_mm: nil)
      radius_inch = local[:radius].mm
      eps = [tolerance_mm * 0.001, 1.0e-6].min.mm
      n = local[:normal]
      c = local[:center]
      budget = (source_bound_mm.nil? ? [tolerance_mm / 10.0, 0.01].min :
                tessellation_budget_mm(tolerance_mm, source_bound_mm)).mm
      edges.each do |edge|
        a = edge.start.position
        b = edge.end.position
        [a, b].each do |p|
          v = p - c
          raise 'generated ArcCurve has off-radius vertex' if (v.length - radius_inch).abs > eps
          raise 'generated ArcCurve has off-plane vertex' if v.dot(n).abs > eps
        end
        chord = a.distance(b)
        raise 'generated ArcCurve contains degenerate Edge' if chord <= 0.0
        raise 'generated ArcCurve has impossible chord' if chord > 2.0 * radius_inch * (1 + 1.0e-10)
        theta = 2.0 * Math.asin([[chord / (2.0 * radius_inch), 0.0].max, 1.0].min)
        sagitta = 2.0 * radius_inch * Math.sin(theta / 4.0)**2
        raise 'generated ArcCurve tessellation bound exceeded' if sagitta > budget + 1.0e-9.mm
      end
      true
    end

    def snapshot_attributes(edges)
      edges.map do |edge|
        dictionaries = {}
        if edge.attribute_dictionaries
          edge.attribute_dictionaries.each do |dictionary|
            dictionaries[dictionary.name] = dictionary.keys.to_h do |key|
              [key, edge.get_attribute(dictionary.name, key)]
            end
          end
        end
        {
          persistent_id: (edge.persistent_id if edge.respond_to?(:persistent_id)),
          midpoint: Geom::Point3d.new((edge.start.position.x + edge.end.position.x) * 0.5,
                                     (edge.start.position.y + edge.end.position.y) * 0.5,
                                     (edge.start.position.z + edge.end.position.z) * 0.5),
          layer: edge.layer, material: edge.material,
          back_material: (edge.back_material if edge.respond_to?(:back_material)),
          properties: {
            soft: (edge.soft? if edge.respond_to?(:soft?)),
            smooth: (edge.smooth? if edge.respond_to?(:smooth?)),
            hidden: (edge.hidden? if edge.respond_to?(:hidden?)),
            casts_shadows: (edge.casts_shadows? if edge.respond_to?(:casts_shadows?)),
            receives_shadows: (edge.receives_shadows? if edge.respond_to?(:receives_shadows?))
          }.reject { |_key, value| value.nil? },
          dictionaries: dictionaries
        }
      end
    end

    # Persist a trace from each reconstructed Edge to the deleted source
    # Edge IDs and the selected Group/Component instance path. The nearest
    # midpoint is only a per-output-edge hint; the complete source ID set is
    # retained so it is never mistaken for a one-to-one geometric mapping.
    def apply_source_provenance(created_edges, record, snapshots)
      source_ids=snapshots.filter_map { |item| item[:persistent_id] }
                           .map { |value| Integer(value) }.uniq.sort
      path_ids=Array(record[:path]).filter_map do |entity|
        entity.persistent_id if entity.respond_to?(:persistent_id)
      end.map { |value| Integer(value) }
      transform=record[:transform]
      transform_values=transform.respond_to?(:to_a) ? transform.to_a.map(&:to_f) : nil
      dict='LinesToArcs3 Provenance'
      created_edges.each do |edge|
        midpoint=Geom::Point3d.new(
          (edge.start.position.x+edge.end.position.x)*0.5,
          (edge.start.position.y+edge.end.position.y)*0.5,
          (edge.start.position.z+edge.end.position.z)*0.5)
        nearest=snapshots.min_by { |item| item[:midpoint].distance(midpoint) }
        prior_schema=edge.get_attribute(dict,'schema')
        edge.set_attribute(dict,'upstream_schema',prior_schema) if prior_schema && prior_schema!='lta-r83-sketchup-provenance-v1'
        edge.set_attribute(dict,'schema','lta-r83-sketchup-provenance-v1')
        edge.set_attribute(dict,'source_edge_persistent_ids_json',JSON.generate(source_ids))
        edge.set_attribute(dict,'source_edge_count',source_ids.length)
        edge.set_attribute(dict,'source_container_path_persistent_ids_json',JSON.generate(path_ids))
        edge.set_attribute(dict,'source_mapping_method','nearest_source_edge_midpoint_hint')
        edge.set_attribute(dict,'source_geometry_kind',record.dig(:fit,:model_type).to_s)
        edge.set_attribute(dict,'source_coordinate_frame','world_mm')
        edge.set_attribute(dict,'source_transform_json',JSON.generate(transform_values)) if transform_values
        if nearest && nearest[:persistent_id]
          edge.set_attribute(dict,'nearest_source_edge_persistent_id',Integer(nearest[:persistent_id]))
        end
        review_json=record[:topology_review_session_json]
        if review_json
          review_dict='LinesToArcs3 TopologyReview'
          decisions_json=record[:topology_review_decisions_json] || '[]'
          edge.set_attribute(review_dict,'schema','lta-r3-topology-review-v1')
          edge.set_attribute(review_dict,'session_json',review_json)
          edge.set_attribute(review_dict,'decisions_json',decisions_json)
          raise 'topology review metadata readback mismatch' unless
            edge.get_attribute(review_dict,'session_json')==review_json &&
            edge.get_attribute(review_dict,'decisions_json')==decisions_json
        end
      end
      true
    end

    def apply_attributes(created_edges, snapshots)
      return if snapshots.empty?
      created_edges.each do |edge|
        midpoint = Geom::Point3d.new((edge.start.position.x + edge.end.position.x) * 0.5,
                                     (edge.start.position.y + edge.end.position.y) * 0.5,
                                     (edge.start.position.z + edge.end.position.z) * 0.5)
        source = snapshots.min_by { |item| item[:midpoint].distance(midpoint) }
        edge.layer = source[:layer] if source[:layer]
        edge.material = source[:material]
        edge.back_material = source[:back_material] if edge.respond_to?(:back_material=) && source[:back_material]
        source[:properties].each do |property, value|
          setter = "#{property}="
          edge.public_send(setter, value) if edge.respond_to?(setter)
        end
        source[:dictionaries].each do |dictionary_name, values|
          values.each { |key, value| edge.set_attribute(dictionary_name, key, value) }
        end
      end
    end

    def similarity_scale!(transform)
      axes = [transform.xaxis, transform.yaxis, transform.zaxis]
      lengths = axes.map(&:length)
      scale = lengths.sum / 3.0
      tolerance = [scale * 1.0e-8, 1.0e-10].max
      uniform = lengths.all? { |length| (length - scale).abs <= tolerance }
      orthogonal = axes.combination(2).all? do |a, b|
        (a.dot(b)).abs <= [a.length * b.length * 1.0e-8, 1.0e-12].max
      end
      determinant = axes[0].dot(axes[1].cross(axes[2]))
      raise 'non-uniform scale/shear cannot preserve a world-space circular arc in this context' unless uniform && orthogonal
      raise 'mirrored transforms are not supported for native arc output' if determinant <= 0.0
      scale
    end

    def local_point(world_mm, inverse_transform)
      Geom::Point3d.new(world_mm[0].mm, world_mm[1].mm, world_mm[2].mm).transform(inverse_transform)
    end

    def local_vector(world_vector, inverse_transform)
      vector = Geom::Vector3d.new(*world_vector).transform(inverse_transform)
      raise 'transformed vector is degenerate' if vector.length <= 1.0e-12
      vector.normalize
    end
  end
end
