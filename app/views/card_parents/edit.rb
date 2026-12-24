# frozen_string_literal: true

module Views
  # Choosing a card's parent: the one it has now, a search of the cards it could go under, and a
  # button on each. A GET form, so the results are always the server's answer and it works without
  # a script.
  class CardParents::Edit < Application
    controller_variable :card, :query, :candidates, :more

    def page_title = I18n.t('cards.parent.title')

    def view_template
      main(class: :@page) do
        a(href: view_context.card_path(@card), class: :@back) { "← #{@card.title}" }
        h1 { I18n.t('cards.parent.title') }
        render_current
        if @card.children.exists?
          p(class: :@notice) { I18n.t('cards.parent.has_children') }
        else
          render_search
          render_results
        end
      end
    end

    private

      def render_current
        return p(class: :@lede) { I18n.t('cards.parent.none') } if @card.parent.nil?

        div(class: :@current) do
          p(class: :@lede) do
            plain "#{I18n.t('cards.parent.current')} "
            a(href: view_context.card_path(@card.parent)) { @card.parent.title }
            plain ". #{I18n.t('cards.parent.replaces')}"
          end
          command_form('delete') do
            button(type: 'submit', data: { variant: 'quiet' }) { I18n.t('cards.parent.remove') }
          end
        end
      end

      def render_search
        form(action: view_context.edit_card_parent_path(@card), method: 'get', role: 'search',
             class: :@search) do
          label(for: 'parent-search') { I18n.t('cards.parent.search') }
          div(class: :@search_row) do
            input(type: 'search', id: 'parent-search', name: 'q', value: @query,
                  autocomplete: 'off')
            button(type: 'submit', data: { variant: 'quiet' }) do
              I18n.t('cards.parent.search_submit')
            end
          end
        end
      end

      def render_results
        if @candidates.empty?
          key = @query.present? ? 'no_match' : 'no_candidates'
          return p(class: :@notice, role: 'status') do
            I18n.t(key, scope: 'cards.parent', q: @query)
          end
        end

        h2(id: 'parent-results', class: :@section_title) do
          I18n.t(@query.present? ? 'matches' : 'recent', scope: 'cards.parent')
        end
        ul(class: :@results, aria: { labelledby: 'parent-results' }) do
          @candidates.each { render_candidate(it) }
        end
        p(class: :@lede) { I18n.t('cards.parent.more', count: @candidates.size) } if @more
      end

      def render_candidate(candidate)
        li(class: :@result) do
          div(class: :@result_text) do
            a(href: view_context.card_path(candidate), id: "candidate-#{candidate.id}",
              class: :@result_title) { candidate.title }
            span(id: "candidate-#{candidate.id}-detail", class: :@result_detail) do
              detail(candidate)
            end
          end
          command_form('patch') do
            input(type: 'hidden', name: 'parent_id', value: candidate.id)
            button(type: 'submit', id: "choose-#{candidate.id}",
                   aria: { labelledby: "choose-#{candidate.id} candidate-#{candidate.id}",
                           describedby: "candidate-#{candidate.id}-detail" }) do
              I18n.t('cards.parent.choose')
            end
          end
        end
      end

      # What tells two cards with one title apart.
      def detail(candidate)
        [candidate.source&.reference, candidate.project&.name || I18n.t('cards.parent.no_project'),
         candidate.status_label, (I18n.t('cards.children.closed') if candidate.closed?),
         "#{I18n.t('cards.parent.created')} #{candidate.created_at.to_fs(:long)}"]
          .compact.join(', ')
      end

      def command_form(method, &)
        form(action: view_context.card_parent_path(@card), method: 'post', class: :@command) do
          input(type: 'hidden', name: '_method', value: method)
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          input(type: 'hidden', name: 'original_parent_id', value: @card.parent_id.to_s)
          yield
        end
      end
  end
end
