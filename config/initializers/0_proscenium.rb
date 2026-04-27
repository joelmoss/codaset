# frozen_string_literal: true

Rails.configuration.proscenium.precompile = Set[
  './lib/common.css',
  './app/components/**/*.js',
  './app/views/**/*.js',
  './app/views/**/*.css',
  './**/*.module.css'
]

Rails.configuration.proscenium.external << '*.webp'
Rails.configuration.proscenium.ensure_loaded = :log
Rails.configuration.proscenium.logging = ENV.key?('PROSCENIUM_LOGGING')
Rails.configuration.proscenium.debug = ENV.key?('PROSCENIUM_DEBUG')
