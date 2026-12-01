# frozen_string_literal: true
require_relative 'precision_standard'
# Explicit, conservative scale calibration primitives shared by raster and vector import.
# This module never guesses missing units or stretches X/Y independently.
module LinesToArcs3
  module ScaleCalibration
    module_function
    PAPER_ASPECT_TOLERANCE = PrecisionStandard::PAPER_ASPECT_FRACTION
    PAPER_FORMATS_MM = {
      'A0 portrait'=>[841.0,1189.0], 'A0 landscape'=>[1189.0,841.0],
      'A1 portrait'=>[594.0,841.0], 'A1 landscape'=>[841.0,594.0],
      'A2 portrait'=>[420.0,594.0], 'A2 landscape'=>[594.0,420.0],
      'A3 portrait'=>[297.0,420.0], 'A3 landscape'=>[420.0,297.0],
      'A4 portrait'=>[210.0,297.0], 'A4 landscape'=>[297.0,210.0],
      'A5 portrait'=>[148.0,210.0], 'A5 landscape'=>[210.0,148.0],
      'Custom'=>nil
    }.freeze
    SOURCE_UNIT_MM = {
      'mm'=>1.0, 'millimeter'=>1.0, 'millimeters'=>1.0, 'millimetre'=>1.0, 'millimetres'=>1.0,
      'cm'=>10.0, 'centimeter'=>10.0, 'centimeters'=>10.0, 'centimetre'=>10.0, 'centimetres'=>10.0,
      'm'=>1000.0, 'meter'=>1000.0, 'meters'=>1000.0, 'metre'=>1000.0, 'metres'=>1000.0,
      'in'=>25.4, 'inch'=>25.4, 'inches'=>25.4, 'ft'=>304.8, 'foot'=>304.8, 'feet'=>304.8,
      'pt'=>25.4/72.0, 'pdf_pt'=>25.4/72.0, 'px'=>25.4/96.0, 'css_px'=>25.4/96.0
    }.freeze

    def finite_positive!(value,label)
      number=Float(value)
      raise ArgumentError,"#{label} must be finite and > 0" unless number.finite? && number>0.0
      number
    rescue TypeError,ArgumentError
      raise ArgumentError,"#{label} must be finite and > 0"
    end

    def normalize_unit(unit)
      key=unit.to_s.strip.downcase
      raise ArgumentError,'source unit must be explicitly selected' if key.empty? || key=='select unit'
      key='pdf_pt' if key=='pdf point'
      key='css_px' if key=='css pixel'
      raise ArgumentError,"unsupported source unit: #{unit}" unless SOURCE_UNIT_MM.key?(key)
      key
    end

    def unit_factor(unit)
      SOURCE_UNIT_MM.fetch(normalize_unit(unit))
    end

    def paper_size(source_width:,source_height:,paper_width_mm:,paper_height_mm:,
                   aspect_tolerance:PAPER_ASPECT_TOLERANCE)
      unless source_width.is_a?(Integer) && source_height.is_a?(Integer) && source_width>0 && source_height>0
        raise ArgumentError,'source image dimensions must be positive integers'
      end
      pw=finite_positive!(paper_width_mm,'paper width in mm')
      ph=finite_positive!(paper_height_mm,'paper height in mm')
      tolerance=Float(aspect_tolerance)
      raise ArgumentError,'aspect tolerance must be between 0 and 0.02' unless tolerance.finite? && tolerance.between?(0.0,0.02)
      sx=pw/source_width.to_f
      sy=ph/source_height.to_f
      mismatch=(sx-sy).abs/[sx,sy].max
      if mismatch>tolerance
        raise ArgumentError,format('paper/image aspect mismatch %.4f%% exceeds %.3f%%; check paper orientation, crop or scan distortion',mismatch*100.0,tolerance*100.0)
      end
      scale=Math.sqrt(sx*sy)
      raise ArgumentError,'paper calibration scale is not finite and positive' unless scale.finite? && scale>0.0
      {model_units_per_pixel:scale,scale_x_mm_per_pixel:sx,scale_y_mm_per_pixel:sy,
       aspect_error_ratio:mismatch,paper_width_mm:pw,paper_height_mm:ph,
       source_width:source_width,source_height:source_height,physically_calibrated:true,isotropic:true}
    end
  end
end
