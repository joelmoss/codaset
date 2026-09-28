# frozen_string_literal: true

module Workroom
  # Workroom access at /workroom/account (design D6, D7, D10-D13, D20): the Macs signed in to the
  # broker, removing one (signing it out, or also cutting off its remote workrooms' GitHub access),
  # and checking whether a repository is ready for remote workrooms.
  class AccountController < ApplicationController
    include ControllerConcerns::WorkroomSignIn

    before_action { @layout = Views::Layouts::Account }

    def show
      render_page(repository: params[:repository])
    end

    # A CSRF-protected POST: `?repository=` on the page only fills the field, so a link cannot
    # spend the user's checks (eng E3).
    def check
      repository = params[:repository].to_s.strip
      result = if Broker.install_status_limited?(Current.user)
                 Broker::InstallStatus::Result.of(:rate_limited, repository)
               else
                 Broker::InstallStatus.check(user: Current.user, full_name: repository)
               end
      render_page(repository:, result:)
    end

    def remove_device
      device = Current.user.devices.active.find_by(id: params[:id])
      return redirect_to(workroom_account_path, alert: t('.already_removed')) if device.nil?

      scope = params[:scope] == 'cut_off' ? 'cut_off' : 'sign_out'
      device.remove!(scope:)
      redirect_to workroom_account_path, notice: removal_notice(device, scope)
    end

    def sign_out
      terminate_session
      redirect_to workroom_account_path, status: :see_other
    end

    private

      def render_page(repository: nil, result: nil)
        render Views::Workroom::Account::Show.new(summary: Broker::AccessSummary.new(Current.user),
                                                  repository:, result:)
      end

      def removal_notice(device, scope)
        t(scope == 'sign_out' ? '.signed_out' : '.cut_off', name: device.name)
      end

      # Codaset's default sends signed-out visitors to its sign-in page, which is behind the WIP
      # gate (eng E2). Here they get the Workroom sign-in entry, and come back to this exact URL.
      def request_authentication
        session[:return_to_after_authenticating] = request.url if request.get? || request.head?
        @layout = Views::Layouts::Sessions
        render_outcome(:signed_out)
      end
  end
end
