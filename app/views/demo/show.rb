# frozen_string_literal: true

module Views
  class Demo::Show < Application
    def page_title = 'Classless theming demo'

    def view_template
      header_section
      main do
        preview_section
        typography_section
        form_section
        modal_section
        accordion_section
        article_section
        progress_section
        loading_section
      end
      footer_section
      modal_dialog
    end

    private

      def header_section
        header do
          hgroup do
            h1 { 'Codaset Theme Demo' }
            p { 'A classless preview of every shipped theme and color scheme.' }
          end
          nav do
            label do
              plain 'Theme '
              select(name: 'theme', data: { theme_picker: true }) do
                %w[default sepia ocean contrast solarized].each do |t| # rubocop:disable Performance/CollectionLiteralInLoop
                  option(value: t == 'default' ? '' : t) { t.capitalize }
                end
              end
            end
            whitespace
            label do
              plain 'Scheme '
              select(name: 'scheme', data: { scheme_picker: true }) do
                option(value: '') { 'Auto' }
                option(value: 'light') { 'Light' }
                option(value: 'dark') { 'Dark' }
              end
            end
          end
        end
      end

      def preview_section
        section(id: 'preview') do
          h2 { 'Preview' }
          p do
            plain 'Use the pickers above to change theme and scheme. ' \
                  'Everything below is unstyled HTML — the theme tokens do all the work.'
          end
          form(data: { action: 'noop' }) do
            input(type: 'text', name: 'firstname', placeholder: 'First name',
                  aria: { label: 'First name' }, required: true)
            br
            input(type: 'email', name: 'email', placeholder: 'Email address',
                  aria: { label: 'Email address' }, autocomplete: 'email', required: true)
            br
            button(type: 'button') { 'Subscribe' }
            fieldset do
              label(for: 'terms') do
                input(type: 'checkbox', id: 'terms', name: 'terms')
                plain ' I agree to the '
                a(href: '#', data: { action: 'noop' }) { 'Privacy Policy' }
              end
            end
          end
        end
      end

      def typography_section
        section(id: 'typography') do
          h2 { 'Typography' }
          p do
            plain 'Aliquam lobortis vitae nibh nec rhoncus. Morbi mattis neque eget efficitur ' \
                  'feugiat. Vivamus porta nunc a erat mattis, mattis feugiat turpis pretium. ' \
                  'Quisque sed tristique felis.'
          end

          blockquote do
            plain '“Maecenas vehicula metus tellus, vitae congue turpis hendrerit non. Nam at ' \
                  'dui sit amet ipsum cursus ornare.”'
            footer { cite { '— Phasellus eget lacinia' } }
          end

          h3 { 'Lists' }
          ul do
            li { 'Aliquam lobortis lacus eu libero ornare facilisis.' }
            li { 'Nam et magna at libero scelerisque egestas.' }
            li { 'Suspendisse id nisl ut leo finibus vehicula quis eu ex.' }
            li { 'Proin ultricies turpis et volutpat vehicula.' }
          end

          h3 { 'Inline text elements' }
          p { a(href: '#', data: { action: 'noop' }) { 'Link' } }
          p { strong { 'Bold' } }
          p { em { 'Italic' } }
          p { u { 'Underline' } }
          p { del { 'Deleted' } }
          p { ins { 'Inserted' } }
          p { s { 'Strikethrough' } }
          p { small { 'Small' } }
          p do
            plain 'Text '
            sub { 'Sub' }
          end
          p do
            plain 'Text '
            sup { 'Sup' }
          end
          p { abbr(title: 'Abbreviation') { 'Abbr.' } }
          p { kbd { 'Kbd' } }
          p { mark { 'Highlighted' } }

          h3 { 'Heading 3' }
          p do
            plain 'Integer bibendum malesuada libero vel eleifend. Fusce iaculis turpis ipsum, ' \
                  'at efficitur sem scelerisque vel.'
          end
          h4 { 'Heading 4' }
          p do
            plain 'Cras fermentum velit vitae auctor aliquet. Nunc non congue urna, at blandit ' \
                  'nibh.'
          end
          h5 { 'Heading 5' }
          p do
            plain 'Donec nec egestas nulla. Sed varius placerat felis eu suscipit.'
          end
          h6 { 'Heading 6' }
          p do
            plain 'Ut sed quam non mauris placerat consequat vitae id risus.'
          end

          h3 { 'Code' }
          p do
            plain 'Inline '
            code { ":root[data-theme='ocean']" }
            plain ' switches the palette without touching markup.'
          end
          pre do
            code do
              plain <<~CODE
                document.documentElement.dataset.theme = 'sepia'
                document.documentElement.dataset.colorScheme = 'dark'
              CODE
            end
          end

          h3 { 'Table' }
          table do
            thead do
              tr do
                th { 'Theme' }
                th { 'Accent (light)' }
                th { 'Accent (dark)' }
              end
            end
            tbody do
              [
                ['default',   'Royal blue', 'Sky blue'],
                ['sepia',     'Sienna',     'Wheat'],
                ['ocean',     'Teal',       'Mint'],
                ['contrast',  'Burnt amber', 'Lemon'],
                ['solarized', 'Solar blue', 'Solar blue']
              ].each do |theme, light, dark|
                tr do
                  td { theme }
                  td { light }
                  td { dark }
                end
              end
            end
          end
        end
      end

      def form_section
        section(id: 'form') do
          form(data: { action: 'noop' }) do
            h2 { 'Form elements' }

            label(for: 'search') { 'Search' }
            input(type: 'search', id: 'search', name: 'search', placeholder: 'Search')

            label(for: 'text') { 'Text' }
            input(type: 'text', id: 'text', name: 'text', placeholder: 'Text')
            small { 'Curabitur consequat lacus at lacus porta finibus.' }

            label(for: 'select') { 'Select' }
            select(id: 'select', name: 'select') do
              option(value: '', selected: true) { 'Select…' }
              option { 'One' }
              option { 'Two' }
              option { 'Three' }
            end

            label(for: 'textarea') { 'Textarea' }
            textarea(id: 'textarea', name: 'textarea', rows: 3,
                     placeholder: 'Tell us a story…')

            label(for: 'file') { 'File browser' }
            input(type: 'file', id: 'file', name: 'file')

            label(for: 'range') { 'Range slider' }
            input(type: 'range', id: 'range', name: 'range', min: 0, max: 100, value: 50)

            label(for: 'valid') { 'Valid' }
            input(type: 'text', id: 'valid', name: 'valid', value: 'Looks good',
                  aria: { invalid: 'false' })

            label(for: 'invalid') { 'Invalid' }
            input(type: 'text', id: 'invalid', name: 'invalid', value: 'Not quite right',
                  aria: { invalid: 'true' })

            label(for: 'disabled-input') { 'Disabled' }
            input(type: 'text', id: 'disabled-input', name: 'disabled',
                  placeholder: 'Disabled', disabled: true)

            label(for: 'date') { 'Date' }
            input(type: 'date', id: 'date', name: 'date')

            label(for: 'time') { 'Time' }
            input(type: 'time', id: 'time', name: 'time')

            label(for: 'color') { 'Color' }
            input(type: 'color', id: 'color', name: 'color', value: '#0eaaaa')

            fieldset do
              legend { 'Checkboxes' }
              label(for: 'checkbox-1') do
                input(type: 'checkbox', id: 'checkbox-1', name: 'checkbox-1', checked: true)
                span { 'Checkbox (checked)' }
              end
              label(for: 'checkbox-2') do
                input(type: 'checkbox', id: 'checkbox-2', name: 'checkbox-2')
                span { 'Checkbox' }
              end
            end

            fieldset do
              legend { 'Radio buttons' }
              label(for: 'radio-1') do
                input(type: 'radio', id: 'radio-1', name: 'radio', value: 'radio-1', checked: true)
                span { 'Radio one' }
              end
              label(for: 'radio-2') do
                input(type: 'radio', id: 'radio-2', name: 'radio', value: 'radio-2')
                span { 'Radio two' }
              end
            end

            div(role: 'group') do
              input(type: 'reset', value: 'Reset')
              input(type: 'submit', value: 'Submit')
            end
          end
        end
      end

      def modal_section
        section(id: 'modal') do
          h2 { 'Modal' }
          button(type: 'button',
                 data: { action: 'open-modal', target: 'modalExample' }) do
            'Launch demo modal'
          end
        end
      end

      def accordion_section
        section(id: 'accordions') do
          h2 { 'Accordions' }
          details do
            summary { 'Accordion 1' }
            p do
              plain 'Lorem ipsum dolor sit amet, consectetur adipiscing elit. Pellentesque ' \
                    'urna diam, tincidunt nec porta sed, auctor id velit.'
            end
          end
          details(open: true) do
            summary { 'Accordion 2' }
            ul do
              li { 'Vestibulum id elit quis massa interdum sodales.' }
              li { 'Nunc quis eros vel odio pretium tincidunt nec quis neque.' }
              li { 'Quisque sed eros non eros ornare elementum.' }
              li { 'Cras sed libero aliquet, porta dolor quis, dapibus ipsum.' }
            end
          end
        end
      end

      def article_section
        article(id: 'article') do
          h2 { 'Article' }
          p do
            plain 'Nullam dui arcu, malesuada et sodales eu, efficitur vitae dolor. Sed ' \
                  'ultricies dolor non ante vulputate hendrerit. Vivamus sit amet suscipit ' \
                  'sapien.'
          end
          footer do
            small { 'Duis nec elit placerat, suscipit nibh quis, finibus neque.' }
          end
        end
      end

      def progress_section
        section(id: 'progress') do
          h2 { 'Progress' }
          progress(id: 'progress-1', value: 25, max: 100)
          br
          progress(id: 'progress-2')
        end
      end

      def loading_section
        section(id: 'loading') do
          h2 { 'Loading' }
          button(type: 'button', disabled: true) { 'Please wait…' }
        end
      end

      def footer_section
        footer do
          small do
            plain 'Codaset classless theming demo · view source at '
            code { 'app/views/demo/show.rb' }
          end
        end
      end

      def modal_dialog
        dialog(id: 'modalExample') do
          article do
            h3 { 'Confirm your action' }
            p do
              plain 'Cras sit amet maximus risus. Pellentesque sodales odio sit amet augue ' \
                    'finibus pellentesque.'
            end
            footer do
              button(type: 'button',
                     data: { action: 'close-modal', target: 'modalExample' }) { 'Cancel' }
              whitespace
              button(type: 'button', autofocus: true,
                     data: { action: 'close-modal', target: 'modalExample' }) { 'Confirm' }
            end
          end
        end
      end
  end
end
