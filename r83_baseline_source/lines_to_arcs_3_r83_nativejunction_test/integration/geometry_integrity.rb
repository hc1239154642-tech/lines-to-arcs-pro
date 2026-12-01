# frozen_string_literal: true
# Snapshot/compare actual Edge geometry and attributes, not merely valid? state.
# This is an independent acceptance gate; it must not modify the model.
module LinesToArcs3
  module GeometryIntegrity
    module_function

    GEOMETRY_EPS_MM = 1.0e-7

    def identity(entity)
      entity.respond_to?(:persistent_id) ? entity.persistent_id : entity.object_id
    end

    def point_tuple(point)
      return nil unless point && point.respond_to?(:x) && point.respond_to?(:y) && point.respond_to?(:z)
      values = [point.x.to_f, point.y.to_f, point.z.to_f]
      raise 'non-finite Edge coordinate in integrity snapshot' unless values.all?(&:finite?)
      values
    end

    def edge_identity_set(edges)
      edges.map { |e| identity(e) }.sort
    end

    def snapshot_edge(edge, protected_ids = nil)
      raise 'Edge invalid while taking integrity snapshot' unless edge.valid?
      a = point_tuple(edge.start.position) if edge.respond_to?(:start) && edge.start.respond_to?(:position)
      b = point_tuple(edge.end.position) if edge.respond_to?(:end) && edge.end.respond_to?(:position)
      endpoints = (a && b) ? [a, b].sort : nil
      neighbors = nil
      if protected_ids && edge.respond_to?(:start) && edge.respond_to?(:end)
        neighbors = [edge.start, edge.end].map do |vertex|
          if vertex.respond_to?(:edges)
            vertex.edges.select { |e| e.valid? && protected_ids.key?(identity(e)) }
                  .map { |e| identity(e) }.sort
          else
            []
          end
        end.sort
      end
      {
        id: identity(edge), valid: true,
        endpoints: endpoints,
        neighbors: neighbors,
        faces: edge.respond_to?(:faces) ? edge.faces.map { |f| identity(f) }.sort : nil,
        curve: edge.respond_to?(:curve) && edge.curve ? identity(edge.curve) : nil,
        tag: edge.respond_to?(:layer) ? identity_or_value(edge.layer) : nil,
        material: edge.respond_to?(:material) ? identity_or_value(edge.material) : nil,
        back_material: edge.respond_to?(:back_material) ? identity_or_value(edge.back_material) : nil,
        properties: edge_properties(edge),
        attributes: edge_attributes(edge)
      }
    end

    def identity_or_value(value)
      return nil if value.nil?
      # SketchUp materials/tags are model entities and have persistent ids;
      # test doubles may use symbols/strings.
      value.respond_to?(:persistent_id) ? [:persistent, value.persistent_id] :
        value.is_a?(String) || value.is_a?(Numeric) || value.is_a?(Symbol) ? value : value.object_id
    end

    def edge_properties(edge)
      [:soft?, :smooth?, :hidden?, :casts_shadows?, :receives_shadows?].to_h do |name|
        [name, edge.respond_to?(name) ? edge.public_send(name) : :not_supported]
      end
    end

    def attribute_value(value)
      case value
      when NilClass, String, Symbol, Numeric, TrueClass, FalseClass
        value
      when Array
        value.map { |v| attribute_value(v) }
      when Hash
        value.to_a.map { |key, v| [attribute_value(key), attribute_value(v)] }.sort_by(&:to_s)
      else
        tuple = point_tuple(value)
        if tuple
          tuple
        elsif value.respond_to?(:to_a)
          attribute_value(value.to_a)
        else
          identity_or_value(value)
        end
      end
    end

    def edge_attributes(edge)
      return {} unless edge.respond_to?(:attribute_dictionaries)
      dictionaries = edge.attribute_dictionaries
      return {} if dictionaries.nil?
      dictionaries.to_a.map do |dict|
        [dict.name.to_s, dict.keys.sort_by(&:to_s).map do |key|
          [key.to_s, attribute_value(edge.get_attribute(dict.name, key))]
        end]
      end.sort_by(&:first).to_h
    end

    def snapshot_edges(edges)
      ids = edges.to_h { |edge| [identity(edge), true] }
      edges.to_h { |edge| [identity(edge), snapshot_edge(edge, ids)] }
    end

    # Face state must be checked separately. A closed output may create a Face
    # even if none of the unselected Edge objects became invalid. This release
    # intentionally refuses such collateral creation rather than treating it as
    # an implicit, user-approved change. All coordinates are in SU internal inches.
    def snapshot_face(face)
      raise 'Face invalid while taking integrity snapshot' if face.respond_to?(:valid?) && !face.valid?
      {
        id: identity(face),
        edges: face.respond_to?(:edges) ? face.edges.map { |e| identity(e) }.sort : nil,
        vertices: face.respond_to?(:vertices) ? face.vertices.map { |v| point_tuple(v.position) }.sort : nil,
        normal: face.respond_to?(:normal) ? point_tuple(face.normal) : nil,
        area: face.respond_to?(:area) ? face.area.to_f : nil,
        tag: face.respond_to?(:layer) ? identity_or_value(face.layer) : nil,
        material: face.respond_to?(:material) ? identity_or_value(face.material) : nil,
        back_material: face.respond_to?(:back_material) ? identity_or_value(face.back_material) : nil,
        hidden: face.respond_to?(:hidden?) ? face.hidden? : nil,
        attributes: edge_attributes(face)
      }
    end

    # One pass per checkpoint even on models with tens of thousands of entities.
    def entity_inventory(entities)
      edges, faces = [], []
      face_class = defined?(Sketchup::Face) ? Sketchup::Face : nil
      entities.each do |entity|
        if entity.is_a?(Sketchup::Edge)
          edges << entity
        elsif face_class && entity.is_a?(face_class)
          faces << entity
        end
      end
      {edges: edges, faces: faces}
    end

    def snapshot_faces_from(faces)
      faces.to_h { |face| [identity(face), snapshot_face(face)] }
    end

    def snapshot_faces(entities)
      snapshot_faces_from(entity_inventory(entities)[:faces])
    end

    def check_face_snapshots!(expected, current)
      raise 'Face inventory changed during conversion' unless expected.keys.sort == current.keys.sort
      expected.each do |id, left|
        right = current.fetch(id)
        left.each do |field, before|
          after = right[field]
          if field == :vertices || field == :normal
            raise "Face #{field} changed (id #{id})" unless coordinate_array_equal?(before, after)
          elsif field == :area
            next if before.nil? && after.nil?
            delta = before.nil? || after.nil? ? Float::INFINITY : (before - after).abs
            scale = before.nil? ? 0.0 : before.abs
            raise "Face area changed (id #{id})" if delta > [1.0e-12, scale * 1.0e-10].max
          elsif before != after
            raise "Face #{field} changed (id #{id})"
          end
        end
      end
      true
    end

    def coordinate_array_equal?(a, b)
      return a == b if a.nil? || b.nil?
      left = a.is_a?(Array) && a.first.is_a?(Array) ? a.flatten : a
      right = b.is_a?(Array) && b.first.is_a?(Array) ? b.flatten : b
      left.length == right.length && left.zip(right).all? do |x, y|
        (x - y).abs <= GEOMETRY_EPS_MM / 25.4
      end
    end

    def snapshot_context(entities, source_edges)
      raise 'cannot snapshot Entities context' unless entities.respond_to?(:grep)
      found = entity_inventory(entities)
      all_edges = found[:edges]
      selected = source_edges.to_h { |edge| [identity(edge), true] }
      unselected = all_edges.reject { |edge| selected[identity(edge)] }
      {
        entities: entities,
        source_ids: edge_identity_set(source_edges),
        source: snapshot_edges(source_edges),
        protected: snapshot_edges(unselected),
        protected_refs: unselected,
        faces: snapshot_faces_from(found[:faces])
      }
    end

    def check_edge_snapshots!(expected, current, label: 'Edge', eps_mm: GEOMETRY_EPS_MM)
      raise "#{label} identity set changed" unless expected.keys.sort == current.keys.sort
      expected.each do |id, left|
        right = current.fetch(id)
        left.each do |field, value|
          other = right[field]
          if field == :endpoints
            if value && other
              delta = value.flatten.zip(other.flatten).map { |a, b| (a - b).abs }.max || 0.0
              raise "#{label} geometry changed (id #{id})" if delta > eps_mm / 25.4
            elsif value != other
              raise "#{label} coordinate data changed (id #{id})"
            end
          elsif value != other
            raise "#{label} #{field} changed (id #{id})"
          end
        end
      end
      true
    end

    def verify_preview!(snapshot)
      entities = snapshot.fetch(:entities)
      raise 'editing target is no longer valid' unless entities
      found = entity_inventory(entities)
      current_edges = found[:edges]
      all_by_id = current_edges.to_h { |e| [identity(e), e] }
      expected_ids = (snapshot[:source_ids] + snapshot[:protected].keys).sort
      raise 'context Edge set changed after preview' unless all_by_id.keys.sort == expected_ids
      source_refs = snapshot[:source_ids].map { |id| all_by_id.fetch(id) }
      selected = snapshot_edges(source_refs)
      protected = snapshot_edges(snapshot[:protected_refs])
      check_edge_snapshots!(snapshot[:source], selected, label: 'source')
      check_edge_snapshots!(snapshot[:protected], protected, label: 'protected')
      check_face_snapshots!(snapshot.fetch(:faces, {}), snapshot_faces_from(found[:faces]))
      true
    end

    def verify_protected!(snapshot, created)
      originals = snapshot.fetch(:protected_refs)
      raise 'created geometry reused a protected Edge' unless (originals & created).empty?
      raise 'created geometry invalidated a protected Edge' unless originals.all?(&:valid?)
      current = snapshot_edges(originals)
      check_edge_snapshots!(snapshot[:protected], current, label: 'protected')
      found = entity_inventory(snapshot[:entities])
      check_face_snapshots!(snapshot.fetch(:faces, {}), snapshot_faces_from(found[:faces]))

      # Edge splitting can keep the original protected Edge valid while also
      # introducing new Edges not returned by the conversion call. A complete
      # post-operation context inventory catches such silent additions.
      if defined?(Sketchup::Edge)
        created_ids = created.map { |e| identity(e) }
        raise 'created Edge recycled an erased source identity' unless (created_ids & snapshot[:source_ids]).empty?
        expected_ids = snapshot[:protected].keys + created_ids
        actual_ids = found[:edges].map { |e| identity(e) }
        raise 'new or missing Edge outside conversion output' unless actual_ids.sort == expected_ids.sort
      end
      true
    end
  end
end
