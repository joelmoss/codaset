# frozen_string_literal: true

module Workroom
  # The account-link step (eng D8, design D9): the GitHub account's verified email already belongs
  # to a Codaset user, so the broker emailed that address a code, and links the two only once the
  # code comes back. Five wrong codes end the attempt.
  class AccountLinksController < ApplicationController
    include ControllerConcerns::WorkroomSignIn

    PENDING = :workroom_pending_link

    allow_unauthenticated_access
    before_action { @layout = Views::Layouts::Sessions }
    before_action :load_link
    rate_limit to: 3, within: 15.minutes, only: :resend, store: Broker.rate_limit_store,
               by: -> { session[PENDING].to_s },
               with: -> { redirect_to workroom_account_link_path(error: 'resend_limit') }

    def show
      render Views::Workroom::AccountLinks::Show.new(
        email: @otp&.email_address, login: @link[:profile][:login], error: params[:error],
        sent: params[:sent].present?
      )
    end

    def create
      verdict = verify_code
      case verdict
      when :linked then finish_link
      when :locked then give_up(:rate_limited)
      else redirect_to workroom_account_link_path(error: verdict)
      end
    end

    def resend
      if Broker.account_link_code_limited?(@otp.email_address)
        return redirect_to workroom_account_link_path(error: 'resend_limit')
      end

      otp = OneTimePasscode.generate_for(email_address: @otp.email_address, request:)
      WorkroomMailer.account_link_code(otp, OneTimePasscode.encrypt_code(otp.code),
                                       login: @link[:profile][:login]).deliver_later
      @link.update!(otp_id: otp.id)
      redirect_to workroom_account_link_path(sent: 1)
    end

    private

      def load_link
        @link = Broker::PendingLink.find(session[PENDING])
        @otp = OneTimePasscode.find_by(id: @link[:otp_id]) if @link
        redirect_to_outcome(:expired) if @link.nil? || @otp.nil?
      end

      def flow = @link[:pending].to_h.stringify_keys.fetch('flow', 'web')

      def verify_code
        @otp.with_lock do
          next :locked if @otp.locked?
          next :expired if @otp.expired? || @otp.used?
          next(@otp.reload.locked? ? :locked : :wrong) if !@otp.verify(params[:code])

          @otp.consume!
          :linked
        end
      end

      def finish_link
        user = User.find(@link[:user_id])
        profile = @link[:profile]
        if user.github_identity && user.github_identity.github_user_id != profile[:id]
          return give_up(:linked_elsewhere)
        end

        Broker::GithubSignIn.finish!(user, profile, @link[:tokens])
        BrokerEvent.record!('account.linked', user_id: user.id, github_user_id: profile[:id])
        discard_link
        complete_sign_in(user, profile[:login], @link[:pending])
      end

      def give_up(outcome)
        discard_link
        render_outcome(outcome, flow:)
      end

      def discard_link
        @link.destroy!
        session.delete(PENDING)
      end
  end
end
