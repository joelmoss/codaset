# frozen_string_literal: true

# Be sure to restart your server when you modify this file.

# Rack ships no mapping for `.webmanifest`, so `Rack::Files` — which serves everything under
# public/ in every environment here — would hand public/site.webmanifest back as text/plain.
# Register the type the spec asks for so browsers accept the manifest.
Rack::Mime::MIME_TYPES['.webmanifest'] = 'application/manifest+json'
