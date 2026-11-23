# frozen_string_literal: true
# Run in SketchUp 2026 Ruby Console AFTER importing fixtures/vector_known_circle.pdf
require "json"
# into a blank, saved SKP with the LTA Vector Import P1 TEST extension.
# Host evidence only; not run by the project development container.
module LTAVectorPDFHostGate
  module_function
  EXPECTED_CENTER = [100.0,100.0,0.0].freeze
  EXPECTED_RADIUS_MM = 30.0
  TOLERANCE_MM = 0.10

  def assert!(condition,message)
    raise "LTA-011 HOST FAIL: #{message}" unless condition
  end

  def xyz_mm(point)
    [point.x.to_f*25.4,point.y.to_f*25.4,point.z.to_f*25.4]
  end
  def point_error(a,b)
    Math.sqrt(a.zip(b).sum { |x,y| (x-y)**2 })
  end
  def verify!
    model=Sketchup.active_model
    assert!(model && model.valid?,'no valid SketchUp model')
    roots=model.entities.grep(Sketchup::Group)
    assert!(roots.length==1,'host sample requires an otherwise empty model with exactly one generated group')
    assert!(model.entities.grep(Sketchup::Edge).empty?,'unexpected root Edge')
    assert!(model.entities.grep(Sketchup::Face).empty?,'unexpected root Face')
    group=roots.first
    dict='LinesToArcs3 VectorImport'
    assert!(group.get_attribute(dict,'page')==1,'wrong page')
    assert!(group.get_attribute(dict,'source_filename')=='vector_known_circle.pdf','wrong PDF source')
    calibration=JSON.parse(group.get_attribute(dict,'calibration_json'))
    assert!(calibration['physically_calibrated']==true,'test PDF must be explicitly physically calibrated')
    assert!((calibration['mm_per_pt']-(200.0/566.92913386)).abs<1e-8,'wrong page-scale calibration')
    assert!(group.get_attribute(dict,'physical_total_error_certified')==false,'must not claim real-world source physical certification')
    strokes=group.entities.grep(Sketchup::Group)
    assert!(strokes.size==2,'expected exactly two source stroke groups')
    all_arcs=strokes.flat_map { |s| s.entities.grep(Sketchup::Edge).map(&:curve).compact }.uniq
                     .select { |curve| curve.is_a?(Sketchup::ArcCurve) }
    assert!(all_arcs.size==1,"expected ONE native ArcCurve, got #{all_arcs.size}")
    circle=all_arcs.first
    assert!((circle.radius.to_f*25.4-EXPECTED_RADIUS_MM).abs<=TOLERANCE_MM,'incorrect native ArcCurve radius')
    assert!(point_error(xyz_mm(circle.center),EXPECTED_CENTER)<=TOLERANCE_MM,'incorrect native ArcCurve center')
    arc_edges=circle.edges
    assert!(arc_edges.size>=8,'native circle has too few segments')
    assert!(arc_edges.all? { |e| e.valid? && e.curve.equal?(circle) },'missing ArcCurve edge membership')
    circle_points=arc_edges.flat_map { |e| [e.start.position,e.end.position] }
    assert!(circle_points.all? { |p| ((point_error(xyz_mm(p),EXPECTED_CENTER)-EXPECTED_RADIUS_MM).abs<=TOLERANCE_MM) },'circle vertex geometry deviates')
    expected_line=[ [40.0/566.92913386*200.0, (566.92913386-400.0)/566.92913386*200.0,0.0],
                    [250.0/566.92913386*200.0,(566.92913386-400.0)/566.92913386*200.0,0.0] ]
    line_group=strokes.find { |s| s.get_attribute(dict,'model_type')=='line' }
    assert!(line_group,'missing true native straight line group')
    edges=line_group.entities.grep(Sketchup::Edge)
    assert!(edges.size==1,'straight line should have exactly one Edge')
    endpoints=[xyz_mm(edges.first.start.position),xyz_mm(edges.first.end.position)]
    aligned=point_error(endpoints[0],expected_line[0])<=TOLERANCE_MM && point_error(endpoints[1],expected_line[1])<=TOLERANCE_MM
    reversed=point_error(endpoints[1],expected_line[0])<=TOLERANCE_MM && point_error(endpoints[0],expected_line[1])<=TOLERANCE_MM
    assert!(aligned || reversed,'wrong native line endpoints')
    puts 'LTA-011 HOST PASS: exactly 1 native ArcCurve (R30 mm center 100,100), exactly 1 native straight Edge, root isolation and metadata.'
    true
  end
end
# Manual execution after import: LTAVectorPDFHostGate.verify!
