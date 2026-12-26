# frozen_string_literal: true

module Components
  class Card::Person < Application
    # Omitted loads the stylesheet for live updates. An explicit nil means unassigned.
    prop? :user, _Nilable(::User)
    prop :compact, _Boolean, default: false
    prop :label, _Nilable(String), default: nil

    def self.words(email)
      email.partition('@').first.split(/[._+-]+/).compact_blank
    end

    def self.display_name(user, parts = words(user.email_address))
      return I18n.t('cards.comments.you') if user == Current.user

      parts.map(&:capitalize).join(' ').presence || user.email_address
    end

    def view_template
      return if Literal::Undefined.equal?(@user)

      email = @user&.email_address
      words = email ? self.class.words(email) : []
      label = @label || (@user ? self.class.display_name(@user, words) : 'Unassigned')
      span(class: :@base, title: email || label) do
        span(class: :@avatar, data: { tone: }, aria: { hidden: 'true' }) do
          words.first(2).map { it[0].upcase }.join.presence || email&.first
        end
        span(class: (:@hidden if @compact)) { label }
      end
    end

    private

      def tone
        @user.id.last(4).to_i(16) % 6 if @user
      end
  end
end
