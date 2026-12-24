# frozen_string_literal: true

# Part of the made-up set (db/seeds/synthetic.rb loads this last): a few pieces of work written out
# in full, where the bulk cards have only a title and a stock sentence. Each is told through the
# app's own commands (Seeds::Story). Open these to see a card page with something on it:
#
#   Acme Corp   Launch the new pricing page    A parent with children in every state, one of them
#                                              blocked by a card in another project.
#               Customers charged twice when   A bug that was paused, closed, reopened and discussed
#               a payment retries              at length, with markdown and an edited comment.
#               Support dark mode              Finished but still open, with every child closed.
#               Customer Support               A project of tickets on a Support desk workflow. Its
#                                              Open status is full and refuses another card.
#   Initech     Rate limit the public API      The middle of a chain of blockers, moved here from
#                                              another project.
#               Retire API v1                  A parent whose next free child is not its first.

acme, initech = ['Acme Corp', 'Initech'].map { Organisation.find_by!(name: it, personal: false) }
ada, grace, alan, katherine, linus, margaret, ken, radia = %w[
  ada.lovelace grace.hopper alan.turing katherine.johnson linus.torvalds margaret.hamilton
  ken.thompson radia.perlman
].map { Seeds.user(it) }

website, mobile, billing = ['Website Relaunch', 'Mobile App', 'Billing Platform'].map do |name|
  acme.projects.find_by!(name:)
end
delivery = acme.workflows.find_by!(name: 'Delivery')

# --- A launch, split into children ----------------------------------------------------------------

Seeds::Story.tell(acme, 'Launch the new pricing page') do |title|
  on 41.days, ada
  launch = card title, project: website, type: :feature, description: <<~MARKDOWN
    Replace the three pricing pages with one that a visitor can understand without talking to sales.

    ## What it needs

    - One page with all three plans side by side
    - Monthly and yearly prices, read from Billing rather than typed into the page
    - Signup buttons that carry the chosen plan through to checkout

    ## Not in this launch

    - Enterprise quotes, which stay on the contact form
    - Prices in other currencies

    ## How we'll know it worked

    More visitors reach checkout from pricing. Today it is **3.1%**, and we want at least 4%.
  MARKDOWN
  prices = child launch, 'Agree the plan names and prices', type: :chore
  design = child launch, 'Design the plan comparison table'
  build = child launch, 'Build the pricing page', description: <<~MARKDOWN
    - [x] Plan cards, monthly and yearly
    - [x] Comparison table
    - [ ] Keyboard and screen reader check
    - [ ] Looks right at 320px
  MARKDOWN
  currency = child launch, 'Show prices in the visitor’s own currency'
  signup = child launch, 'Carry the chosen plan from signup to checkout', description: <<~MARKDOWN
    The button opens signup with the plan already chosen: `/signup?plan=team&billing=yearly`.

    An unknown plan falls back to the free one.
  MARKDOWN
  old_pages = <<~MARKDOWN
    | Old page | New page |
    | --- | --- |
    | `/pricing/teams` | `/pricing#team` |
    | `/pricing/business` | `/pricing#business` |
    | `/plans` | `/pricing` |
  MARKDOWN
  redirects = child launch, 'Redirect the old pricing pages', type: :chore, description: old_pages
  publish = child launch, 'Publish the page and announce it', type: :chore
  assign launch, margaret

  on 40.days, margaret
  move launch, 'Plan · Doing'
  api = card 'Serve plan prices from the billing API',
             project: billing, workflow: delivery, type: :feature,
             description: 'The pricing page needs `GET /plans` with the monthly and yearly price ' \
                          'of each plan, so that a price is changed in one place.'
  block signup, by: api
  block publish, by: build
  block publish, by: signup
  block publish, by: redirects
  [build, signup, redirects, publish].each { move it, 'Build · To do' }

  on 39.days, katherine
  assign prices, katherine
  move prices, 'Plan · Doing'
  comment prices, 'Free, Team and Business. Team is £9 a person each month and Business is £19, ' \
                  'with two months free on yearly.'

  on 36.days, ada
  comment prices, 'Agreed with finance. Closing this.'
  move prices, 'Plan · Done'
  close prices, 'Shipped'

  on 35.days, grace
  assign design, grace
  move design, 'Plan · Doing'

  on 30.days, grace
  comment design, 'The table has 22 rows. I’d group them under Projects, Security and Support, ' \
                  'and show only the differences until somebody asks for the rest.'

  on 29.days, margaret
  comment design, 'Yes to grouping. Please show every row though: people compare by searching ' \
                  'the page.'

  on 26.days, grace
  move design, 'Plan · Done'
  close design, 'Shipped'

  on 25.days, margaret
  comment currency, 'Billing only charges in pounds, so this would show a price nobody pays. ' \
                    'We can file it again when Billing supports it.'
  close currency, "Won't do"
  move launch, 'Build · Doing'

  on 21.days, grace
  assign build, grace
  move build, 'Build · Doing'

  on 12.days, katherine
  assign api, katherine
  move api, 'Building'
  comment api, 'Names and prices are in. Yearly prices are next, and they need the discount rule ' \
               'from the old checkout.'

  on 6.days, alan
  old_page = card 'Old pricing page still comes first in search', project: website, type: :bug
  relate old_page, redirects
  comment old_page, 'Search for “acme pricing” and `/pricing/teams` is the first result. The ' \
                    'redirects should settle it.'

  on 4.days, grace
  move build, 'QA · Doing'
  comment build, 'Ready to test on staging. The yearly switch uses made-up prices until the API ' \
                 'is done.'

  on 2.days, margaret
  comment launch, <<~MARKDOWN
    Where we are:

    1. The page is in QA.
    2. Signup waits for the billing API, which Katherine expects to finish this week.
    3. **Nobody has the redirects yet.** They need no other work first, so please take them.
  MARKDOWN

  on 1.day, alan
  comment build, 'At 320px the comparison table is wider than the page. Everything else passes.'
end

# --- A bug with a long history --------------------------------------------------------------------

Seeds::Story.tell(acme, 'Customers charged twice when a payment retries') do |title|
  on 24.days, katherine
  bug = card title, project: billing, type: :bug, description: <<~MARKDOWN
    Some customers are charged twice when the payment provider is slow and we try again.

    ## Steps

    1. Make the provider's test server wait 35 seconds before it answers.
    2. Pay an invoice.
    3. Look at the customer's payments: there are two.

    ## Expected

    One charge, however many times we ask.
  MARKDOWN

  on 23.days, ada
  move bug, 'Accepted'
  assign bug, alan
  comment bug,
          'Four customers so far, about £310 in total. This comes before anything else in Billing.'

  on 22.days, alan
  move bug, 'Fixing'
  comment bug, <<~MARKDOWN
    Found it. Every attempt makes a new key, so the provider takes the second one for a new payment:

    ```ruby
    def charge(invoice)
      provider.charge(invoice.total, idempotency_key: SecureRandom.uuid)
    end
    ```

    The key should come from the invoice, so that a retry sends the same one.
  MARKDOWN

  on 21.days, alan
  comment bug, 'Katherine, can you send me the charges for the four customers? I want to be sure ' \
               'they are all this and not something else.'
  move bug, 'Waiting on reporter'

  on 19.days, katherine
  comment bug, <<~MARKDOWN
    | Customer | Charges | Seconds apart |
    | --- | --- | --- |
    | Northwind | 2 × £90 | 31 |
    | Contoso | 2 × £45 | 30 |
    | Fabrikam | 2 × £120 | 31 |
    | Tailspin | 2 × £55 | 32 |
  MARKDOWN

  on 19.days - 3.hours, alan
  move bug, 'Fixing'
  comment bug, 'All about 30 seconds apart, which is our timeout. Same cause.'

  on 17.days, alan
  move bug, 'Fixed'
  close bug, 'Done'
  refunds = card 'Refund the customers charged twice', project: billing, workflow: delivery,
                                                       type: :chore
  relate refunds, bug
  assign refunds, katherine

  on 15.days, katherine
  move refunds, 'Building'
  comment refunds, 'Northwind and Contoso are refunded. Fabrikam’s card has expired, so that one ' \
                   'needs a bank transfer.'

  on 5.days, grace
  reopen bug
  comment bug, 'This is back. Tailspin was charged twice yesterday, 4 minutes apart this time.'
  move bug, 'Fixing'

  on 5.days - 2.hours, alan
  note = comment bug, 'The background job retries too, and it has a key of its own.'
  edit_comment note, 'The background job retries too, and it makes a new invoice first, so the ' \
                     'key is different. The first fix covers only retries within one request.'

  on 3.days, ada
  comment bug, <<~MARKDOWN
    Let's not close it this time until:

    - [x] The job reuses the invoice it already made
    - [ ] A test covers a retry from the job
    - [ ] A day has passed in production with no pair of matching charges
  MARKDOWN
end

# --- Finished, but nobody has closed it -----------------------------------------------------------

Seeds::Story.tell(acme, 'Support dark mode') do |title|
  on 52.days, margaret
  dark = card title, project: mobile, type: :feature, workflow: mobile.default_workflow,
                     description: 'Follow the phone’s setting, with a switch in Settings to ' \
                                  'choose light or dark instead.'
  colours = child dark, 'Replace fixed colours with theme colours', type: :chore
  switch = child dark, 'Add the appearance setting'
  charts = child dark, 'Make the charts readable on a dark background', type: :bug
  assign dark, margaret
  move dark, 'In progress'

  { colours => [48.days, alan], switch => [40.days, grace], charts => [33.days, alan] }
    .each do |part, (started, person)|
      on started, person
      assign part, person
      move part, 'In progress'

      on started - 4.days, person
      move part, 'Review'

      on started - 5.days, margaret
      move part, 'Done'
      close part, 'Shipped'
    end

  on 27.days, margaret
  comment dark, 'Everything is in the 4.2 release. I’ll close this once it has been out for a week.'
  move dark, 'Done'
end

# --- A support desk -------------------------------------------------------------------------------

# A workflow of Acme Corp's own rather than a linked copy, which could not be given a limit here.
desk = acme.workflows.find_by(name: 'Support desk') ||
       Workflow.create_from_template!(:support, organisation: acme)
support = Project.find_or_create_by!(name: 'Customer Support', organisation: acme) do |project|
  project.default_workflow = desk
end
open_tickets = desk.statuses.active.find_by!(name: 'Open')
if open_tickets.card_limit.nil?
  result = Workflows::SetStatusCardLimit.call(workflow: desk, actor: acme.creator, card_limit: 3,
                                              status_id: open_tickets.id, blocks: true)
  raise "Limiting Open failed: #{result.message}" if result.refused?
end

Seeds::Story.tell(acme, 'Northwind: two charges on one invoice') do |title|
  on 23.days + 6.hours, katherine
  charged = card title, project: support, type: :bug,
                        description: "> Hi, we've been charged £90 twice for invoice 2041. Can " \
                                     "you refund one of them?\n\nFrom Northwind’s finance team."
  assign charged, katherine
  move charged, 'Open'

  on 15.days, katherine
  bug = Card.find_by(organisation: acme, title: 'Customers charged twice when a payment retries')
  relate charged, bug if bug
  comment charged, 'Refunded £90 and explained what happened. They’re happy.'
  move charged, 'Resolved'
  close charged, 'Solved'

  on 9.days, grace
  sso = card 'Contoso: can’t sign in with their new email domain', project: support, type: :bug
  assign sso, grace
  move sso, 'Open'
  comment sso, 'All 14 people moved from `contoso.example` to `contoso-group.example` last ' \
               'weekend. I’ve asked for the list of old and new addresses.'
  move sso, 'Waiting on customer'

  on 7.days, alan
  spam = card 'Cheap website traffic, guaranteed', project: support, type: :chore
  close spam, 'Spam'
  bounced = card 'Fabrikam: invitations never arrive', project: support, type: :bug
  assign bounced, alan
  move bounced, 'Open'
  comment bounced, 'Our mail provider is blocking their domain after one bounce. I’ve asked them ' \
                   'to lift it: ticket 88123.'
  move bounced, 'Waiting on vendor'

  on 3.days, margaret
  export = card 'Tailspin: export stops at 10,000 rows', project: support, type: :bug
  assign export, margaret
  move export, 'Open'
  comment export, 'I can see the same with a copy of their project. The file ends in the middle ' \
                  'of a row.'

  on 2.days, katherine
  invoice = card 'Adventure Works: put our order number on invoices', project: support,
                                                                      type: :feature
  assign invoice, katherine
  move invoice, 'Open'

  on 1.day, grace
  seats = card 'Wingtip: removed three people, same bill', project: support, type: :bug
  assign seats, grace
  move seats, 'Open'

  on 5.hours, ada
  card 'Litware: is there a way to restore a deleted project?', project: support, type: :feature
  card 'Proseware: calendar shows Sunday as the first day', project: support, type: :bug
end

# --- A chain of blockers, and a parent to work through --------------------------------------------

api, onboarding = ['API v2', 'Onboarding Flow'].map { |name| initech.projects.find_by!(name:) }

Seeds::Story.tell(initech, 'Rate limit the public API') do |title|
  on 31.days, radia
  limit = card title, project: onboarding, type: :feature, description: <<~MARKDOWN
    One customer's script made 40,000 requests in an hour and slowed the API for everybody.

    Past the limit, answer `429` with a `Retry-After` header.
  MARKDOWN

  on 30.days, ada
  relocate limit, api
  numbers = card 'Choose the API rate limits', project: api, type: :chore
  docs = card 'Publish the API v2 reference', project: api, type: :chore
  announce = card 'Tell customers that API v2 is ready', project: api, type: :chore
  block limit, by: numbers
  block docs, by: limit
  block announce, by: docs

  on 28.days, ken
  assign numbers, ken
  move numbers, 'In progress'
  comment numbers, <<~MARKDOWN
    Requests a minute, over the last 30 days:

    | | Typical | Busiest |
    | --- | --- | --- |
    | Free | 4 | 55 |
    | Paid | 38 | 410 |

    I suggest **60** for free and **600** for paid. Only the one script would have reached either.
  MARKDOWN

  on 26.days, ada
  comment numbers, 'Good. Go with those.'
  move numbers, 'Done'
  close numbers, 'Shipped'

  on 10.days, margaret
  assign limit, margaret
  move limit, 'In progress'

  on 3.days, margaret
  comment limit, 'Counting works. What’s left is the `Retry-After` header and a way to raise the ' \
                 'limit for one customer.'
  move docs, 'Ready'
end

Seeds::Story.tell(initech, 'Retire API v1') do |title|
  on 20.days, linus
  retire = card title, project: api, type: :chore, description: <<~MARKDOWN
    API v1 goes away once nobody depends on it. The children are in the order to do them.
  MARKDOWN
  usage = child retire, 'List the customers still calling v1'
  warning = child retire, 'Add a deprecation header to v1 answers'
  email = child retire, 'Write to the customers still on v1'
  dashboard = child retire, 'Move our own dashboard to v2'
  webhooks = child retire, 'Move webhooks to the v2 format', type: :feature
  switch_off = child retire, 'Turn v1 off'
  child retire, 'Delete the v1 code'
  assign retire, linus
  move retire, 'In progress'
  block email, by: warning
  [warning, email, dashboard, webhooks].each do |part|
    block switch_off, by: part
    move part, 'Ready'
  end

  on 18.days, radia
  assign usage, radia
  move usage, 'In progress'

  on 16.days, radia
  comment usage, 'Eleven customers, and our own dashboard. Three of them make 90% of the calls.'
  move usage, 'Done'
  close usage, 'Shipped'

  on 4.days, ken
  assign warning, ken
  move warning, 'Review'
end
