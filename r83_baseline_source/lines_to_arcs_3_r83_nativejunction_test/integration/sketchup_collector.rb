# frozen_string_literal: true
# SketchUp-only input adapter. Converts selected/nested SketchUp edge chains to
# world-space millimetre point arrays while retaining the owning Entities context.
require 'sketchup.rb'

module LinesToArcs3
  module SketchUpCollector
    module_function

    def collect_selection(selection = Sketchup.active_model.selection, model: Sketchup.active_model)
      base_transform = model.respond_to?(:edit_transform) ? model.edit_transform : Geom::Transformation.new
      edge_groups = Hash.new { |h, k| h[k] = [] }
      nested_results = []

      selection.to_a.each do |entity|
        case entity
        when Sketchup::Edge
          parent = entity.parent
          owner_entities = parent.respond_to?(:entities) ? parent.entities : nil
          raise 'cannot resolve selected edge owning Entities context' unless owner_entities
          edge_groups[owner_entities] << entity
        when Sketchup::Group
          walk_entities(entity.entities, base_transform * entity.transformation,
                        nested_results, [entity], [])
        when Sketchup::ComponentInstance
          walk_entities(entity.definition.entities, base_transform * entity.transformation,
                        nested_results, [entity], [entity.definition])
        end
      end

      edge_groups.each do |entities, edges|
        nested_results.concat(chains_for_entities(entities, edges.uniq, base_transform, []))
      end
      nested_results
    end

    def walk_entities(entities, world_transform, output, path, definition_stack)
      edges = entities.grep(Sketchup::Edge)
      output.concat(chains_for_entities(entities, edges, world_transform, path)) unless edges.empty?

      entities.each do |entity|
        case entity
        when Sketchup::Group
          walk_entities(entity.entities, world_transform * entity.transformation,
                        output, path + [entity], definition_stack)
        when Sketchup::ComponentInstance
          definition = entity.definition
          next if definition_stack.any? { |item| item.equal?(definition) }
          walk_entities(definition.entities, world_transform * entity.transformation,
                        output, path + [entity], definition_stack + [definition])
        end
      end
    end

    # Linear-time adjacency construction. The beta.1 implementation scanned the
    # complete edge set once per visited vertex (quadratic for long polylines).
    def chains_for_entities(entities, edges, world_transform, path)
      adjacency = Hash.new { |h, k| h[k] = [] }
      edges.uniq.each do |edge|
        adjacency[edge.start] << edge
        adjacency[edge.end] << edge
      end
      selected_edges = edges.uniq
      remaining = selected_edges.to_h { |edge| [edge, true] }
      output = []
      selected_edges.each do |seed|
        next unless remaining.key?(seed)
        queue = [seed]
        edge_set = []
        vertices_seen = {}
        until queue.empty?
          edge = queue.pop
          next unless remaining.delete(edge)
          edge_set << edge
          [edge.start, edge.end].each do |vertex|
            next if vertices_seen[vertex]
            vertices_seen[vertex] = true
            adjacency[vertex].each { |incident| queue << incident if remaining.key?(incident) }
          end
        end
        vertices = vertices_seen.keys
        degrees = vertices.to_h { |vertex| [vertex, adjacency[vertex].length] }
        if degrees.values.any? { |degree| degree > 2 }
          diagnostics = branch_diagnostics(edge_set, adjacency, world_transform)
          cycle = simple_cycle_core(edge_set, adjacency)
          unless cycle
            output << { accepted: false, reason: :branch_topology, entities: entities,
                        source_edges: edge_set, transform: world_transform, path: path,
                        diagnostic_detail: diagnostics[:detail], diagnostic_points: diagnostics[:points] }
            next
          end
          # Recover only a simple residual cycle from a branch component.
          # Its source graph is copied to a detached Group, never rewired in place.
          cycle_edges, cycle_adjacency = cycle
          branch_edges = edge_set.reject { |edge| cycle_edges.key?(edge) }
          cycle_start = cycle_edges.keys.first.start
          ordered_vertices, ordered_edges = order_chain(cycle_start, cycle_edges.keys, cycle_adjacency, true)
          unless ordered_edges.length == cycle_edges.length
            output << { accepted: false, reason: :chain_order_failed, entities: entities,
                        source_edges: edge_set, transform: world_transform, path: path,
                        diagnostic_detail: diagnostics[:detail], diagnostic_points: diagnostics[:points] }
            next
          end
          if (reason = curve_protection_reason(ordered_edges))
            output << { accepted: false, reason: reason, entities: entities,
                        source_edges: ordered_edges, transform: world_transform, path: path,
                        diagnostic_detail: diagnostics[:detail], diagnostic_points: diagnostics[:points] }
            next
          end
          face_diagnostics = face_boundary_diagnostics(ordered_edges, world_transform)
          junction_vertices = ordered_vertices.select do |vertex|
            vertex.respond_to?(:edges) && vertex.edges.any? { |edge| !cycle_edges.key?(edge) }
          end
          copy_reasons = [:branch_topology]
          copy_reasons << :face_boundary_protected unless face_diagnostics[:details].empty?
          copy_reasons << :unselected_junction_protected unless junction_vertices.empty?
          points = ordered_vertices.map { |vertex| world_point_mm(vertex.position, world_transform) }
          points << points.first.dup if points.last != points.first
          details = [diagnostics[:detail], face_diagnostics[:detail]].compact.reject(&:empty?)
          details << "闭合环接点 #{junction_vertices.map { |v| entity_id(v) }.join(', ')}" unless junction_vertices.empty?
          diagnostic_points = (diagnostics[:points] + face_diagnostics[:points] +
            junction_vertices.map { |v| world_point_mm(v.position, world_transform) }).uniq
          output << { accepted: true, topology: :closed, copy_only: true,
                      copy_only_reasons: copy_reasons, entities: entities,
                      source_edges: ordered_edges, points: points,
                      transform: world_transform, path: path,
                      diagnostic_detail: details.join('；'), diagnostic_points: diagnostic_points }
          unless branch_edges.empty?
            output << { accepted: false, reason: :branch_topology, entities: entities,
                        source_edges: branch_edges, transform: world_transform, path: path,
                        diagnostic_detail: diagnostics[:detail], diagnostic_points: diagnostics[:points] }
          end
          next
        end
        endpoints = vertices.select { |vertex| degrees[vertex] == 1 }
        closed = endpoints.empty? && degrees.values.all? { |degree| degree == 2 }
        unless endpoints.length == 2 || closed
          output << { accepted: false, reason: :invalid_chain_topology, entities: entities,
                      source_edges: edge_set, transform: world_transform, path: path }
          next
        end
        start_vertex = closed ? edge_set.first.start : endpoints.first
        ordered_vertices, ordered_edges = order_chain(start_vertex, edge_set, adjacency, closed)
        unless ordered_edges.length == edge_set.length
          output << { accepted: false, reason: :chain_order_failed, entities: entities,
                      source_edges: edge_set, transform: world_transform, path: path }
          next
        end
        if (reason = curve_protection_reason(edge_set))
          output << { accepted: false, reason: reason, entities: entities,
                      source_edges: edge_set, transform: world_transform, path: path }
          next
        end
        # Face boundaries and junctions stay protected from replacement. They
        # can be fitted only as a detached copy in a new Group.
        face_diagnostics = face_boundary_diagnostics(edge_set, world_transform)
        copy_reasons = []
        copy_reasons << :face_boundary_protected unless face_diagnostics[:details].empty?
        interior_vertices = closed ? ordered_vertices : ordered_vertices[1...-1]
        selected_component = edge_set.to_h { |edge| [edge, true] }
        junction_vertices = interior_vertices.select do |vertex|
          vertex.respond_to?(:edges) && vertex.edges.any? { |edge| !selected_component.key?(edge) }
        end
        copy_reasons << :unselected_junction_protected unless junction_vertices.empty?
        points = ordered_vertices.map { |vertex| world_point_mm(vertex.position, world_transform) }
        points << points.first.dup if closed && points.last != points.first
        details = [face_diagnostics[:detail]].compact.reject(&:empty?)
        details << "未选中连接顶点 #{junction_vertices.map { |v| entity_id(v) }.join(', ')}" unless junction_vertices.empty?
        diagnostic_points = (face_diagnostics[:points] +
          junction_vertices.map { |v| world_point_mm(v.position, world_transform) }).uniq
        output << { accepted: true, topology: closed ? :closed : :open,
                    copy_only: !copy_reasons.empty?, copy_only_reasons: copy_reasons,
                    entities: entities, source_edges: ordered_edges, points: points,
                    transform: world_transform, path: path,
                    diagnostic_detail: details.join('；'), diagnostic_points: diagnostic_points }
      end
      output
    end

    def entity_id(entity)
      entity.respond_to?(:persistent_id) && entity.persistent_id ? entity.persistent_id : entity.object_id
    end

    # Iterative leaf peeling isolates a single simple cycle from tree-like spurs.
    # Multi-cycle cores with branch vertices remain protected and are not guessed.
    def simple_cycle_core(edges, adjacency)
      remaining = edges.to_h { |edge| [edge, true] }
      degree = adjacency.to_h { |vertex, incident| [vertex, incident.count { |edge| remaining.key?(edge) }] }
      queue = degree.select { |_vertex, value| value < 2 }.keys
      cursor = 0
      while cursor < queue.length
        vertex = queue[cursor]
        cursor += 1
        next if degree[vertex] >= 2
        adjacency[vertex].each do |edge|
          next unless remaining.delete(edge)
          other = edge.start.equal?(vertex) ? edge.end : edge.start
          degree[other] -= 1
          queue << other if degree[other] < 2
        end
        degree[vertex] = 0
      end
      return nil if remaining.empty?
      core_adjacency = Hash.new { |hash, key| hash[key] = [] }
      remaining.each_key do |edge|
        core_adjacency[edge.start] << edge
        core_adjacency[edge.end] << edge
      end
      return nil unless core_adjacency.values.all? { |incident| incident.length == 2 }
      visited = {}
      stack = [remaining.keys.first]
      until stack.empty?
        edge = stack.pop
        next if visited[edge]
        visited[edge] = true
        [edge.start, edge.end].each do |vertex|
          core_adjacency[vertex].each { |neighbor| stack << neighbor unless visited[neighbor] }
        end
      end
      return nil unless visited.length == remaining.length
      [remaining, core_adjacency]
    end

    def branch_diagnostics(edges, adjacency, transform)
      vertices = edges.flat_map { |edge| [edge.start, edge.end] }.uniq
      branches = vertices.select { |vertex| adjacency[vertex].length > 2 }
      rows = branches.map do |vertex|
        incident = adjacency[vertex].map do |edge|
          "#{entity_id(edge)}(#{entity_id(edge.start)}-#{entity_id(edge.end)})"
        end.sort
        "分支顶点##{entity_id(vertex)} 坐标=#{world_point_mm(vertex.position, transform).map { |v| v.round(6) }.join(',')} 度数=#{adjacency[vertex].length} 关联边=#{incident.join(',')}"
      end
      { vertices: branches, detail: rows.join('；'),
        points: branches.map { |vertex| world_point_mm(vertex.position, transform) } }
    end

    def face_boundary_diagnostics(edges, transform)
      affected = edges.select { |edge| edge.respond_to?(:faces) && !edge.faces.empty? }
      details = affected.map do |edge|
        face_ids = edge.faces.map { |face| entity_id(face) }.sort
        "边##{entity_id(edge)}(#{entity_id(edge.start)}-#{entity_id(edge.end)}) 关联面=#{face_ids.join(',')}"
      end
      points = affected.flat_map { |edge| [edge.start, edge.end] }.uniq
        .map { |vertex| world_point_mm(vertex.position, transform) }
      { edges: affected, details: details, detail: details.join('；'), points: points }
    end

    def curve_protection_reason(edges)
      curves = edges.filter_map { |edge| edge.curve if edge.respond_to?(:curve) }.uniq
      return :native_arc_protected if curves.any? { |curve| curve.is_a?(Sketchup::ArcCurve) }
      selected = edges.to_h { |edge| [edge, true] }
      return :partial_curve_protected if curves.any? do |curve|
        curve.edges.any? { |edge| !selected.key?(edge) }
      end
      nil
    end

    def order_chain(start_vertex, edges, adjacency, closed)
      ordered_vertices = [start_vertex]
      ordered_edges = []
      used = {}
      current = start_vertex
      previous_edge = nil
      edges.length.times do
        edge = adjacency[current].find { |candidate| !candidate.equal?(previous_edge) && !used[candidate] }
        break unless edge
        ordered_edges << edge
        used[edge] = true
        current = edge.start.equal?(current) ? edge.end : edge.start
        break if closed && current.equal?(start_vertex)
        ordered_vertices << current
        previous_edge = edge
      end
      [ordered_vertices, ordered_edges]
    end

    def world_point_mm(point, transform)
      world = point.transform(transform)
      [world.x.to_mm.to_f, world.y.to_mm.to_f, world.z.to_mm.to_f]
    end

    # Read-only evidence for the historic "25 points invalid" report.
    # Never repairs, drops, coerces, or reorders source coordinates.
    def point_diagnostics(points)
      return { container_class: points.class.name, point_count: nil, valid: false } unless points.is_a?(Array)
      bad = []
      duplicates = 0
      previous = nil
      points.each_with_index do |point, index|
        unless point.is_a?(Array) && point.length == 3
          bad << { index: index, point_class: point.class.name, shape: point.respond_to?(:length) ? point.length : nil }
          next
        end
        invalid_axes = point.each_with_index.filter_map do |value, axis|
          axis_name = %w[X Y Z][axis]
          [axis_name, value.class.name, value.inspect] unless value.is_a?(Numeric) && value.real? && value.finite?
        end
        bad << { index: index, invalid_axes: invalid_axes } unless invalid_axes.empty?
        duplicates += 1 if previous == point
        previous = point
      end
      numeric = points.select { |p| p.is_a?(Array) && p.length == 3 && p.all? { |v| v.is_a?(Numeric) && v.real? && v.finite? } }
      bounds = if numeric.empty?
        nil
      else
        3.times.map { |axis| [numeric.map { |p| p[axis].to_f }.min, numeric.map { |p| p[axis].to_f }.max] }
      end
      { container_class: points.class.name, point_count: points.length,
        point_classes: points.first(3).map { |p| p.class.name },
        coordinate_classes: points.first(3).map { |p| p.respond_to?(:map) ? p.map { |v| v.class.name } : nil },
        invalid_points: bad.first(12), invalid_point_count: bad.length,
        consecutive_duplicate_count: duplicates, bounds_mm: bounds,
        first_point: safe_point(points.first), last_point: safe_point(points.last), valid: bad.empty? }
    rescue StandardError => e
      { container_class: points.class.name, point_count: points.respond_to?(:length) ? points.length : nil,
        valid: false, diagnostic_error: "#{e.class}: #{e.message}" }
    end

    def safe_point(point)
      return { class: point.class.name, inspect: point.inspect } unless point.is_a?(Array)
      point.map do |value|
        value.is_a?(Numeric) && value.real? && value.finite? ? value.to_f : value.inspect
      end
    end
  end
end
