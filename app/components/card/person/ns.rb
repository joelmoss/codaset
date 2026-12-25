# frozen_string_literal: true

module Components
  class Card::Person < Application
    prop :user, _Nilable(::User)
    prop :compact, _Boolean, default: false

    def view_template
      email = @user&.email_address
      words = email.to_s.partition('@').first.split(/[._+-]+/).compact_blank
      name = words.map(&:capitalize).join(' ').presence || email || 'Unassigned'
      label = @user == Current.user ? 'You' : name
      span(class: :@base, title: email || label) do
        span(class: :@avatar, data: { tone: }, aria: { hidden: 'true' }) do
          words.first(2).map { it[0].upcase }.join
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
