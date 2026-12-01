# frozen_string_literal: true

module WorkroomDocs
  # One docs folder: its nav, its pages and its images. Every page and image a request can reach is
  # looked up in what the folder holds, never built from the request's path, so no request can read
  # outside it.
  class Site
    # Types Rails has a MIME type for, so `send_file` labels them as images.
    IMAGE_TYPES = %w[.png .jpg .jpeg .gif .webp].freeze

    attr_reader :root

    def initialize(root)
      @root = Pathname(root)
      if !@root.join('nav.yml').file?
        raise Unavailable, "no Workroom docs at #{@root} (set WORKROOM_DOCS_PATH)"
      end

      @pages = {}
    end

    # The sidebar: [{ title:, pages: [{ title:, page: }] }], in order.
    def nav
      @nav ||= YAML.safe_load_file(root.join('nav.yml')).map do |group|
        { title: group.fetch('title'),
          pages: group.fetch('pages').map { { title: it.fetch('title'), page: it.fetch('page') } } }
      end
    end

    # Every page in nav order, as [{ title:, page:, group: }].
    def entries
      @entries ||= nav.flat_map do |group|
        group[:pages].map { it.merge(group: group[:title]) }
      end
    end

    def names = @names ||= ['index', *entries.pluck(:page)]

    def page(name)
      raise NotFound, "no docs page #{name.inspect}" if names.exclude?(name)

      @pages[name] ||= Page.new(self, name)
    end

    def entry(name) = entries.find { it[:page] == name }
    def previous_entry(name) = neighbour(name, -1)
    def next_entry(name) = neighbour(name, 1)

    # The absolute path of an image, from its path under `images/`.
    def image(path)
      images.fetch(path) { raise NotFound, "no docs image #{path.inspect}" }
    end

    def image?(path) = images.key?(path)
    def image_names = images.keys

    # Every heading section of every page, for the search box: the page's title, the section's
    # heading and anchor, and its text.
    def search_index
      @search_index ||= names.flat_map do |name|
        page = page(name)
        page.sections.map do |section|
          { url: section[:anchor] ? "#{page.url}##{section[:anchor]}" : page.url,
            page: page.title, heading: section[:heading], text: section[:text] }
        end
      end
    end

    # https://llmstxt.org: every page in nav order, linking to its Markdown twin.
    def llms_txt(base_url)
      lines = ['# Workroom', '', "> #{page('index').description}", '']
      lines << "- [#{page('index').title}](#{base_url}#{BASE_PATH}.md)" << ''
      nav.each do |group|
        lines << "## #{group[:title]}" << ''
        group[:pages].each do |entry|
          page = page(entry[:page])
          lines << "- [#{page.title}](#{base_url}#{page.url}.md): #{page.description}"
        end
        lines << ''
      end
      lines.join("\n")
    end

    # When the page's file last changed in git, or nil without the history (a fixture, a copy).
    def last_updated(name)
      out, status = Open3.capture2('git', 'log', '-1', '--follow', '--format=%cI', '--',
                                   "pages/#{name}.md", chdir: root.to_s, err: File::NULL)
      Time.zone.parse(out) if status.success? && out.present?
    rescue SystemCallError
      nil
    end

    private

      def neighbour(name, step)
        index = entries.index { it[:page] == name }
        return entries.first if index.nil? && step.positive?
        return if index.nil?

        neighbour_index = index + step
        entries[neighbour_index] if neighbour_index >= 0
      end

      def images
        @images ||= Dir.glob(root.join('images/**/*')).select { image_file?(it) }.index_by do |file|
          Pathname(file).relative_path_from(root.join('images')).to_s
        end
      end

      # Only image types, which can't run script on this origin the way an .html or .svg file can,
      # and never a symlink, which could point at any file on the server.
      def image_file?(path)
        File.file?(path) && !File.symlink?(path) &&
          IMAGE_TYPES.include?(File.extname(path).downcase)
      end
  end
end
