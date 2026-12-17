# frozen_string_literal: true

module Seeds
  # Writes the real seed set: one JSON file per source in db/seeds/sources.yml, in Seeds::Source's
  # format, by the exporter its `provider` names. Run with `bin/dev seeds:export`, or
  # `bin/dev "seeds:export[workroom]"` for one source.
  #
  # Each source's entry carries what every provider needs (`organisation`, `project`, `owner`,
  # `members`, `people` and `workflow`, which pass through to the file as Seeds::Source reads them)
  # plus whatever its provider reads to map its tickets onto that workflow: see each exporter.
  # `people` maps a provider login to a seed handle; a login not listed keeps its own name. Sources
  # that share a workflow or a mapping share it through YAML anchors.
  #
  # A new provider is an exporter class answering `new(config).export` with the file's contents
  # as a Hash, registered in PROVIDERS. Seeds::Source needs nothing new.
  module Exporters
    CONFIG = Rails.root.join('db/seeds/sources.yml')
    PROVIDERS = { 'github' => Github, 'shortcut' => Shortcut }.freeze

    # Snapshot tickets carry every owner in `owners` instead of a development `assignee`.
    # Authors and owners are GitHub logins or Shortcut { id, handle } pairs. A missing author
    # is nil. Source::People resolves these after export without development aliases or members.
    def self.snapshot_sources
      YAML.safe_load_file(CONFIG, aliases: true).transform_values do |config|
        config.except('members', 'people').merge('snapshot' => true)
      end
    end

    # Exports the named source, or every source, and answers the paths written.
    def self.export!(name = nil)
      sources = YAML.safe_load_file(CONFIG, aliases: true)
      names = name ? [name] : sources.keys
      Source::DIR.mkpath
      names.map do |key|
        config = sources.fetch(key) { raise ArgumentError, "No source #{key} in #{CONFIG}" }
        exporter = PROVIDERS.fetch(config.fetch('provider'))
        Source::DIR.join("#{key}.json").tap do |path|
          path.write("#{JSON.pretty_generate(exporter.new(config).export)}\n")
        end
      end
    end
  end
end
