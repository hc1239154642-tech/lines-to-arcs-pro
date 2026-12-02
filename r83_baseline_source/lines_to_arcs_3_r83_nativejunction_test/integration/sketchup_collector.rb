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
          output << { accepted: false, reason: :branch_topology, entities: entities,
                      source_edges: edge_set, transform: world_transform, path: path }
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
        if edge_set.any? { |edge| edge.respond_to?(:faces) && !edge.faces.empty? }
          output << { accepted: false, reason: :face_boundary_protected, entities: entities,
                      source_edges: edge_set, transform: world_transform, path: path }
          next
        end
        if (reason = curve_protection_reason(edge_set))
          output << { accepted: false, reason: reason, entities: entities,
                      source_edges: edge_set, transform: world_transform, path: path }
          next
        end
        # A selected chain may look unbranched even though an unselected Edge is
        # attached to one of its interior vertices. Replacing such a chain
        # would silently disconnect that adjacent geometry.
        interior_vertices = closed ? ordered_vertices : ordered_vertices[1...-1]
        selected_component = edge_set.to_h { |edge| [edge, true] }
        if interior_vertices.any? do |vertex|
             vertex.respond_to?(:edges) && vertex.edges.any? { |e| !selected_component.key?(e) }
           end
          output << { accepted: false, reason: :unselected_junction_protected, entities: entities,
                      source_edges: edge_set, transform: world_transform, path: path }
          next
        end
        points = ordered_vertices.map { |vertex| world_point_mm(vertex.position, world_transform) }
        points << points.first.dup if closed && points.last != points.first
        output << { accepted: true, topology: closed ? :closed : :open,
                    entities: entities, source_edges: ordered_edges, points: points,
                    transform: world_transform, path: path }
      end
      output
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
