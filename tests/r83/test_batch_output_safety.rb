# frozen_string_literal: true
require 'minitest/autorun'
require_relative '../../r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test/lib/lines_to_arcs3/batch_output_safety'

class R83BatchOutputSafetyTest < Minitest::Test
  Point = Struct.new(:x, :y, :z)
  Vertex = Struct.new(:persistent_id, :position)
  class Edge
    attr_reader :persistent_id, :start, :end
    def initialize(id, a, b); @persistent_id, @start, @end = id, a, b; end
  end
  class Transform
    def initialize(values); @values = values; end
    def to_a; @values; end
  end
  Model = Struct.new(:guid)

  def identity_transform
    Transform.new([1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1])
  end

  def record(id:, a:, b:, transform: nil, path: [], fit: nil)
    va = Vertex.new(id * 10 + 1, Point.new(*a))
    vb = Vertex.new(id * 10 + 2, Point.new(*b))
    edge = Edge.new(id, va, vb)
    fit ||= { accepted: true, model_type: :line, algorithm: :strict_line,
              start_point: a, end_point: b, max_error: 0.0 }
    { source_edges: [edge], entities: Object.new, points: [a, b],
      path: path, transform: transform || identity_transform, fit: fit }
  end

  def test_shared_native_vertex_between_records_refuses_entire_batch
    shared = Vertex.new(99, Point.new(0.0, 0.0, 0.0))
    a = Edge.new(1, Vertex.new(11, Point.new(-10.0, 0.0, 0.0)), shared)
    b = Edge.new(2, shared, Vertex.new(22, Point.new(0.0, 10.0, 0.0)))
    rows = [
      { source_edges: [a], points: [[-10.0,0.0,0.0],[0.0,0.0,0.0]] },
      { source_edges: [b], points: [[0.0,0.0,0.0],[0.0,10.0,0.0]] }
    ]
    error = assert_raises(ArgumentError) { LinesToArcs3::BatchOutputSafety.assert_separate_endpoints_safe!(rows) }
    assert_match(/share native Vertex/, error.message)
  end

  def test_coincident_coordinates_with_distinct_vertices_refuse_keep_separate
    rows = [
      record(id: 1, a: [-10.0,0.0,0.0], b: [0.0,0.0,0.0]),
      record(id: 2, a: [0.0,0.0,0.0], b: [0.0,10.0,0.0])
    ]
    error = assert_raises(ArgumentError) { LinesToArcs3::BatchOutputSafety.assert_separate_endpoints_safe!(rows) }
    assert_match(/coincide within/, error.message)
  end

  def test_noncoincident_records_remain_eligible_for_one_group
    rows = [
      record(id: 1, a: [-10.0,0.0,0.0], b: [0.0,0.0,0.0]),
      record(id: 2, a: [0.0,1.0,0.0], b: [0.0,10.0,0.0])
    ]
    assert LinesToArcs3::BatchOutputSafety.assert_separate_endpoints_safe!(rows)
  end

  def test_closed_chain_does_not_conflict_with_its_own_repeated_endpoint
    row = record(id: 1, a: [0.0,0.0,0.0], b: [10.0,0.0,0.0])
    row[:points] = [[0.0,0.0,0.0],[10.0,0.0,0.0],[0.0,0.0,0.0]]
    assert LinesToArcs3::BatchOutputSafety.assert_separate_endpoints_safe!([row])
  end

  def test_fingerprint_changes_with_rotation_mirror_scale_and_translation
    base = record(id: 1, a: [0.0,0.0,0.0], b: [10.0,0.0,0.0])
    model = Model.new('model-guid')
    base_hash = LinesToArcs3::BatchOutputSafety.build_metadata(
      model, [base], identity_transform, tolerance_mm: 0.1, error_bounds_mm: [0.00001]
    )[:input_fingerprint_sha256]
    matrices = [
      [0,-1,0,0, 1,0,0,0, 0,0,1,0, 0,0,0,1],
      [-1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1],
      [2,0,0,0, 0,0.5,0,0, 0,0,1,0, 0,0,0,1],
      [1,0,0,20, 0,1,0,0, 0,0,1,0, 0,0,0,1]
    ]
    matrices.each do |matrix|
      value = LinesToArcs3::BatchOutputSafety.build_metadata(
        model, [base], Transform.new(matrix), tolerance_mm: 0.1, error_bounds_mm: [0.00001]
      )[:input_fingerprint_sha256]
      refute_equal base_hash, value
    end
  end

  def test_fingerprint_changes_when_source_transform_tolerance_or_model_guid_changes
    row = record(id: 1, a: [0.0,0.0,0.0], b: [10.0,0.0,0.0])
    model = Model.new('model-guid')
    baseline = LinesToArcs3::BatchOutputSafety.build_metadata(
      model, [row], identity_transform, tolerance_mm: 0.1, error_bounds_mm: [0.00001]
    )[:input_fingerprint_sha256]
    moved_source = row.merge(transform: Transform.new(
      [1,0,0,25, 0,1,0,0, 0,0,1,0, 0,0,0,1]
    ))
    changed_tolerance = LinesToArcs3::BatchOutputSafety.build_metadata(
      model, [row], identity_transform, tolerance_mm: 0.2, error_bounds_mm: [0.00001]
    )[:input_fingerprint_sha256]
    changed_model = LinesToArcs3::BatchOutputSafety.build_metadata(
      Model.new('another-model-guid'), [row], identity_transform,
      tolerance_mm: 0.1, error_bounds_mm: [0.00001]
    )[:input_fingerprint_sha256]
    changed_source_transform = LinesToArcs3::BatchOutputSafety.build_metadata(
      model, [moved_source], identity_transform, tolerance_mm: 0.1,
      error_bounds_mm: [0.00001]
    )[:input_fingerprint_sha256]
    [changed_tolerance, changed_model, changed_source_transform].each do |value|
      refute_equal baseline, value
    end
  end

  def test_fingerprint_changes_when_source_edge_or_fit_parameters_change
    row = record(id: 1, a: [0.0,0.0,0.0], b: [10.0,0.0,0.0])
    model = Model.new('model-guid')
    first = LinesToArcs3::BatchOutputSafety.build_metadata(
      model, [row], identity_transform, tolerance_mm: 0.1, error_bounds_mm: [0.00001]
    )[:input_fingerprint_sha256]
    changed_source = record(id: 2, a: [0.0,0.0,0.0], b: [10.0,0.0,0.0])
    changed_fit = record(id: 1, a: [0.0,0.0,0.0], b: [10.0,0.0,0.0],
      fit: { accepted: true, model_type: :line, algorithm: :strict_line_v2,
             start_point: [0.0,0.0,0.0], end_point: [10.0,0.0,0.0], max_error: 0.0 })
    [changed_source, changed_fit].each do |candidate|
      value = LinesToArcs3::BatchOutputSafety.build_metadata(
        model, [candidate], identity_transform, tolerance_mm: 0.1, error_bounds_mm: [0.00001]
      )[:input_fingerprint_sha256]
      refute_equal first, value
    end
  end

  def test_metadata_records_output_types_error_bound_and_source_ids
    row = record(id: 7, a: [0.0,0.0,0.0], b: [10.0,0.0,0.0])
    meta = LinesToArcs3::BatchOutputSafety.build_metadata(
      Model.new('model-guid'), [row], identity_transform,
      tolerance_mm: 0.1, error_bounds_mm: [0.0123]
    )
    assert_equal 'lta.result-group.v1', meta[:schema]
    assert_equal 1, meta[:source_chain_count]
    assert_equal 1, meta[:source_edge_count]
    assert_equal 0.0123, meta[:max_error_bound_mm]
    assert_equal '{"line":1}', meta[:output_types_json]
    assert_equal [[7]], JSON.parse(meta[:source_edge_ids_json])
    assert_match(/\A[0-9a-f]{64}\z/, meta[:input_fingerprint_sha256])
    assert_equal 'R8.4', meta[:algorithm_version]
    assert_equal [[7]], JSON.parse(meta[:source_edge_ids_json])
    assert_equal [[]], JSON.parse(meta[:source_contexts_json])
    assert_equal 1, JSON.parse(meta[:transform_matrices_json]).length
    assert_equal 1, JSON.parse(meta[:fit_parameters_json]).length
    assert_equal [[7]], JSON.parse(meta[:source_info_json]).map { |item| item['source_edge_ids'] }
  end

  def test_post_write_guard_rejects_shared_native_vertex_between_chains
    shared = Vertex.new(99, Point.new(0.0,0.0,0.0))
    left = Edge.new(1, Vertex.new(11,Point.new(-1.0,0.0,0.0)), shared)
    right = Edge.new(2, shared, Vertex.new(22,Point.new(0.0,1.0,0.0)))
    error = assert_raises(ArgumentError) do
      LinesToArcs3::BatchOutputSafety.assert_output_separate_vertex_identity!([[left],[right]])
    end
    assert_match(/share native Vertex/, error.message)
  end

  def test_post_write_guard_rejects_coincident_distinct_vertices_between_chains
    a1 = Vertex.new(1,Point.new(0.0,0.0,0.0))
    a2 = Vertex.new(2,Point.new(1.0,0.0,0.0))
    b1 = Vertex.new(3,Point.new(0.0,0.0,0.0))
    b2 = Vertex.new(4,Point.new(0.0,1.0,0.0))
    error = assert_raises(ArgumentError) do
      LinesToArcs3::BatchOutputSafety.assert_output_separate_vertex_identity!([
        [Edge.new(11,a1,a2)],[Edge.new(12,b1,b2)]
      ])
    end
    assert_match(/coincident native vertices/, error.message)
  end

  def test_post_write_guard_allows_shared_vertices_within_one_chain
    shared = Vertex.new(9,Point.new(1.0,0.0,0.0))
    a = Edge.new(1,Vertex.new(1,Point.new(0.0,0.0,0.0)),shared)
    b = Edge.new(2,shared,Vertex.new(2,Point.new(2.0,0.0,0.0)))
    assert LinesToArcs3::BatchOutputSafety.assert_output_separate_vertex_identity!([[a,b]])
  end

  def test_shared_component_definition_vertex_is_scoped_by_instance_path
    shared = Vertex.new(99, Point.new(0.0,0.0,0.0))
    edge = Edge.new(91, Vertex.new(98,Point.new(-1.0,0.0,0.0)), shared)
    first_path = Struct.new(:persistent_id).new(501)
    second_path = Struct.new(:persistent_id).new(502)
    first = {source_edges:[edge], points:[[-1.0,0.0,0.0],[0.0,0.0,0.0]], path:[first_path]}
    second = {source_edges:[edge], points:[[100.0,0.0,0.0],[101.0,0.0,0.0]], path:[second_path]}
    assert LinesToArcs3::BatchOutputSafety.assert_separate_endpoints_safe!([first,second])
    refute_equal LinesToArcs3::BatchOutputSafety.source_identity_key(edge,first),
                 LinesToArcs3::BatchOutputSafety.source_identity_key(edge,second)
  end

  def test_same_source_edge_in_same_instance_context_has_same_identity
    row = record(id: 1, a: [0.0,0.0,0.0], b: [10.0,0.0,0.0])
    first = Struct.new(:persistent_id).new(701)
    second = Struct.new(:persistent_id).new(702)
    left = LinesToArcs3::BatchOutputSafety.source_identity_key(row[:source_edges].first,
      row.merge(path:[first]))
    same = LinesToArcs3::BatchOutputSafety.source_identity_key(row[:source_edges].first,
      row.merge(path:[first]))
    right = LinesToArcs3::BatchOutputSafety.source_identity_key(row[:source_edges].first,
      row.merge(path:[second]))
    assert_equal left, same
    refute_equal left, right
  end

  def test_fingerprint_changes_when_component_instance_path_changes
    row = record(id: 1, a: [0.0,0.0,0.0], b: [10.0,0.0,0.0])
    model = Model.new('model-guid')
    one = Struct.new(:persistent_id).new(801)
    two = Struct.new(:persistent_id).new(802)
    hashes = [one,two].map do |instance|
      LinesToArcs3::BatchOutputSafety.build_metadata(
        model,[row.merge(path:[instance])],identity_transform,
        tolerance_mm:0.1,error_bounds_mm:[0.00001]
      )[:input_fingerprint_sha256]
    end
    refute_equal hashes[0], hashes[1]
  end



  def test_different_instance_paths_do_not_bypass_world_endpoint_collision
    one = Struct.new(:persistent_id).new(901)
    two = Struct.new(:persistent_id).new(902)
    first = record(id:1,a:[0.0,0.0,0.0],b:[10.0,0.0,0.0],path:[one])
    second = record(id:2,a:[10.0,0.0,0.0],b:[10.0,10.0,0.0],path:[two])
    error = assert_raises(ArgumentError) do
      LinesToArcs3::BatchOutputSafety.assert_separate_endpoints_safe!([first,second])
    end
    assert_match(/coincide within/,error.message)
  end

  def test_fingerprint_is_independent_of_record_order
    model = Model.new('model-guid')
    first_path = Struct.new(:persistent_id).new(1001)
    second_path = Struct.new(:persistent_id).new(1002)
    first = record(id:1,a:[0.0,0.0,0.0],b:[10.0,0.0,0.0],path:[first_path])
    second = record(id:2,a:[100.0,0.0,0.0],b:[110.0,0.0,0.0],path:[second_path])
    a = LinesToArcs3::BatchOutputSafety.build_metadata(
      model,[first,second],identity_transform,tolerance_mm:0.1,error_bounds_mm:[0.0,0.0]
    )[:input_fingerprint_sha256]
    b = LinesToArcs3::BatchOutputSafety.build_metadata(
      model,[second,first],identity_transform,tolerance_mm:0.1,error_bounds_mm:[0.0,0.0]
    )[:input_fingerprint_sha256]
    assert_equal a,b
  end


end
