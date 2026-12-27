# frozen_string_literal: true

module Components
  # A field for text kept as Markdown, written as formatted text: what is typed looks the way
  # Components::Markdown will show it, under a row of formatting buttons.
  #
  # The textarea is the field, whatever is on screen. The script (ns.js) puts the editor in its
  # place and keeps its value in step, so a form posts Markdown as it always did, with a script or
  # without one. The form renders the label, for the textarea's id.
  #
  # The editor is Milkdown (engine.js), chosen because Markdown is its own format. An editor of HTML
  # would have to convert every description each way, and lose some of it.
  class MarkdownEditor < Application
    register_element :markdown_editor

    # The text wears the class Components::Markdown gives what it renders, so the two look alike.
    TEXT_CLASS = '/app/components/markdown/ns@base'

    # The command each button runs, the key that does the same with ⌘ or Ctrl, and its icon. nil is
    # a divider. The names are under `markdown_editor.tools`. The toolbar is one stop for the Tab
    # key, at its first button, and the script moves along it with the arrows.
    TOOLS = [
      [:heading, nil, 'M6 5v14M18 5v14M6 12h12'],
      [:bold, 'B', 'M7 5h6a3.5 3.5 0 0 1 0 7H7zM7 12h7a3.5 3.5 0 0 1 0 7H7z'],
      [:italic, 'I', 'M10 5h7M7 19h7M14 5l-4 14'],
      [:strike, nil, 'M4 12h16M16 8c-.5-2-2-3-4-3-2.5 0-4.5 1.2-4.5 3.5M7.5 16c.5 2 2.2 3 4.5 3 ' \
                     '2.7 0 4.5-1.3 4.5-3.5'],
      [:link, 'K', 'M9 15l6-6M8 11l-3 3a4 4 0 0 0 6 6l3-3M10 7l3-3a4 4 0 0 1 6 6l-3 3'],
      nil,
      [:bullets, nil, 'M9 6h11M9 12h11M9 18h11M4.5 6h.01M4.5 12h.01M4.5 18h.01'],
      [:numbers, nil, 'M10 6h10M10 12h10M10 18h10M4 5l1.5-1v5M4 15.5c0-2 2.7-1.8 2.7 0 0 ' \
                      '1-2.7 2-2.7 3.5h2.9'],
      [:tasks, nil, 'M11 7h9M11 17h9M3.5 7l1.5 1.5L8 5M3.5 17l1.5 1.5L8 15'],
      nil,
      [:quote, nil, 'M5 5v14M10 7h10M10 12h10M10 17h6'],
      [:code, 'E', 'M8 7l-5 5 5 5M16 7l5 5-5 5'],
      [:code_block, nil, 'M4 4h16v16H4zM9 9l-2.5 3L9 15M15 9l2.5 3L15 15']
    ].freeze

    prop :id, String
    prop :name, String
    prop :value, _Nilable(String), default: nil
    prop :placeholder, _Nilable(String), default: nil
    prop :required, _Boolean, default: false
    prop :rows, Integer, default: 6
    # Without a border of its own, for a form that is a box already.
    prop :bare, _Boolean, default: false
    # Starts when the textarea is first focused, for a page that is mostly read.
    prop :lazy, _Boolean, default: false

    # `field_name` is what Components::Sync::Locks claims, since rich text has no name.
    def view_template
      markdown_editor(id: "#{@id}_editor", class: [:@base, (:@boxed if !@bare)],
                      data: { field_name: @name, lazy: @lazy,
                              text_class: css_module(TEXT_CLASS) }) do
        render_toolbar
        render_link_bar
        div(class: :@text, hidden: true, data: { target: 'text', placeholder: @placeholder })
        textarea(id: @id, name: @name, class: :@field, rows: @rows, required: @required,
                 placeholder: @placeholder, data: { target: 'field' }) { @value }
        p(class: :@error, role: 'alert', hidden: true, data: { target: 'error' }) do
          t('.required')
        end
      end
    end

    private

      def t(key) = I18n.t(key.delete_prefix('.'), scope: 'markdown_editor')

      def render_toolbar
        div(class: :@toolbar, role: 'toolbar', data: { target: 'toolbar' },
            aria: { label: t('.toolbar') }) do
          TOOLS.each { |tool| tool ? render_tool(*tool) : span(class: :@divider) }
        end
      end

      def render_tool(command, key, path)
        name = t("tools.#{command}")
        # As a string: Phlex writes a symbol's underscores as dashes.
        button(type: 'button', class: :@tool, title: name, data: { command: command.name, key: },
               tabindex: command == TOOLS.dig(0, 0) ? 0 : -1,
               aria: { label: name, pressed: 'false' }) do
          svg(viewBox: '0 0 24 24', width: 18, height: 18, fill: 'none', stroke: 'currentColor',
              stroke_width: 2, aria: { hidden: 'true' }) do |s|
            s.path(d: path, stroke_linecap: 'round', stroke_linejoin: 'round')
          end
        end
      end

      def render_link_bar
        div(class: :@link, hidden: true, data: { target: 'link' }) do
          input(type: 'text', id: "#{@id}_link", inputmode: 'url', autocomplete: 'off',
                autocapitalize: 'none', spellcheck: 'false', placeholder: 'https://',
                aria: { label: t('.link_address') }, data: { target: 'address' })
          button(type: 'button', data: { target: 'apply' }) { t('.link_apply') }
          button(type: 'button', data: { target: 'remove', variant: 'quiet' }) do
            t('.link_remove')
          end
        end
      end
  end
end
