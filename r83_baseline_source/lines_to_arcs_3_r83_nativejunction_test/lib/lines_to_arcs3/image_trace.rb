# frozen_string_literal: true
# Image line-art centreline extraction. No SketchUp API dependency.
# Topology-first policy: ambiguous branches are rejected, never guessed.
require_relative 'scale_calibration'
module LinesToArcs3
  module ImageTrace
    module_function

    MAX_PIXELS = 1_210_000
    MAX_ITERATIONS = 120
    # No point-sampling/downsampling is permitted in strict line-preserving mode.
    # Every raw pixel is read; images exceeding safe runtime limits are refused.
    # Only exact source-pixel scans are permitted.  Tiling bounds temporary
    # working memory, not the set of inspected pixels. The hard ceiling protects
    # SketchUp's synchronous Ruby UI from pathological images; exceeding it
    # MUST fail, never yield a partially traced result.
    MAX_SCAN_PIXELS = 64_000_000
    TILE_EDGE = 256
    MAX_SPARSE_INK = 450_000
    THIN_OFFSETS = [[0,-1],[1,-1],[1,0],[1,1],[0,1],[-1,1],[-1,0],[-1,-1]].freeze
    OFFSETS = [[-1,-1],[0,-1],[1,-1],[1,0],[1,1],[0,1],[-1,1],[-1,0]].freeze

    # SketchUp::ImageRep#data exposes raw bytes. On Windows channels are BGR(A);
    # on macOS they are RGB(A). We validate row orientation against color_at_uv
    # before using this path. Any uncertainty falls back to the slower API path.
    def raw_components(data, offset, bits_per_pixel, channel_order)
      c0=data.getbyte(offset)
      c1=data.getbyte(offset+1)
      c2=data.getbyte(offset+2)
      return nil unless c0 && c1 && c2
      alpha=bits_per_pixel==32 ? data.getbyte(offset+3) : 255
      return nil unless alpha
      channel_order==:bgr ? [c2,c1,c0,alpha] : [c0,c1,c2,alpha]
    end

    def detect_raw_row_order(image_rep, data, width, height, row_stride, bits_per_pixel, channel_order)
      samples=[
        [0,0],[width-1,0],[0,height-1],[width-1,height-1],
        [width/2,height/2],[width/3,height/4],[(width*2)/3,(height*3)/4],
        [width/4,(height*3)/4],[(width*3)/4,height/4]
      ].uniq
      scores=[:top_down,:bottom_up].map do |orientation|
        total=0
        max_difference=0
        samples.each do |x,y|
          row=orientation==:top_down ? y : height-1-y
          raw=raw_components(data,row*row_stride+x*(bits_per_pixel/8),bits_per_pixel,channel_order)
          return nil unless raw
          reference=image_rep.color_at_uv((x+0.5)/width.to_f,1.0-(y+0.5)/height.to_f,false)
          return nil unless reference
          expected=[reference.red,reference.green,reference.blue,reference.alpha]
          differences=4.times.map{|i|(raw[i]-expected[i]).abs}
          max_difference=[max_difference,differences.max].max
          total+=differences.sum
        end
        [orientation,total,max_difference]
      end
      valid=scores.select{|entry|entry[2]<=2}
      return nil if valid.empty?
      valid.sort_by!{|entry|entry[1]}
      return nil if valid.length==2 && valid[0][1]==valid[1][1]
      valid[0][0]
    rescue StandardError
      nil
    end

    def raw_pixel_reader(image_rep,width,height,platform:nil)
      channel_order=case platform
                    when :platform_win then :bgr
                    when :platform_osx then :rgb
                    else return nil
                    end
      return nil unless image_rep.respond_to?(:data) && image_rep.respond_to?(:bits_per_pixel) &&
                        image_rep.respond_to?(:row_padding) && image_rep.respond_to?(:color_at_uv)
      bits=image_rep.bits_per_pixel
      return nil unless [24,32].include?(bits)
      padding=image_rep.row_padding
      return nil unless padding.is_a?(Integer) && padding>=0
      data=image_rep.data
      return nil unless data.is_a?(String)
      bytes_per_pixel=bits/8
      row_stride=width*bytes_per_pixel+padding
      return nil unless row_stride>=width*bytes_per_pixel && data.bytesize>=row_stride*height
      orientation=detect_raw_row_order(image_rep,data,width,height,row_stride,bits,channel_order)
      return nil unless orientation
      reader=lambda do |x,y|
        row=orientation==:top_down ? y : height-1-y
        rgba=raw_components(data,row*row_stride+x*bytes_per_pixel,bits,channel_order)
        raise 'ImageRep raw pixel buffer ended unexpectedly' unless rgba
        (rgba[0]<<24)|(rgba[1]<<16)|(rgba[2]<<8)|rgba[3]
      end
      {reader:reader,bits_per_pixel:bits,row_padding:padding,row_stride:row_stride,
       row_order:orientation,channel_order:channel_order}
    rescue StandardError
      nil
    end

    def from_image_rep(image_rep, threshold: 170, max_side: 1100, min_pixels: 10,
                       branch_policy: :reject, progress: nil, polarity: :dark_on_light, platform: nil)
      width = image_rep.width.to_i
      height = image_rep.height.to_i
      raise ArgumentError, 'invalid image dimensions' if width < 2 || height < 2
      raise ArgumentError, 'threshold must be 1..254' unless (1..254).cover?(threshold)
      raise ArgumentError, 'invalid raster stroke polarity' unless [:dark_on_light, :light_on_dark].include?(polarity)
      raise ArgumentError, 'invalid minimum component length' unless min_pixels.is_a?(Integer) && min_pixels >= 2
      pixels_total = width * height
      raise ArgumentError, "image #{width}x#{height} exceeds #{MAX_SCAN_PIXELS} source-pixel safety ceiling; crop/partition the source with overlap" if pixels_total > MAX_SCAN_PIXELS
      # Reject oversized input BEFORE allocating a second full decoded ImageRep#data buffer.
      platform ||= Sketchup.platform if defined?(Sketchup) && Sketchup.respond_to?(:platform)
      raw_reader_info = raw_pixel_reader(image_rep,width,height,platform:platform)
      raw_reader = raw_reader_info && raw_reader_info[:reader]
      # Read source pixels at their native centers; no stride sampling, rescaling
      # or ink-pixel pooling. Work through bounded rectangular tiles while
      # retaining sparse foreground coordinates in ORIGINAL image indices.
      dense = pixels_total <= MAX_PIXELS
      pixels = dense ? Array.new(pixels_total, false) : {}
      ink = 0
      scanned = 0
      tile_count = 0
      each_source_tile(width, height) do |x0, y0, x1, y1|
        tile_count += 1
        (y0...y1).each do |y|
          v = 1.0 - (y + 0.5) / height.to_f
          (x0...x1).each do |x|
            if raw_reader
              packed=raw_reader.call(x,y)
              red=(packed>>24)&255
              green=(packed>>16)&255
              blue=(packed>>8)&255
              alpha_byte=packed&255
            else
              color=image_rep.color_at_uv((x+0.5)/width.to_f,v,false)
              raise ArgumentError,"unreadable source pixel at (#{x},#{y}); refusing incomplete image" unless color
              red,green,blue,alpha_byte=color.red,color.green,color.blue,color.alpha
            end
            # Alpha is COVERAGE of the image pixel, not visible foreground
            # when completely transparent. Composite against the background
            # selected by stroke polarity: WHITE for dark-on-light and BLACK
            # for light-on-dark. A fixed white matte makes fully-transparent
            # pixels look like white ink in light-on-dark mode (LTA-009).
            alpha=alpha_byte.to_f/255.0
            raise ArgumentError,"invalid alpha at (#{x},#{y})" unless alpha.finite? && alpha.between?(0.0,1.0)
            luma=0.2126*red+0.7152*green+0.0722*blue
            matte = polarity == :light_on_dark ? 0.0 : 255.0
            brightness = luma * alpha + matte * (1.0 - alpha)
            raise ArgumentError, "invalid image color at (#{x},#{y})" unless brightness.finite? && brightness.between?(0.0, 255.0)
            next unless polarity == :dark_on_light ? brightness < threshold : brightness > threshold
            ink += 1
            if !dense && ink > MAX_SPARSE_INK
              raise ArgumentError, 'foreground exceeds sparse memory safety budget; no stroke has been discarded'
            end
            pixels[y * width + x] = true
          end
        end
        scanned += (x1 - x0) * (y1 - y0)
        if progress && progress.call(scanned, pixels_total) == false
          raise 'image tracing canceled during source-pixel scan; no partial result'
        end
      end
      raise 'source scan incomplete; refusing a partially sampled image' unless scanned == pixels_total
      raise ArgumentError, 'blank or white image' if ink == 0
      raise ArgumentError, 'solid or inverted image: foreground exceeds 45%' if ink.to_f / pixels_total > 0.45
      result = if pixels.is_a?(Hash)
                 trace_sparse(pixels, width, height, min_pixels: min_pixels, branch_policy: branch_policy)
               else
                 trace_mask(pixels, width, height, min_pixels: min_pixels, branch_policy: branch_policy)
               end
      result.merge(width: width, height: height, sampled_width: width, sampled_height: height,
                   pixel_stride: 1, threshold: threshold, polarity: polarity,
                   raster_downsampled: false, all_source_pixels_scanned: true,
                   source_scan_pixels: scanned, source_scan_tiles: tile_count,
                   source_tile_edge: TILE_EDGE, source_ink_pixels: ink, discarded_strokes: 0,
                   pixel_reader_mode: raw_reader ? :raw_image_rep_data : :color_at_uv,
                   raw_bits_per_pixel: raw_reader_info && raw_reader_info[:bits_per_pixel],
                   raw_row_padding: raw_reader_info && raw_reader_info[:row_padding],
                   raw_row_order: raw_reader_info && raw_reader_info[:row_order],
                   raw_channel_order: raw_reader_info && raw_reader_info[:channel_order])
    end

    # Exact partition of the raster into non-overlapping tile interiors.
    # Adjacency is computed later from GLOBAL pixel indices, so line continuity
    # across tile boundaries is identical to a full-image read.
    def each_source_tile(width, height, tile_edge: TILE_EDGE)
      return enum_for(__method__, width, height, tile_edge: tile_edge) unless block_given?
      raise ArgumentError, 'invalid tile dimensions' unless width > 0 && height > 0 && tile_edge.is_a?(Integer) && tile_edge > 0
      y = 0
      while y < height
        y1 = [y + tile_edge, height].min
        x = 0
        while x < width
          x1 = [x + tile_edge, width].min
          yield x, y, x1, y1
          x = x1
        end
        y = y1
      end
    end

    def trace_sparse(foreground, width, height, min_pixels:, branch_policy: :reject)
      skeleton = thin_sparse(foreground, width, height)
      paths, rejected, coverage = extract_paths_from_foreground(skeleton, width, height,
                                                      min_pixels: min_pixels, branch_policy: branch_policy)
      represented = {}
      paths.each { |p| p[:pixels].each { |x, y| represented[y * width + x] = true } }
      missing = skeleton.count { |i, _| !represented.key?(i) }
      {paths: paths, rejected: rejected, ink_pixels: foreground.length,
       skeleton_pixels: skeleton.length, unrepresented_skeleton_pixels: missing,
       processing_mode: :sparse_full_resolution}.merge(coverage)
    end

    def thin_sparse(source, width, height)
      # Sparse Zhang-Suen, treating out-of-image neighbors as white padding.
      active = source.dup
      iterations = 0
      loop do
        raise 'sparse stroke thinning exceeds iteration safety bound' if iterations >= MAX_ITERATIONS
        iterations += 1
        changed = false
        2.times do |phase|
          removals = []
          active.each_key do |i|
            x = i % width
            y = i / width
            n = THIN_OFFSETS.map do |dx,dy|
              nx = x + dx; ny = y + dy
              nx >= 0 && ny >= 0 && nx < width && ny < height && active.key?(ny * width + nx) ? 1 : 0
            end
            count = n.sum
            next if count < 2 || count > 6
            transitions = 0
            8.times { |j| transitions += 1 if n[j] == 0 && n[(j + 1) % 8] == 1 }
            next unless transitions == 1
            if phase == 0
              next unless n[0]*n[2]*n[4] == 0 && n[2]*n[4]*n[6] == 0
            else
              next unless n[0]*n[2]*n[6] == 0 && n[0]*n[4]*n[6] == 0
            end
            removals << i
          end
          removals.each { |i| active.delete(i) }
          changed ||= !removals.empty?
        end
        break unless changed
      end
      raise 'thinning erased entire foreground; refusing incomplete geometry' if active.empty?
      active
    end

    def trace_mask(mask, width, height, min_pixels: 10, branch_policy: :reject)
      raise ArgumentError, 'invalid bitmap' unless width.is_a?(Integer) && height.is_a?(Integer) && width >= 2 && height >= 2 && mask.size == width * height
      raise ArgumentError, 'image exceeds pixel processing budget' if mask.size > MAX_PIXELS
      raise ArgumentError, 'invalid minimum component length' unless min_pixels.is_a?(Integer) && min_pixels >= 2
      binary = mask.map { |b| b ? 1 : 0 }
      ink = binary.sum
      raise ArgumentError, 'blank or white image' if ink == 0
      raise ArgumentError, 'solid or inverted image: foreground exceeds 45%' if ink.to_f / binary.length > 0.45
      skeleton = thin(binary, width, height)
      paths, rejected, coverage = extract_paths(skeleton, width, height, min_pixels: min_pixels, branch_policy: branch_policy)
      represented = {}
      paths.each { |p| p[:pixels].each { |x, y| represented[y * width + x] = true } }
      missing = skeleton.each_with_index.count { |v, i| v == 1 && !represented.key?(i) }
      {paths: paths, rejected: rejected, ink_pixels: ink, skeleton_pixels: skeleton.sum,
       unrepresented_skeleton_pixels: missing}.merge(coverage)
    end

    def thin(source, width, height)
      # Pad with white pixels so boundary strokes receive the same thinning
      # rules as interior strokes; crop back to the original coordinates.
      padded_width = width + 2
      padded_height = height + 2
      padded = Array.new(padded_width * padded_height, 0)
      height.times do |y|
        width.times { |x| padded[(y + 1) * padded_width + x + 1] = source[y * width + x] }
      end
      pixels = padded
      width, height = padded_width, padded_height
      iterations = 0
      loop do
        raise 'lineart stroke thinning exceeds iteration safety bound' if iterations >= MAX_ITERATIONS
        iterations += 1
        changed = 0
        [0, 1].each do |phase|
          removals = []
          (1...(height - 1)).each do |y|
            (1...(width - 1)).each do |x|
              i = y * width + x
              next if pixels[i] == 0
              n = neighborhood_values(pixels, width, x, y)
              count = n.sum
              next if count < 2 || count > 6
              transitions = 0
              8.times { |j| transitions += 1 if n[j] == 0 && n[(j + 1) % 8] == 1 }
              next unless transitions == 1
              # Zhang-Suen two-pass thinning; n indices N,NE,E,SE,S,SW,W,NW.
              if phase == 0
                next unless n[0] * n[2] * n[4] == 0 && n[2] * n[4] * n[6] == 0
              else
                next unless n[0] * n[2] * n[6] == 0 && n[0] * n[4] * n[6] == 0
              end
              removals << i
            end
          end
          removals.each { |i| pixels[i] = 0 }
          changed += removals.length
        end
        break if changed == 0
      end
      Array.new((width - 2) * (height - 2)) do |i|
        x = i % (width - 2)
        y = i / (width - 2)
        pixels[(y + 1) * width + x + 1]
      end
    end

    def neighborhood_values(mask, width, x, y)
      # N, NE, E, SE, S, SW, W, NW
      [mask[(y-1)*width+x], mask[(y-1)*width+x+1], mask[y*width+x+1],
       mask[(y+1)*width+x+1], mask[(y+1)*width+x], mask[(y+1)*width+x-1],
       mask[y*width+x-1], mask[(y-1)*width+x-1]]
    end

    def extract_paths(skeleton, width, height, min_pixels:, branch_policy: :reject)
      foreground = {}
      skeleton.each_with_index { |v, i| foreground[i] = true if v == 1 }
      extract_paths_from_foreground(foreground, width, height,
                                    min_pixels: min_pixels, branch_policy: branch_policy)
    end

    def extract_paths_from_foreground(foreground, width, height, min_pixels:, branch_policy: :reject)
      raise ArgumentError, 'invalid branch policy' unless [:reject, :split].include?(branch_policy)
      neighbors = {}
      foreground.each_key do |idx|
        x, y = idx % width, idx / width
        adjacent = OFFSETS.filter_map do |dx, dy|
          nx, ny = x + dx, y + dy
          next if nx < 0 || ny < 0 || nx >= width || ny >= height
          ni = ny * width + nx
          next unless foreground.key?(ni)
          # Eliminate diagonal corner-shortcuts when an orthogonal path exists.
          if dx != 0 && dy != 0
            next if foreground.key?(y * width + nx) || foreground.key?(ny * width + x)
          end
          ni
        end
        neighbors[idx] = adjacent.sort
      end
      visited = {}
      paths = []
      rejected = []
      foreground.each_key do |seed|
        next if visited.key?(seed)
        stack = [seed]
        component = []
        visited[seed] = true
        until stack.empty?
          current = stack.pop
          component << current
          neighbors.fetch(current).each do |n|
            next if visited.key?(n)
            visited[n] = true
            stack << n
          end
        end
        if component.length < min_pixels
          rejected << {reason: :short_or_noise, size: component.length}
          next
        end
        branch_count = component.count { |i| neighbors.fetch(i).length > 2 }
        if branch_count > 0
          junctions = component.select { |i| neighbors.fetch(i).length > 2 }
          rejected << {reason: :ambiguous_branch, size: component.length,
                       junction_pixels: branch_count,
                       junction_coordinates: junctions.map { |i| [i % width, i / width] }.first(200),
                       requires_review: true}
          if branch_policy == :split
            paths.concat(split_at_junctions(component, neighbors, width, min_pixels))
          end
          next
        end
        endpoints = component.select { |i| neighbors.fetch(i).length == 1 }
        if endpoints.length == 2
          start = endpoints.min
          closed = false
        elsif endpoints.empty? && component.all? { |i| neighbors.fetch(i).length == 2 }
          start = component.min
          closed = true
        else
          rejected << {reason: :invalid_topology, size: component.length, endpoints: endpoints.length}
          next
        end
        order = [start]
        previous = nil
        seen_on_path = {start => true}
        current = start
        loop do
          choices = neighbors.fetch(current).reject { |n| n == previous }
          break if choices.empty?
          raise 'unexpected ambiguity in traced component' unless choices.length == 1 || (closed && previous.nil? && choices.length == 2)
          next_idx = choices.min
          if closed && next_idx == start
            order << start
            break
          end
          if seen_on_path.key?(next_idx)
            rejected << {reason: :self_intersection, size: component.length}
            order = []
            break
          end
          order << next_idx
          seen_on_path[next_idx] = true
          previous, current = current, next_idx
          break if order.length > component.length + 1
        end
        next if order.empty?
        if (!closed && order.length != component.length) || (closed && order.length != component.length + 1)
          rejected << {reason: :incomplete_traversal, size: component.length}
          next
        end
        paths << {closed: closed, pixels: order.map { |i| [i % width, i / width] }, pixel_count: component.length}
      end
      # Pixel coverage alone is insufficient: a short edge between two junctions
      # can disappear even while both endpoint pixels appear on longer arms.
      # Compare every ORIGINAL skeleton-graph edge with the output edge set.
      source_edges = {}
      neighbors.each do |a, ns|
        ns.each { |b| source_edges[[a, b].minmax] = true if a < b }
      end
      emitted_edges = {}
      paths.each do |path|
        path.fetch(:pixels).each_cons(2) do |first, last|
          a = first[1] * width + first[0]
          b = last[1] * width + last[0]
          key = [a, b].minmax
          raise 'tracer invented a non-skeleton connection' unless source_edges[key]
          emitted_edges[key] = true
        end
      end
      edge_coverage = {
        source_skeleton_edges: source_edges.length,
        represented_skeleton_edges: emitted_edges.length,
        unrepresented_skeleton_edges: source_edges.length - emitted_edges.length
      }
      [paths, rejected, edge_coverage]
    end

    def split_at_junctions(component, neighbors, width, min_pixels)
      # Never choose a connection through a junction. Each branch-bounded
      # segment is an independent candidate; crossing connectivity is unknown.
      edges_seen = {}
      paths = []
      terminals = component.select { |i| neighbors.fetch(i).length != 2 }.sort
      terminals.each do |start|
        neighbors.fetch(start).each do |n|
          eid = [start, n].minmax
          next if edges_seen[eid]
          edges_seen[eid] = true
          order = [start, n]
          prev = start
          current = n
          while neighbors.fetch(current).length == 2
            nxt = (neighbors.fetch(current) - [prev]).first
            break unless nxt
            eid = [current, nxt].minmax
            break if edges_seen[eid]
            edges_seen[eid] = true
            order << nxt
            prev, current = current, nxt
          end
          next if order.length < min_pixels
          # A cycle returning to the same junction is a valid CLOSED stroke;
          # do not mislabel it as an open arc with coincident endpoints.
          loop_at_junction = order.length > 2 && order.first == order.last
          paths << {closed: loop_at_junction, pixels: order.map { |i| [i % width, i / width] },
                    pixel_count: order.length, requires_review: true,
                    ambiguous_junction: true}
        end
      end
      paths
    end

    def calibration_metadata(source_width:, mode:, real_width_mm: nil, point_a: nil,
                             point_b: nil, distance_mm: nil, uncertainty_mm: nil,
                             source_height: nil, paper_width_mm: nil, paper_height_mm: nil,
                             aspect_tolerance: ScaleCalibration::PAPER_ASPECT_TOLERANCE)
      raise ArgumentError, 'image width must be a positive integer' unless source_width.is_a?(Integer) && source_width > 0
      if !source_height.nil? && (!source_height.is_a?(Integer) || source_height <= 0)
        raise ArgumentError, 'image height must be a positive integer'
      end
      mode = mode.to_sym
      reference_pixels = nil
      reference_width_mm = nil
      reference_height_mm = nil
      reference_distance_mm = nil
      reference_point_a = nil
      reference_point_b = nil
      paper_aspect_error_ratio = nil
      scale_x_mm_per_pixel = nil
      scale_y_mm_per_pixel = nil
      scale = case mode
              when :image_width_mm
                v = ScaleCalibration.finite_positive!(real_width_mm, 'image width in mm')
                reference_pixels = source_width.to_f
                reference_width_mm = v
                v / reference_pixels
              when :two_point_mm
                a, b = [point_a, point_b].map do |p|
                  raise ArgumentError, 'invalid calibration point' unless p.is_a?(Array) && p.length == 2 && p.all? { |v| v.is_a?(Numeric) && v.finite? }
                  p.map(&:to_f)
                end
                if source_height
                  [a, b].each do |p|
                    raise ArgumentError, 'calibration point lies outside the image' unless
                      p[0].between?(0.0, source_width - 1.0) && p[1].between?(0.0, source_height - 1.0)
                  end
                else
                  [a, b].each do |p|
                    raise ArgumentError, 'calibration point lies outside the image width' unless p[0].between?(0.0, source_width - 1.0)
                  end
                end
                px_dist = Math.hypot(b[0]-a[0], b[1]-a[1])
                raise ArgumentError, 'two calibration points are identical' if px_dist <= 1.0e-12
                real_dist = ScaleCalibration.finite_positive!(distance_mm, 'known distance in mm')
                reference_pixels = px_dist
                reference_distance_mm = real_dist
                reference_point_a = a
                reference_point_b = b
                real_dist / px_dist
              when :paper_size_mm
                raise ArgumentError, 'paper-size calibration requires source image height' unless source_height
                paper = ScaleCalibration.paper_size(
                  source_width: source_width, source_height: source_height,
                  paper_width_mm: paper_width_mm, paper_height_mm: paper_height_mm,
                  aspect_tolerance: aspect_tolerance
                )
                reference_pixels = [source_width, source_height].min.to_f
                reference_width_mm = paper[:paper_width_mm]
                reference_height_mm = paper[:paper_height_mm]
                reference_distance_mm = [reference_width_mm, reference_height_mm].min
                paper_aspect_error_ratio = paper[:aspect_error_ratio]
                scale_x_mm_per_pixel = paper[:scale_x_mm_per_pixel]
                scale_y_mm_per_pixel = paper[:scale_y_mm_per_pixel]
                paper[:model_units_per_pixel]
              when :pixel_only
                1.0 # one arbitrary display unit per pixel, NOT a real mm scale
              else
                raise ArgumentError, "unknown calibration mode: #{mode}"
              end
      raise ArgumentError, 'invalid scale or image coordinates' unless scale.is_a?(Numeric) && scale.finite? && scale > 0
      raise ArgumentError, 'invalid uncertainty' unless uncertainty_mm.nil? || (uncertainty_mm.is_a?(Numeric) && uncertainty_mm.finite? && uncertainty_mm >= 0)
      raise ArgumentError, 'pixel-only calibration cannot declare mm uncertainty' if mode == :pixel_only && !uncertainty_mm.nil?
      {
        mode: mode, model_units_per_pixel: scale,
        units: mode == :pixel_only ? :uncalibrated_pixel : :mm,
        physically_calibrated: mode != :pixel_only,
        uncertainty_mm: uncertainty_mm,
        scale_uncertainty_mm_per_pixel: uncertainty_mm && reference_pixels ? uncertainty_mm / reference_pixels : nil,
        reference_pixel_distance: reference_pixels,
        image_localization_certified: false,
        reference_width_mm: reference_width_mm,
        reference_height_mm: reference_height_mm,
        reference_real_distance_mm: reference_distance_mm,
        reference_point_a: reference_point_a,
        reference_point_b: reference_point_b,
        paper_aspect_error_ratio: paper_aspect_error_ratio,
        paper_scale_x_mm_per_pixel: scale_x_mm_per_pixel,
        paper_scale_y_mm_per_pixel: scale_y_mm_per_pixel,
        source_width: source_width, source_height: source_height
      }
    end

    # Four distinct error layers. The physical error of a scanned drawing
    # cannot be bounded by geometric curve fitting alone. Unknowns remain
    # nil; a missing uncertainty is NEVER silently assumed to be zero.
    def error_layers(calibration:, fit_output_bounds_mm:, native_readback_bound_mm: nil)
      pitch = calibration.fetch(:model_units_per_pixel)
      raise ArgumentError, 'invalid calibration scale' unless pitch.is_a?(Numeric) && pitch.finite? && pitch > 0
      bounds = Array(fit_output_bounds_mm)
      all_math_known = !bounds.empty? && bounds.all? { |v| v.is_a?(Numeric) && v.finite? && v >= 0 }
      {
        nominal_half_pixel_diagonal_model_units: Math.sqrt(2) * pitch / 2.0,
        raster_line_localization_error_mm: nil,
        scan_distortion_error_mm: nil,
        calibration_reference_uncertainty_mm: calibration[:uncertainty_mm],
        mathematical_fitting_and_tessellation_bound_mm: all_math_known ? bounds.max : nil,
        native_output_readback_bound_mm: native_readback_bound_mm,
        physical_total_error_upper_mm: nil,
        physical_total_certified: false,
        calibration_units: calibration[:units],
        image_localization_certified: false
      }
    end

    def model_points(path, source_width:, source_height:, sampled_width:, sampled_height:,
                     real_width_mm: nil, calibration: nil, origin_mm: [0.0, 0.0, 0.0])
      raise ArgumentError, 'invalid coordinate origin' unless origin_mm.is_a?(Array) && origin_mm.length == 3 && origin_mm.all? { |v| v.is_a?(Numeric) && v.finite? }
      raise ArgumentError, 'invalid source dimensions' unless source_width.is_a?(Integer) && source_height.is_a?(Integer) && source_width > 0 && source_height > 0
      raise ArgumentError, 'invalid sample dimensions' unless sampled_width.is_a?(Integer) && sampled_height.is_a?(Integer) && sampled_width > 0 && sampled_height > 0
      # A path is always expressed in the grid that produced it, not in an
      # assumed continuous coordinate plane. Reject fabricated/outside pixels.
      pixels = path.fetch(:pixels)
      raise ArgumentError, 'empty path' if pixels.nil? || pixels.empty?
      pixels.each do |position|
        raise ArgumentError, 'invalid pixel coordinate' unless position.is_a?(Array) && position.length == 2 && position.all? { |v| v.is_a?(Integer) }
        raise ArgumentError, 'path pixel outside source grid' unless position[0].between?(0, sampled_width - 1) && position[1].between?(0, sampled_height - 1)
      end
      cal = calibration || calibration_metadata(source_width: source_width, mode: :image_width_mm,
                                                real_width_mm: real_width_mm)
      pitch = cal.fetch(:model_units_per_pixel)
      raise ArgumentError, 'invalid calibration scale' unless pitch.is_a?(Numeric) && pitch.finite? && pitch > 0
      # Source pixel centers are authoritative. No aspect distortion when
      # image dimensions are not divisible by a former downsample stride.
      path.fetch(:pixels).map do |x, y|
        sx = (x + 0.5) * source_width.to_f / sampled_width
        sy = (y + 0.5) * source_height.to_f / sampled_height
        [origin_mm[0] + sx * pitch,
         origin_mm[1] + (source_height - sy) * pitch,
         origin_mm[2]]
      end
    end
  end
end
