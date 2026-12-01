# frozen_string_literal: true
require_relative 'precision_standard'
# Lines To Arcs 3.0.0-beta.9-r5-test.1
# Separate digital geometry error and reference-scale error; never certify
# source physical accuracy or real SketchUp host behavior without evidence.
module LinesToArcs3
  module PrecisionCertificate
    module_function

    DEFAULT_LIMIT_MM = PrecisionStandard::LIMIT_MM

    def field(source, name)
      return nil unless source.is_a?(Hash)
      source.key?(name) ? source[name] : source[name.to_s]
    end

    def nonnegative!(value, name, optional: false)
      return nil if optional && value.nil?
      raise ArgumentError, "#{name} must be a finite nonnegative number" unless value.is_a?(Numeric) && value.finite? && value >= 0.0
      Float(value)
    end

    def reference_length_mm(calibration)
      mode = field(calibration, :mode).to_s
      ref = field(calibration, :reference) || {}
      case mode
      when 'page_width_mm'
        field(ref, :page_width_mm)
      when 'two_point_mm'
        field(ref, :known_distance_mm)
      when 'image_width_mm'
        field(calibration, :reference_width_mm)
      when 'paper_size_mm'
        field(calibration, :reference_real_distance_mm)
      else
        nil # source-unit declarations and pixel-only do not verify plotting scale
      end
    end

    def build(stage_bounds_mm: nil, calibration:, points_mm:, geometry_bound_mm:, tolerance_mm: DEFAULT_LIMIT_MM, source_kind: :vector)
      raise ArgumentError, 'invalid calibration' unless calibration.is_a?(Hash)
      raise ArgumentError, 'invalid model points' unless points_mm.is_a?(Array) && !points_mm.empty?
      tolerance = nonnegative!(tolerance_mm, 'tolerance')
      raise ArgumentError, 'tolerance must be > 0' unless tolerance > 0
      shape = nonnegative!(geometry_bound_mm, 'geometry bound', optional: true)
      max_radius = 0.0
      points_mm.each do |point|
        raise ArgumentError, 'model point needs 2 or 3 coordinates' unless point.is_a?(Array) && [2, 3].include?(point.length)
        raise ArgumentError, 'invalid model point coordinates' unless point.all? { |v| v.is_a?(Numeric) && v.finite? }
        radius = Math.sqrt(point.map { |v| v.to_f**2 }.sum)
        raise ArgumentError, 'model coordinate norm overflowed' unless radius.finite?
        max_radius = [max_radius, radius].max
      end
      ref_uncertainty = field(calibration, :uncertainty_mm)
      ref_uncertainty = field(calibration, :scale_uncertainty_mm) if ref_uncertainty.nil?
      ref_uncertainty = nonnegative!(ref_uncertainty, 'reference uncertainty', optional: true)
      reference = reference_length_mm(calibration)
      reference = Float(reference) if reference.is_a?(Numeric)
      reference = nil unless reference && reference.finite? && reference > 0
      ref_error = nil
      if reference && ref_uncertainty
        ref_error = max_radius * (ref_uncertainty / reference)
        raise ArgumentError, 'scale error bound overflowed' unless ref_error.finite?
      end
      combined = shape && ref_error ? shape + ref_error : nil
      raise ArgumentError, 'combined bound overflowed' if combined && !combined.finite?
      stage_assessment = PrecisionStandard.assess(stage_bounds_mm || {}, limit_mm: tolerance)
      if shape && shape > tolerance
        stage_assessment[:status] = :fail
      end
      reasons = ['source_drawing_physical_accuracy_unverified', 'sketchup_2026_native_readback_unverified']
      reasons << 'digital_geometry_bound_missing' if shape.nil?
      reasons << 'scale_reference_bound_unknown' if ref_error.nil?
      reasons << 'raster_localization_uncertainty_unknown' if source_kind.to_sym == :raster
      {
        'schema' => 'lta-r5-error-certificate-v1',
        'geometry_only_bound_mm' => shape,
        'pipeline_budget' => stage_assessment,
        'reference_scale_error_bound_mm' => ref_error,
        'known_combined_error_bound_mm' => combined,
        'maximum_source_coordinate_radius_mm' => max_radius,
        'reference_length_mm' => reference,
        'reference_uncertainty_mm' => ref_uncertainty,
        'tolerance_mm' => tolerance,
        'geometry_gate_passed' => !shape.nil? && shape <= tolerance,
        'known_combined_gate_passed' => combined.nil? ? nil : combined <= tolerance,
        'physical_total_error_certified' => false,
        'incomplete_evidence' => reasons,
      }
    end
  end
end
