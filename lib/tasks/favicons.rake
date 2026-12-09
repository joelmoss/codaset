# frozen_string_literal: true

require 'tmpdir'

# Regenerates every browser and PWA icon in public/ from the single source mark at
# public/images/mark.svg. Run it whenever the mark changes — the outputs are committed, so nothing
# rasterises at boot or request time.
#
# The source mark is the hand alone on a transparent background, coloured by its <style> block,
# which switches to the dark palette under `prefers-color-scheme: dark`. It is served verbatim as
# icon.svg. A raster cannot follow the colour scheme, so every PNG and the ICO set the hand on a
# Forest tile instead, recoloured to its on-Forest tones; the tile reads on light and dark tabs
# alike, and the pip, cut out of the front card, shows the Forest through.
#
# Rasterisation uses macOS `sips`, the only SVG-capable converter guaranteed present on a stock dev
# machine (no ImageMagick or librsvg dependency). sips renders masks at the viewBox's resolution and
# ignores `clip-rule`, which is why the mark is plain paths with every hole drawn anticlockwise. It
# also applies the machine's own dark mode, which is why each raster's palette is fixed here rather
# than left to the mark's media query. The ICO is assembled by hand: a 6-byte header, a 16-byte
# directory entry per image, then the PNG payloads concatenated. PNG-in-ICO is understood by every
# browser still shipping.
module Favicons
  SOURCE = Rails.public_path.join('images/mark.svg')
  DEST = Rails.public_path

  # The tile every raster sits on, and the hand's tones on it, by the mark's class names: the front
  # card (Cream), the middle card (Mist) and the back card (Fern).
  FOREST = '#0e5c48'
  ON_FOREST = { p: '#f4efe4', s: '#9fd4bf', t: '#5aa98c' }.freeze

  # Each standalone PNG: its pixel size, the share of the tile the mark's box fills, and the tile's
  # corner radius as a share of its side. 180 is the only apple-touch-icon iOS asks for, and iOS
  # rounds its corners itself. 192 and 512 are the sizes public/site.webmanifest references. Android
  # crops the maskable icon to its own shape, so it is full bleed, and its hand stays inside the
  # circular safe zone of ~80% diameter, which a 60% scale clears with room to spare.
  PNGS = {
    'apple-touch-icon.png' => { size: 180, scale: 0.64, radius: 0 },
    'icon-192.png' => { size: 192, scale: 0.64, radius: 0.22 },
    'icon.png' => { size: 512, scale: 0.64, radius: 0.22 },
    'icon-maskable.png' => { size: 512, scale: 0.6, radius: 0 }
  }.freeze

  # Sizes embedded in favicon.ico. 48 is used by Windows taskbar pins and some feed readers. Its
  # hand fills more of the tile than the PNGs' do, so the cards stay apart at 16px.
  ICO_SIZES = [16, 32, 48].freeze
  ICO_TILE = { scale: 0.84, radius: 0.22 }.freeze

  ON_FOREST_SVG = 'images/mark-on-forest.svg'

  module_function

  def generate
    abort 'sips not found — this task needs macOS' if !system('which', 'sips', out: File::NULL)

    svg = SOURCE.read

    Dir.mktmpdir do |tmp|
      PNGS.each do |name, png|
        rasterise resize(tile(svg, **png.except(:size)), png[:size]), DEST.join(name), tmp
      end

      images = ICO_SIZES.to_h do |size|
        path = File.join(tmp, "ico-#{size}.png")
        rasterise resize(tile(svg, **ICO_TILE), size), path, tmp
        [size, File.binread(path)]
      end
      write_ico images, DEST.join('favicon.ico')
    end

    # The SVG favicon is the source mark served verbatim — modern browsers prefer it over the ICO.
    DEST.join('icon.svg').write(svg)

    # The hand in its on-Forest tones, for pages set on Forest themselves (the landing page).
    DEST.join(ON_FOREST_SVG).write(on_forest(svg))

    [*PNGS.keys, 'favicon.ico', 'icon.svg', ON_FOREST_SVG]
  end

  # Returns +svg+ with explicit pixel dimensions on the root element, so sips rasterises at the
  # target size rather than upscaling from the intrinsic viewBox size.
  def resize(svg, size)
    svg.sub(root_element(svg)) do |root|
      root.gsub(/\s(?:width|height)="[^"]*"/, '')
          .sub('<svg', %(<svg width="#{size}" height="#{size}"))
    end
  end

  # Sets the mark on a Forest tile whose corners are rounded by +radius+ of its side, recoloured to
  # the on-Forest tones and shrunk about its centre to +scale+ of the tile.
  def tile(svg, scale:, radius:)
    viewbox = root_element(svg)[/viewBox="([^"]*)"/, 1] || abort("#{SOURCE} has no viewBox")
    _, _, width, height = viewbox.split.map(&:to_f)
    inner = svg[%r{<svg\b[^>]*>(.*)</svg>}m, 1].sub(%r{<style>.*?</style>}m, '')
    inset = ->(extent) { extent * (1 - scale) / 2 }

    <<~SVG
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="#{viewbox}">
        <style>#{on_forest_style}</style>
        <rect width="#{width}" height="#{height}" rx="#{width * radius}" fill="#{FOREST}"/>
        <g transform="translate(#{inset[width]} #{inset[height]}) scale(#{scale})">
          #{inner}
        </g>
      </svg>
    SVG
  end

  # Returns +svg+ with its own palette, and the dark-scheme switch in it, replaced by the fixed
  # on-Forest tones: the hand as it looks on the tile, without the tile.
  def on_forest(svg) = svg.sub(%r{<style>.*?</style>}m, "<style>#{on_forest_style}</style>")

  def on_forest_style = ON_FOREST.map { |name, fill| ".#{name}{fill:#{fill}}" }.join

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
