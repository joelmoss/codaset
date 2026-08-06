# frozen_string_literal: true

require 'tmpdir'

# Regenerates every browser and PWA icon in public/ from the single source mark at
# public/images/mark.svg. Run it whenever the mark changes — the outputs are committed, so nothing
# rasterises at boot or request time.
#
# Rasterisation uses macOS `sips`, the only SVG-capable converter guaranteed present on a stock dev
# machine (no ImageMagick or librsvg dependency). The ICO is assembled by hand: a 6-byte header, a
# 16-byte directory entry per image, then the PNG payloads concatenated. PNG-in-ICO is understood
# by every browser still shipping.
module Favicons
  SOURCE = Rails.public_path.join('images/mark.svg')
  DEST = Rails.public_path

  # Standalone PNGs, keyed by pixel size. 180 is the only apple-touch-icon iOS asks for; 192 and
  # 512 are the sizes referenced by public/site.webmanifest.
  PNGS = { 180 => 'apple-touch-icon.png', 192 => 'icon-192.png', 512 => 'icon.png' }.freeze

  # Sizes embedded in favicon.ico. 48 is used by Windows taskbar pins and some feed readers.
  ICO_SIZES = [16, 32, 48].freeze

  # Android maskable icons are cropped to an arbitrary shape, so the mark has to sit inside a
  # circular safe zone of ~80% diameter. A 60% linear scale clears it with room to spare.
  MASKABLE_SIZE = 512
  MASKABLE_SCALE = 0.6
  MASKABLE_BACKGROUND = '#000'

  module_function

  def generate
    abort 'sips not found — this task needs macOS' if !system('which', 'sips', out: File::NULL)

    svg = SOURCE.read

    Dir.mktmpdir do |tmp|
      PNGS.each { |size, name| rasterise resize(svg, size), DEST.join(name), tmp }
      rasterise maskable(svg), DEST.join('icon-maskable.png'), tmp

      images = ICO_SIZES.to_h do |size|
        path = File.join(tmp, "ico-#{size}.png")
        rasterise resize(svg, size), path, tmp
        [size, File.binread(path)]
      end
      write_ico images, DEST.join('favicon.ico')
    end

    # The SVG favicon is the source mark served verbatim — modern browsers prefer it over the ICO.
    DEST.join('icon.svg').write(svg)

    [*PNGS.values, 'icon-maskable.png', 'favicon.ico', 'icon.svg']
  end

  # Returns +svg+ with explicit pixel dimensions on the root element, so sips rasterises at the
  # target size rather than upscaling from the intrinsic viewBox size.
  def resize(svg, size)
    svg.sub(root_element(svg)) do |root|
      root.gsub(/\s(?:width|height)="[^"]*"/, '')
          .sub('<svg', %(<svg width="#{size}" height="#{size}"))
    end
  end

  # Wraps the mark in a full-bleed background and shrinks it into the maskable safe zone.
  def maskable(svg)
    viewbox = root_element(svg)[/viewBox="([^"]*)"/, 1] || '0 0 36 36'
    _, _, width, height = viewbox.split.map(&:to_f)
    inner = svg[%r{<svg\b[^>]*>(.*)</svg>}m, 1]
    inset = ->(extent) { extent * (1 - MASKABLE_SCALE) / 2 }

    <<~SVG
      <svg xmlns="http://www.w3.org/2000/svg" width="#{MASKABLE_SIZE}" height="#{MASKABLE_SIZE}"
           viewBox="#{viewbox}">
        <rect width="#{width}" height="#{height}" fill="#{MASKABLE_BACKGROUND}"/>
        <g transform="translate(#{inset[width]} #{inset[height]}) scale(#{MASKABLE_SCALE})">
          #{inner}
        </g>
      </svg>
    SVG
  end

  def root_element(svg) = svg[/<svg\b[^>]*>/] || abort("#{SOURCE} has no <svg> root element")

  def rasterise(svg, out, tmp)
    src = File.join(tmp, "#{File.basename(out.to_s, '.*')}.svg")
    File.write(src, svg)
    system('sips', '-s', 'format', 'png', src, '--out', out.to_s,
           out: File::NULL, err: File::NULL) || abort("sips failed rendering #{out}")
  end

  # Assembles PNG blobs (a size => data hash) into a multi-resolution ICO container. A size of 256
  # is encoded as 0 in the directory entry, hence the modulo.
  def write_ico(images, out)
    offset = 6 + (16 * images.size)
    entries = images.map do |size, data|
      entry = [size % 256, size % 256, 0, 0, 1, 32, data.bytesize, offset].pack('C4v2V2')
      offset += data.bytesize
      entry
    end

    out.binwrite([0, 1, images.size].pack('v3') + entries.join + images.values.join)
  end
end

desc 'Regenerate favicons, apple-touch-icon and PWA icons from public/images/mark.svg'
task favicons: :environment do
  puts "Wrote #{Favicons.generate.join(', ')}"
end
