# frozen_string_literal: true

module Components
  # A card's comments, newest first, under a one-line form to add one that opens up on focus and
  # stays open while it holds a draft. Each comment's author, and nobody else, gets an Edit that
  # opens the comment as a form in its place, with Delete beside Save, so a delete is always the
  # second of two deliberate clicks.
  #
  # Rendered inside the card page's <sync-stream>, so a comment somebody else adds appears without
  # a reload. The morph keeps what this viewer is doing (Sync runtime `morph.js`): a field typed
  # into is left alone, and so is an open Edit. That needs every comment, its form and its field
  # to carry an id of its own, because the morph matches by id before name, and every field here
  # shares the name `comment[body]`.
  class Card::Comments < Application
    register_element :card_comments

    # A sent form's mark is the script's (ns.js), so a refetch landing before the page leaves
    # must not take it off and let a second click post again.
    SENDING = { sync_client_attrs: 'data-sending' }.freeze

    prop :card, ::Card
    # Oldest first, as Comment.oldest_first gives them.
    prop :comments, _Array(::Comment)
    prop :viewer, ::User

    def view_template
      card_comments do
        section(id: 'comments', tabindex: -1, data: { card_section: true },
                aria: { labelledby: 'comments_title' }) do
          h2(id: 'comments_title', data: { section_heading: true }) do
            plain I18n.t('cards.comments.title')
            if @comments.any?
              whitespace
              span(class: :@count) { "(#{@comments.size})" }
            end
          end
          render_composer
          render_list
        end
      end
    end

    private

      def render_list
        if @comments.empty?
          p(class: :@empty) { I18n.t('cards.comments.empty') }
          return
        end

        names = {}
        @comments.each do |comment|
          names[comment.author] ||= Card::Person.display_name(comment.author)
        end
        counts = names.each_value.tally
        ol(class: :@list, reversed: true) do
          @comments.reverse_each do |comment|
            name = names.fetch(comment.author)
            render_comment(comment, counts[name] > 1 ? comment.author.email_address : name)
          end
        end
      end

      def render_comment(comment, label)
        id = view_context.dom_id(comment)
        li(id:, class: :@comment) do
          header(class: :@meta) do
            render Components::Card::Person.new(user: comment.author, label:)
            a(href: "##{id}", class: :@time) { render_time(comment.created_at) }
            if comment.edited?
              span(title: comment.edited_at.to_fs(:long)) { I18n.t('cards.comments.edited') }
            end
          end
          div(class: :@body) { render Components::Markdown.new(comment.body) }
          render_edit(comment, id) if comment.author_id == @viewer.id
        end
      end

      # Edit opens a form in the comment's place; Delete sits beside its Save. The delete is a form
      # of its own, outside the edit form, because forms cannot nest: its button names it.
      def render_edit(comment, id)
        details(id: "#{id}_edit", class: :@edit) do
          summary(class: :@edit_toggle) { I18n.t('cards.comments.edit') }
          form(id: "#{id}_edit_form", action: path(comment), method: 'post', class: :@form,
               data: SENDING) do
            hidden_fields('patch')
            label(for: "#{id}_body", class: :@visually_hidden) do
              I18n.t('cards.comments.edit_label')
            end
            render Components::MarkdownEditor.new(id: "#{id}_body", name: 'comment[body]',
                                                  value: comment.body, required: true, rows: 3,
                                                  lazy: true)
            div(class: :@actions) do
              button(type: 'submit') { I18n.t('cards.comments.save') }
              button(type: 'reset', data: { variant: 'quiet' }) { I18n.t('cards.comments.cancel') }
              button(type: 'submit', form: "#{id}_delete", class: :@delete,
                     data: { variant: 'danger' }) do
                I18n.t('cards.comments.delete')
              end
            end
          end
          form(id: "#{id}_delete", action: path(comment), method: 'post', hidden: true,
               data: SENDING) do
            hidden_fields('delete')
          end
        end
      end

      def render_composer
        form(id: 'new_comment', action: view_context.card_comments_path(@card), method: 'post',
             class: %i[@form @composer], data: SENDING) do
          hidden_fields
          label(for: 'new_comment_body', class: :@visually_hidden) do
            I18n.t('cards.comments.new_label')
          end
          render Components::MarkdownEditor.new(
            id: 'new_comment_body', name: 'comment[body]', required: true, rows: 1, bare: true,
            placeholder: I18n.t('cards.comments.placeholder'), lazy: true
          )
          div(class: :@actions) do
            # The Mac's shortcut, which the script swaps for Ctrl's on any other keyboard. Kept out
            # of the morph, which would otherwise put the Mac's back.
            span(class: :@hint, data: { other: I18n.t('cards.comments.hint_other'),
                                        sync_preserve: true }) do
              I18n.t('cards.comments.hint')
            end
            button(type: 'submit') { I18n.t('cards.comments.submit') }
          end
        end
      end

      def render_time(at)
        time(datetime: at.iso8601, title: at.to_fs(:long)) do
          I18n.t('cards.comments.ago', time: view_context.time_ago_in_words(at))
        end
      end

      def hidden_fields(method = nil)
        input(type: 'hidden', name: '_method', value: method) if method
        input(type: 'hidden', name: 'authenticity_token',
              value: view_context.form_authenticity_token)
      end

      def path(comment) = view_context.card_comment_path(@card, comment)
  end
end
