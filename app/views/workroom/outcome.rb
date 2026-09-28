# frozen_string_literal: true

module Views
  # Every one-step page of the Workroom sign-in (design D4, D5, D21; eng D38): the Mac's result
  # page, each sign-in failure, and the signed-out entry to Workroom access. One heading, one line
  # and one next step each, from COPY below; no cause travels in a URL.
  #
  # A Mac flow cannot be restarted from the browser (the Mac holds the PKCE verifier), so its
  # restart actions are an instruction; a web flow gets a button.
  class Workroom::Outcome < Application
    MAC_RESTART = 'Start again from Workroom on your Mac.'

    COPY = {
      signed_in: { heading: 'Workroom is signed in' },
      finishing: { heading: 'Finishing sign-in…', body: 'This takes a few seconds.' },
      not_finished: { heading: "Workroom didn't finish signing in", body: MAC_RESTART },
      cancelled: { heading: 'Sign-in cancelled', body: 'Nothing changed.',
                   action: 'Sign in with GitHub' },
      expired: { heading: 'This sign-in link has expired',
                 body: 'Sign-in links work once, for a short time.',
                 action: 'Sign in with GitHub' },
      linked_elsewhere: { heading: 'This Codaset account is linked to a different GitHub account',
                          body: 'Sign in to GitHub with that account.',
                          action: 'Sign in with GitHub again' },
      no_verified_email: { heading: 'Your GitHub account has no verified email',
                           body: 'Verify your primary email on GitHub, then sign in again.',
                           action: 'Sign in with GitHub' },
      rate_limited: { heading: 'Too many attempts', body: 'Wait a minute, then try again.',
                      action: 'Try again' },
      github_unavailable: { heading: "GitHub isn't responding",
                            body: 'Try again in a few minutes.', action: 'Try again' },
      service_unavailable: { heading: 'Sign-in is unavailable right now',
                             body: 'Try again in a few minutes.', action: 'Try again' },
      signed_out: { heading: 'Sign in to manage Workroom access',
                    body: 'See the Macs signed in to Workroom and check repositories.',
                    action: 'Sign in with GitHub' }
    }.freeze

    prop :outcome, Symbol
    prop :flow, String, default: 'web'
    prop :attempt, _Nilable(Broker::SignInAttempt), default: nil

    def page_title = "#{copy[:heading]} · Codaset"

    def view_template
      h1 { copy[:heading] }
      if @outcome == :signed_in then signed_in
      elsif copy[:body] then p { copy[:body] }
      end
      next_step
    end

    private

      def copy = COPY.fetch(@outcome, COPY[:expired])

      def signed_in
        p do
          plain 'as '
          strong { "@#{@attempt.login}" }
          plain " (#{@attempt.email}). You can close this tab and go back to Workroom."
        end
      end

      def next_step
        return if copy[:action].nil?
        return p { MAC_RESTART } if @flow == 'mac'

        a(href: workroom_sign_in_path, data: { variant_button: true }) { copy[:action] }
      end
  end
end
