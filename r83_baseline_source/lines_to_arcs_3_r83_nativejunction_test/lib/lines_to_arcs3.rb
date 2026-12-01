# frozen_string_literal: true
require_relative 'lines_to_arcs3/spatial_math'
require_relative 'lines_to_arcs3/bspline_fit'
require_relative 'lines_to_arcs3/helix_fit'
require_relative 'lines_to_arcs3/curve_sampler'
require_relative 'lines_to_arcs3/hybrid_engine'

module LinesToArcs3
  VERSION = '3.0.0-beta.7-lta011-p1-round3-geometry-test.1'.freeze unless const_defined?(:VERSION)
end
