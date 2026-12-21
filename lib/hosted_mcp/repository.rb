# frozen_string_literal: true

module HostedMcp
  # A recognised GitHub owner/repo from the manifest the CLI embeds. A hosted server has no Git
  # remote, so without an explicit repo every tool is unscoped (origin "none").
  Repository = Data.define(:name, :provider, :origin, :project, :organisation) do
    def self.manifest
      @manifest ||= JSON.parse(Rails.root.join('cli/internal/api/repositories.json').read)
    end

    def self.none = new(name: '', provider: '', origin: 'none', project: '', organisation: '')

    # Raises for an unrecognised name, like the stdio server's explicit repo argument.
    def self.explicit(value)
      name = value.downcase
      entry = manifest[name]
      raise Error.invalid('Use a recognised owner/repo.') if !entry

      new(name:, provider: entry['provider'].to_s, origin: 'explicit',
          project: entry['project'].to_s, organisation: entry['organisation'].to_s)
    end

    def self.for(value) = value.to_s.empty? ? none : explicit(value)

    def to_h
      { 'repository' => name, 'provider' => provider, 'origin' => origin, 'project' => project,
        'organisation' => organisation }
    end

    # The project and organisation UUIDs this repository implies, or nils when it implies none.
    def scope(client)
      return [nil, nil] if project.empty?

      org = client.lookup('organisations', organisation, '')
      [client.lookup('projects', project, org['id'])['id'], org['id']]
    end
  end
end
