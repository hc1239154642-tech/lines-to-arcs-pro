# frozen_string_literal: true
require 'minitest/autorun'
$LOAD_PATH.unshift(File.expand_path('../lines_to_arcs_3_vectorp1_round3_geom_test/lib', __dir__))
require 'lines_to_arcs3/image_trace'

class R4RawBufferTest < Minitest::Test
  Color=Struct.new(:red,:green,:blue,:alpha)

  class RawBufferImage
    attr_reader :width,:height,:reads
    def initialize(width,height,bits_per_pixel:,row_padding:,row_order:,channel_order:,pattern: :gradient,line_y:nil)
      @width,@height,@bits_per_pixel,@row_padding=width,height,bits_per_pixel,row_padding
      @row_order,@channel_order,@pattern,@line_y=row_order,channel_order,pattern,line_y
      @reads=0
      bpp=bits_per_pixel/8
      stride=width*bpp+row_padding
      bytes=Array.new(stride*height,0)
      height.times do |y|
        width.times do |x|
          rgba=pixel_rgba(x,y)
          row=row_order==:top_down ? y : height-1-y
          offset=row*stride+x*bpp
          channels=channel_order==:bgr ? [rgba[2],rgba[1],rgba[0]] : [rgba[0],rgba[1],rgba[2]]
          channels.each_with_index{|value,i|bytes[offset+i]=value}
          bytes[offset+3]=rgba[3] if bits_per_pixel==32
        end
      end
      @data=bytes.pack('C*').force_encoding(Encoding::BINARY)
    end
    def data;@data;end
    def bits_per_pixel;@bits_per_pixel;end
    def row_padding;@row_padding;end
    def pixel_rgba(x,y)
      if @pattern==:line
        return [0,0,0,255] if y==@line_y
        return [255,255,255,255]
      end
      [(x*37+y*11)%256,(x*13+y*41)%256,(x*29+y*7)%256,255]
    end
    def color_at_uv(u,v,_smooth)
      @reads+=1
      x=(u*@width).floor
      y=((1.0-v)*@height).floor
      Color.new(*pixel_rgba(x,y))
    end
  end

  def unpack(packed)
    [(packed>>24)&255,(packed>>16)&255,(packed>>8)&255,packed&255]
  end

  def test_windows_bgra_bottom_up_with_row_padding
    image=RawBufferImage.new(13,9,bits_per_pixel:32,row_padding:5,row_order: :bottom_up,channel_order: :bgr)
    info=LinesToArcs3::ImageTrace.raw_pixel_reader(image,image.width,image.height,platform: :platform_win)
    refute_nil info
    assert_equal :bottom_up,info[:row_order]
    assert_equal :bgr,info[:channel_order]
    image.height.times do |y|
      image.width.times do |x|
        assert_equal image.pixel_rgba(x,y),unpack(info[:reader].call(x,y))
      end
    end
  end

  def test_macos_rgb_24bit_top_down_with_row_padding
    image=RawBufferImage.new(11,7,bits_per_pixel:24,row_padding:1,row_order: :top_down,channel_order: :rgb)
    info=LinesToArcs3::ImageTrace.raw_pixel_reader(image,image.width,image.height,platform: :platform_osx)
    refute_nil info
    assert_equal :top_down,info[:row_order]
    assert_equal :rgb,info[:channel_order]
    assert_equal image.pixel_rgba(7,5),unpack(info[:reader].call(7,5))
  end

  def test_unknown_platform_and_unverifiable_data_use_safe_fallback
    image=RawBufferImage.new(8,6,bits_per_pixel:24,row_padding:0,row_order: :top_down,channel_order: :rgb)
    assert_nil LinesToArcs3::ImageTrace.raw_pixel_reader(image,8,6,platform:nil)
    uniform=RawBufferImage.new(8,6,bits_per_pixel:24,row_padding:0,row_order: :top_down,channel_order: :rgb,pattern: :line,line_y:99)
    # This fixture is visually uniform, so top-down/bottom-up orientation is ambiguous.
    assert_nil LinesToArcs3::ImageTrace.raw_pixel_reader(uniform,8,6,platform: :platform_osx)
  end

  def test_oversized_scan_guard_runs_before_raw_buffer_materialization
    image=Object.new
    image.define_singleton_method(:width){8001}
    image.define_singleton_method(:height){8000}
    calls=[]
    image.define_singleton_method(:bits_per_pixel){24}
    image.define_singleton_method(:row_padding){0}
    image.define_singleton_method(:data){calls<<:data;raise 'must not materialize'}
    image.define_singleton_method(:color_at_uv){|*|calls<<:color;raise 'must not read'}
    assert_raises(ArgumentError) do
      LinesToArcs3::ImageTrace.from_image_rep(image,platform: :platform_win)
    end
    assert_empty calls
  end

  def test_raw_buffer_fast_path_scans_all_pixels_and_preserves_boundary_stroke
    image=RawBufferImage.new(1101,1100,bits_per_pixel:24,row_padding:0,row_order: :top_down,channel_order: :bgr,pattern: :line,line_y:0)
    result=LinesToArcs3::ImageTrace.from_image_rep(image,min_pixels:10,platform: :platform_win)
    assert_equal :raw_image_rep_data,result[:pixel_reader_mode]
    assert_equal :top_down,result[:raw_row_order]
    assert_equal 1_211_100,result[:source_scan_pixels]
    assert_equal 25,result[:source_scan_tiles]
    assert_equal 1,result[:pixel_stride]
    assert_equal true,result[:all_source_pixels_scanned]
    assert_equal 0,result[:discarded_strokes]
    assert_equal 1,result[:paths].length
    assert_equal 1101,result[:paths].first[:pixel_count]
    assert_operator image.reads,:<,20
  end
end
