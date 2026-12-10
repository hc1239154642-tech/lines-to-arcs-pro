# frozen_string_literal: true
require 'digest'
require 'json'
require 'time'
require_relative 'precision_standard'

module LinesToArcs3
  # Fail-closed guards and durable identity for the one-Group copy workflow.
  module BatchOutputSafety
    module_function

    ALGORITHM_VERSION = 'R8.4'.freeze
    RESULT_SCHEMA = 'lta.result-group.v1'.freeze
    POINT_EPS_MM = PrecisionStandard::NATIVE_MATCH_MM

    def finite_point_mm!(point)
      raise ArgumentError, 'batch endpoint must be a three-coordinate Array' unless point.is_a?(Array) && point.length == 3
      values = point.map do |value|
        raise ArgumentError, 'batch endpoint contains a non-finite coordinate' unless
          value.is_a?(Numeric) && value.real? && value.finite?
        value.to_f
      end
      values
    end

    def distance_mm(a, b)
      Math.sqrt(3.times.sum { |i| (a[i] - b[i])**2 })
    end

    # One SketchUp Entities collection cannot represent two independent native
    # Vertices at the same location. Check both source Vertex identity and
    # world-space chain terminals before opening the output transaction.
    def source_context_key(record)
      Array(record[:path]).map { |entity| persistent_id!(entity, 'source context instance') }
    end

    def source_identity_key(edge, record)
      [source_context_key(record), persistent_id!(edge, 'source Edge')]
    end

    def vertex_identity!(vertex, label)
      persistent_id!(vertex, label)
    end

    def assert_separate_endpoints_safe!(records, epsilon_mm: POINT_EPS_MM)
      raise ArgumentError, 'invalid native topology match tolerance' unless
        epsilon_mm.is_a?(Numeric) && epsilon_mm.finite? && epsilon_mm.positive?
      owners = {}
      buckets = Hash.new { |hash, key| hash[key] = [] }
      records.each_with_index do |record, index|
        context_key = source_context_key(record)
        edges = record.fetch(:source_edges)
        edges.each do |edge|
          [edge.start, edge.end].each do |vertex|
            key = [context_key, vertex_identity!(vertex, 'source Vertex')]
            previous = owners[key]
            if previous && previous != index
              raise ArgumentError,
                "KEEP SEPARATE conflict: source chains #{previous + 1} and #{index + 1} share native Vertex; one result Group cannot preserve separate topology"
            end
            owners[key] = index
          end
        end

        points = record.fetch(:points)
        raise ArgumentError, 'batch source chain has no endpoint coordinates' unless points.is_a?(Array) && points.length >= 2
        [[:start, points.first], [:end, points.last]].each do |side, raw|
          point = finite_point_mm!(raw)
          cell = point.map { |value| (value / epsilon_mm).floor }
          (-1..1).each do |dx|
            (-1..1).each do |dy|
              (-1..1).each do |dz|
                neighbor = [cell[0] + dx, cell[1] + dy, cell[2] + dz]
                buckets[neighbor].each do |prior|
                  next if prior[:record_index] == index
                  if distance_mm(point, prior[:point]) <= epsilon_mm
                    raise ArgumentError,
                      "KEEP SEPARATE conflict: chain #{prior[:record_index] + 1} #{prior[:side]} and chain #{index + 1} #{side} coincide within #{epsilon_mm} mm; a single SketchUp Entities context may weld their Vertex. Entire batch refused before writing."
                  end
                end
              end
            end
          end
          buckets[cell] << { record_index: index, side: side, point: point }
        end
      end
      true
    end


    # Verify actual native topology after SketchUp Entities#add_* has run.
    # This method is called inside the open operation; any conflict aborts it.
    def assert_output_separate_vertex_identity!(edge_groups, epsilon_mm: POINT_EPS_MM)
      owners = {}
      spatial = Hash.new { |hash, key| hash[key] = [] }
      edge_groups.each_with_index do |edges, index|
        raise ArgumentError, 'output chain has no generated Edges' if edges.nil? || edges.empty?
        edges.each do |edge|
          [edge.start, edge.end].each do |vertex|
            vertex_id = vertex_identity!(vertex, 'output Vertex')
            previous = owners[vertex_id]
            if previous && previous != index
              raise ArgumentError,
                "KEEP SEPARATE post-write conflict: output chains #{previous + 1} and #{index + 1} share native Vertex"
            end
            owners[vertex_id] = index
            point = point_signature(vertex.position).map { |value| value * 25.4 }
            cell = point.map { |value| (value / epsilon_mm).floor }
            (-1..1).each do |dx|
              (-1..1).each do |dy|
                (-1..1).each do |dz|
                  spatial[[cell[0] + dx, cell[1] + dy, cell[2] + dz]].each do |prior|
                    next if prior[:chain_index] == index
                    if distance_mm(point, prior[:point]) <= epsilon_mm
                      raise ArgumentError,
                        "KEEP SEPARATE post-write conflict: output chains #{prior[:chain_index] + 1} and #{index + 1} have coincident native vertices"
                    end
                  end
                end
              end
            end
            spatial[cell] << { chain_index: index, point: point }
          end
        end
      end
      true
    end

    def persistent_id!(entity, label)
      id = entity.respond_to?(:persistent_id) ? entity.persistent_id : nil
      raise ArgumentError, "#{label} has no persistent_id; persistent duplicate detection is unavailable" unless
        id.is_a?(Integer) && id.positive?
      id
    end

    def point_signature(point)
      if point.respond_to?(:x) && point.respond_to?(:y) && point.respond_to?(:z)
        [point.x.to_f, point.y.to_f, point.z.to_f]
      elsif point.is_a?(Array) && point.length == 3
        point.map(&:to_f)
      else
        raise ArgumentError, 'cannot fingerprint source Vertex position'
      end
    end

    def transform_signature(transform)
      return (0...16).map { |i| i % 5 == 0 ? 1.0 : 0.0 } if transform.nil?
      values = transform.respond_to?(:to_a) ? transform.to_a : nil
      raise ArgumentError, 'transform does not expose a 4x4 matrix' unless values.is_a?(Array) && values.length == 16
      values.map do |value|
        raise ArgumentError, 'transform matrix contains a non-finite value' unless
          value.is_a?(Numeric) && value.real? && value.finite?
        value.to_f
      end
    end

    FIT_KEYS = %i[model_type algorithm start_point end_point center radius normal xaxis sweep
                  source_point_count max_error].freeze

    def fit_signature(fit)
      raise ArgumentError, 'fit signature requires an accepted result' unless fit.is_a?(Hash) && fit[:accepted]
      signature = FIT_KEYS.each_with_object({}) do |key, result|
        value = fit[key]
        result[key.to_s] = normalize(value) unless value.nil?
      end
      if fit[:model_type] == :composite
        signature['segments'] = Array(fit[:segments]).map { |part| fit_signature(part) }
      end
      signature
    end

    def normalize(value)
      case value
      when Symbol then value.to_s
      when Numeric
        raise ArgumentError, 'non-finite value in result metadata' unless value.real? && value.finite?
        value
      when String, TrueClass, FalseClass, NilClass then value
      when Array then value.map { |item| normalize(item) }
      when Hash
        value.keys.sort_by(&:to_s).each_with_object({}) do |key, result|
          result[key.to_s] = normalize(value[key])
        end
      else
        if value.respond_to?(:x) && value.respond_to?(:y) && value.respond_to?(:z)
          point_signature(value)
        else
          raise ArgumentError, "unsupported value in persistent fit signature: #{value.class}"
        end
      end
    end

    def record_signature(record)
      edges = record.fetch(:source_edges).map do |edge|
        id = persistent_id!(edge, 'source Edge')
        vertices = [edge.start, edge.end].map { |vertex| point_signature(vertex.position) }.sort
        { 'persistent_id' => id, 'vertices_local' => vertices }
      end.sort_by { |item| item['persistent_id'] }
      path = Array(record[:path]).map { |entity| persistent_id!(entity, 'source context instance') }
      {
        'source_edge_ids' => edges.map { |item| item['persistent_id'] },
        'source_geometry' => edges,
        'context_path_ids' => path,
        'source_transform' => transform_signature(record[:transform]),
        'fit' => fit_signature(record.fetch(:fit))
      }
    end

    def canonical_json(value)
      JSON.generate(normalize(value))
    end

    def build_metadata(model, records, target_transform, tolerance_mm:, error_bounds_mm:)
      raise ArgumentError, 'model GUID is required for durable result identity' unless
        model.respond_to?(:guid) && !model.guid.to_s.empty?
      raise ArgumentError, 'one error bound is required for every input chain' unless
        error_bounds_mm.is_a?(Array) && error_bounds_mm.length == records.length &&
        error_bounds_mm.all? { |value| value.is_a?(Numeric) && value.finite? && value >= 0.0 }
      record_rows = records.map { |record| record_signature(record) }
      fingerprint_payload = {
        'schema' => RESULT_SCHEMA,
        'algorithm_version' => ALGORITHM_VERSION,
        'model_guid' => model.guid.to_s,
        'tolerance_mm' => tolerance_mm.to_f,
        'target_transform' => transform_signature(target_transform),
        'records' => record_rows.sort_by do |row|
          [row['source_edge_ids'].join(','), row['context_path_ids'].join(',')]
        end
      }
      fingerprint = Digest::SHA256.hexdigest(canonical_json(fingerprint_payload))

      type_counts = Hash.new(0)
      records.each do |record|
        fit = record.fetch(:fit)
        parts = fit[:model_type] == :composite ? Array(fit[:segments]) : [fit]
        parts.each { |part| type_counts[part.fetch(:model_type).to_s] += 1 }
      end
      source_ids = record_rows.map { |row| row['source_edge_ids'] }
      contexts = record_rows.map { |row| row['context_path_ids'] }
      transforms = record_rows.map do |row|
        { 'source' => row['source_transform'], 'output_context' => fingerprint_payload['target_transform'] }
      end
      source_info = records.each_with_index.map do |record, index|
        {
          'chain_index' => index + 1,
          'source_format' => record[:source_format]&.to_s,
          'source_filename' => record[:source_filename]&.to_s,
          'source_handle' => record[:source_handle]&.to_s,
          'source_edge_ids' => source_ids[index],
          'context_path_ids' => contexts[index]
        }.reject { |_key, value| value.nil? }
      end
      {
        schema: RESULT_SCHEMA,
        algorithm_version: ALGORITHM_VERSION,
        created_at_utc: Time.now.utc.iso8601,
        input_fingerprint_sha256: fingerprint,
        model_guid: model.guid.to_s,
        tolerance_mm: tolerance_mm.to_f,
        source_chain_count: records.length,
        source_edge_count: source_ids.sum(&:length),
        source_edge_ids_json: JSON.generate(source_ids),
        source_contexts_json: JSON.generate(contexts),
        transform_matrices_json: JSON.generate(transforms),
        fit_parameters_json: JSON.generate(record_rows.map { |row| row['fit'] }),
        output_types_json: JSON.generate(type_counts.sort.to_h),
        max_error_bound_mm: error_bounds_mm.max,
        source_info_json: JSON.generate(source_info)
      }
    end
  end
end
