# frozen_string_literal: true

module Views
  # Workroom access (design D6, D7, D10-D13, D20; eng R38): the Macs signed in to the broker and a
  # repository check.
  #
  # Each Mac has one quiet "Remove…" button opening a native dialog with the two scopes spelled
  # out, workroom counts included; focus starts on Cancel, never the destructive choice (D19).
  class Workroom::Account::Show < Application
    include Phlex::Rails::Helpers::ButtonTo
    include Phlex::Rails::Helpers::FormWith
    include Phlex::Rails::Helpers::TimeAgoInWords

    RESULTS = {
      ready: ->(r) { "#{r.repository} is ready for remote workrooms." },
      requested: lambda { |r|
        owner = r.repository.split('/').first
        "You asked a #{owner} admin to install Workroom on #{r.requested_at.strftime('%-d %b')}. " \
          'Waiting for them.'
      },
      not_available: lambda { |_|
        "Not available: Workroom isn't installed for this repository, or you can't push to it."
      },
      ip_allow_list: lambda { |r|
        "#{r.repository.split('/').first}'s IP allow list blocks Workroom. " \
          "Orgs with IP allow lists aren't supported yet."
      },
      rate_limited: ->(_) { "You've made 30 checks this hour. Try again later." },
      github_unavailable: ->(_) { "Couldn't reach GitHub. Try again in a minute." },
      sign_in_required: ->(_) { 'Sign in with GitHub again to check repositories.' },
      bad_input: ->(_) { 'Enter a repository as owner/name.' }
    }.freeze

    prop :summary, Broker::AccessSummary
    prop :repository, _Nilable(String), default: nil
    prop :result, _Nilable(Broker::InstallStatus::Result), default: nil

    def page_title = 'Workroom access · Codaset'

    def view_template
      h1 { 'Workroom access' }
      macs
      check
    end

    private

      def macs
        section(aria: { labelledby: 'macs' }) do
          h2(id: 'macs') { 'Macs' }
          active = @summary.active
          if active.empty?
            p do
              plain 'No Macs yet. Sign in to Codaset from Workroom on your Mac to add one. '
              a(href: workroom_path) { 'Get Workroom' }
            end
          else
            ul(class: :@list) { active.each { active_mac(it) } }
          end
          removed_macs
        end
      end

      def active_mac(row)
        li do
          strong { row.device.name }
          span do
            [row.device.client_label, last_used(row.device), workrooms(row.workrooms)]
              .compact.join(' · ')
          end
          button(type: 'button', data: { variant: 'quiet', dialog: dialog_id(row.device) }) do
            'Remove…'
          end
          remove_dialog(row)
        end
      end

      def remove_dialog(row)
        device = row.device
        dialog(id: dialog_id(device), aria: { labelledby: "#{dialog_id(device)}-title" }) do
          h2(id: "#{dialog_id(device)}-title") { "Remove #{device.name}?" }
          div(class: :@choices) do
            div do
              button(type: 'button', autofocus: true, data: { variant: 'quiet', close: true }) do
                'Cancel'
              end
            end
            div do
              button_to 'Sign this Mac out', workroom_account_device_path(device),
                        method: :delete, params: { scope: 'sign_out' }
              p { "It can't start new remote workrooms. #{keeps(row.workrooms)}" }
            end
            div do
              button_to 'Sign out and cut off GitHub access', workroom_account_device_path(device),
                        method: :delete, params: { scope: 'cut_off' },
                        data: { variant: 'danger' }
              p do
                plain "#{cut_off(row.workrooms)} The workroom keeps running until you close it in "
                plain "Workroom. This can't be undone."
              end
            end
          end
        end
      end

      def removed_macs
        removed = @summary.removed
        return if removed.empty?

        h3 { 'Signed out' }
        ul(class: :@list) do
          removed.each do |row|
            li do
              strong { row.device.name }
              span { row.status }
            end
          end
        end
      end

      def check
        section(aria: { labelledby: 'check' }) do
          h2(id: 'check') { 'Check a repository' }
          form_with url: workroom_account_check_path, data: { check: true } do |form|
            label(for: 'repository') { 'Repository' }
            form.text_field :repository, id: 'repository', value: @repository,
                                         placeholder: 'owner/name', autocomplete: 'off'
            br
            form.submit 'Check', data: { submitting: 'Checking…' }
          end
          output(aria: { live: 'polite' }) { result_line }
        end
      end

      def result_line
        return if @result.nil?

        plain RESULTS.fetch(@result.status).call(@result)
        return if %i[not_available requested].exclude?(@result.status)

        plain ' '
        owner = @result.repository.split('/').first
        label = @result.status == :requested ? 'Open the install page' : "Ask a #{owner} admin"
        a(href: workroom_install_path(owner:)) { label }
      end

      def dialog_id(device) = "remove-#{device.id}"

      def last_used(device)
        device.last_used_at && "Last used #{time_ago_in_words(device.last_used_at)} ago"
      end

      def workrooms(count) = "#{count} remote workroom#{'s' if count != 1}"

      def keeps(count)
        return 'It has no remote workrooms.' if count.zero?
        return 'Its 1 remote workroom keeps its GitHub access.' if count == 1

        "Its #{count} remote workrooms keep their GitHub access."
      end

      def cut_off(count)
        return 'It has no remote workrooms to cut off.' if count.zero?
        return 'Its 1 remote workroom can no longer fetch or push to GitHub.' if count == 1

        "Its #{count} remote workrooms can no longer fetch or push to GitHub."
      end
  end
end
