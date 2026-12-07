# frozen_string_literal: true

module Components
  # A card's comments, oldest first, with a form to add one at the end, as a conversation reads.
  # Each comment's author, and nobody else, gets an Edit that opens the comment as a form in its
  # place, with Delete beside Save, so a delete is always the second of two deliberate clicks.
  #
  # Rendered inside the card page's <sync-stream>, so a comment somebody else adds appears without
  # a reload. The morph keeps what this viewer is doing (Sync runtime `morph.js`): a field typed
  # into is left alone, and so is an open Edit. That needs every comment, its form and its field
  # to carry an id of its own, because the morph matches by id before name, and every field here
  # shares the name `comment[body]`.
  #
  # Nobody's picture is loaded: as with an image in markdown (Components::Markdown), loading one
  # would tell whoever serves it who opened the card. A monogram stands in, its tone picked from
  # the author's id so one person reads the same throughout.
  class Card::Comments < Application
    register_element :card_comments

    TONES = 6

    # A sent form's mark is the script's (ns.js), so a refetch landing before the page leaves
    # must not take it off and let a second click post again.
    SENDING = { sync_client_attrs: 'data-sending' }.freeze

    prop :card, ::Card
    prop :comments, _Array(::Comment)
    prop :viewer, ::User

    def view_template
      card_comments do
        section(id: 'comments', class: :@base, aria: { labelledby: 'comments_title' }) do
          h2(id: 'comments_title', class: :@title) do
            plain I18n.t('cards.comments.title')
            span(class: :@count) { @comments.size.to_s } if @comments.any?
          end
          render_list
          render_composer
        end
      end
    end

    private

      def render_list
        if @comments.empty?
          p(class: :@empty) { I18n.t('cards.comments.empty') }
          return
        end

        ol(class: :@list) { @comments.each { render_comment(it) } }
      end

      def render_comment(comment)
        id = view_context.dom_id(comment)
        li(id:, class: :@comment) do
          render_monogram(comment.author)
          div(class: :@main) do
            header(class: :@meta) do
              span(class: :@author) { person_label(comment.author) }
              a(href: "##{id}", class: :@time) { render_time(comment.created_at) }
              if comment.edited?
                span(class: :@edited, title: comment.edited_at.to_fs(:long)) do
                  I18n.t('cards.comments.edited')
                end
              end
            end
            div(class: :@body) { render Components::Markdown.new(comment.body) }
            render_edit(comment, id) if comment.author_id == @viewer.id
          end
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
            textarea(id: "#{id}_body", name: 'comment[body]', required: true, rows: 3,
                     class: :@field, data: { comment_field: true }) { comment.body }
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
          textarea(id: 'new_comment_body', name: 'comment[body]', required: true, rows: 3,
                   class: :@field, placeholder: I18n.t('cards.comments.placeholder'),
                   data: { comment_field: true })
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

      def render_monogram(author)
        tone = author.id.delete('-').to_i(16) % TONES
        # 'true' spelled out: a bare `aria-hidden` is an empty value, which hides nothing.
        span(class: :@monogram, data: { tone: }, aria: { hidden: 'true' }) { initials(author) }
      end

      # "joel.moss@…" is JM; "joel@…" is J; "_@…", which has no word to take one from, is _.
      def initials(user)
        local = user.email_address.split('@').first.to_s
        letters = local.split(/[._+-]+/).compact_blank.first(2).map { it[0].upcase }.join
        letters.presence || local[0] || '?'
      end

      def hidden_fields(method = nil)
        input(type: 'hidden', name: '_method', value: method) if method
        input(type: 'hidden', name: 'authenticity_token',
              value: view_context.form_authenticity_token)
      end

      def path(comment) = view_context.card_comment_path(@card, comment)

      def person_label(user) = user == @viewer ? I18n.t('cards.comments.you') : user.email_address
  end
end
