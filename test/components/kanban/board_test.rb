# frozen_string_literal: true

require 'test_helper'
require_relative '../../test_helpers/phlex_render_test_helper'

# The board's markup, asserted without a request. These used to be reachable only through
# `get cards_path`, which is why the cards controller test became the home for every rendering
# fact in the app. See PhlexRenderTestHelper for the seam.
class Components::Kanban::BoardTest < ActiveSupport::TestCase
  include PhlexRenderTestHelper

  setup do
    @project = Project.create!(name: 'Roadrunner', organisation: organisations(:acme))
    @todo = statuses(:acme_plan_todo)
    @doing = statuses(:acme_plan_doing)
  end

  test 'renders one column per status it is given, in the order given, keyed on the status id' do
    html = render_module(board(column(@todo), column(@doing)))

    assert_equal(["column-#{@todo.id}", "column-#{@doing.id}"],
                 html.css('kanban-column').pluck('id'))
  end

  test 'a column is headed by its status name' do
    html = render_module(board(column(statuses(:acme_triage)), column(@doing)))

    assert_equal(%w[Triage Doing], html.css('kanban-column h3').map { it.text.strip })
  end

  test 'a column header shows its status colour' do
    @doing.update!(colour: 'pink')
    html = render_module(board(column(@doing)))

    assert_equal 'pink', html.at_css('kanban-column h3 [data-colour]')['data-colour']
  end

  # A stage cell above every column, naming the stage over the first column of each run and
  # continuing its rule over the next column when that one is in the same stage. Placed by grid
  # flow, never by an inline style, which the app's CSP refuses.
  test 'statuses are grouped under a heading per stage, spanning their columns' do
    html = render_module(board(column(statuses(:acme_triage)), column(@todo), column(@doing),
                               column(statuses(:acme_build_todo))))

    assert html.at_css('kanban-board').key?('data-staged')
    assert_equal(%w[stage column stage column stage column stage column],
                 html.css('kanban-board > *').map { it['id'].split('-').first })
    cells = html.css('kanban-board > [id^="stage-cell-"]')
    assert_equal(['', 'Plan', '', 'Build'], cells.map { it.text.strip })
    assert_equal([false, true, false, false], cells.map { it.key?('data-continues') })
    assert_empty html.css('[style]')
  end

  test 'a workflow with no stages renders no stage row' do
    html = render_module(Components::Kanban::Board.new(
                           workflow: workflows(:globex_kanban),
                           columns: [column(statuses(:globex_backlog))]
                         ))

    assert_nil html.at_css('kanban-board')['data-staged']
    assert_empty html.css('[id^="stage-"]')
  end

  test 'a column counts its cards when it holds all of them' do
    html = render_module(board(column(@todo, cards: [card('One'), card('Two')], total: 2)))

    assert_equal '2', html.at_css("#count-#{@todo.id}").text
  end

  # The truncated badge is the reason the count is passed separately from the cards: a column
  # renders a page of its cards and has to say so, rather than claim the page is the whole column.
  test 'a column whose cards were truncated says how many it is showing' do
    html = render_module(board(column(@todo, cards: [card('One')], total: 9)))

    assert_equal '1 of 9', html.at_css("#count-#{@todo.id}").text
  end

  test 'cards render in the order the column lists them, each with a link to itself' do
    first = card('First')
    second = card('Second')
    html = render_module(board(column(@todo, cards: [first, second], total: 2)))

    assert_equal %w[First Second], html.css('article h4 a').map(&:text)
    assert_equal(["/cards/#{first.id}", "/cards/#{second.id}"],
                 html.css('article h4 a').pluck('href'))
  end

  # The morph matches nodes by id; without one a reordered board destroys and recreates every
  # card. See the module's own docs for what that costs.
  # The status comes off the CARD, not off the column it is rendered in: ns.js updates this
  # optimistically on drop, and a column-derived value would describe where the card was about to
  # be rather than where it is.
  test 'every card carries an id and its own current status' do
    one = card('One', state: @doing.id)
    html = render_module(board(column(@doing, cards: [one], total: 1)))
    article = html.at_css('article')

    assert_equal "card-#{one.id}", article['id']
    assert_equal @doing.id, article['data-card-state']
  end

  test 'a card with a type renders its icon, labelled for a reader who cannot see it' do
    typed = render_module(board(column(@todo, cards: [card('One', type: :bug)], total: 1)))
    icon = typed.at_css('article span[data-type]')

    assert_equal 'bug', icon['data-type']
    assert_equal 'Type: bug', icon['aria-label']
    assert_equal 'bug', icon['title']
  end

  # The other half of that branch. Type is validated on write, so a card only reaches the board
  # without one through a partial select — but the module branches on it, and an unguarded
  # `data-type` would render an icon for a type that is not there.
  test 'a card with no type renders no icon' do
    untyped = card('One').tap { it.type = nil }
    html = render_module(board(column(@todo, cards: [untyped], total: 1)))

    assert_not_nil html.at_css('article')
    assert_nil html.at_css('article span[data-type]')
  end

  # Where the drag handler PATCHes to. Nothing else pins it: ns.test.js builds its own fixture.
  test 'the board names its workflow and the endpoint a drop posts to' do
    html = render_module(board(column(@todo)))
    board_el = html.at_css('kanban-board')

    assert_equal '/cards', board_el['data-update-url']
    assert_equal workflows(:acme_delivery).id, board_el['data-workflow-id']
    assert_equal "kanban-#{workflows(:acme_delivery).id}", board_el['id']
  end

  test 'an empty column still renders its dropzone, so a card can be dropped into it' do
    html = render_module(board(column(@todo)))

    assert_not_nil html.at_css("#dropzone-#{@todo.id}")
    assert_empty html.css("#dropzone-#{@todo.id} article")
    assert_equal '0', html.at_css("#count-#{@todo.id}").text
  end

  # `draggable` is an enumerated HTML attribute, not a boolean: `<article draggable>` (empty value)
  # is invalid and falls back to `auto`, which makes the article NOT draggable. The literal string
  # "true" is required, which is why this asserts the value rather than the attribute's presence.
  test 'cards render draggable, with the attributes the drag handler reads' do
    one = card('One')
    html = render_module(board(column(@todo, cards: [one], total: 1)))
    article = html.at_css('article')

    assert_equal 'true', article['draggable']
    assert_equal one.id, article['data-card-id']
  end

  # Cards sit inside the dropzone, not loose in the column: the drop handler is bound to the
  # dropzone, so a card rendered as its sibling is a card nothing can be dropped next to.
  test 'cards render inside the dropzone the drop handler is bound to' do
    html = render_module(board(column(@todo, cards: [card('One'), card('Two')], total: 2)))

    assert_equal 2, html.css("#dropzone-#{@todo.id} > article").size
    assert_empty html.css('kanban-column > article')
  end

  # The anchor is the one thing inside a draggable card that is natively draggable itself, and a
  # link drag starts a URL drag rather than the card drag — the article's dragstart never fires.
  test 'the card link opts out of its own native drag' do
    html = render_module(board(column(@todo, cards: [card('One')], total: 1)))

    assert_equal 'false', html.at_css('article h4 a')['draggable']
  end

  # The morph matches nodes by id; without these it destroys and recreates every card instead
  # of moving it, which loses focus, drag state and any running transition.
  test 'the column, its dropzone and its count all carry ids the morph can match on' do
    html = render_module(board(column(@todo)))

    assert_equal @todo.id, html.at_css('kanban-column')['data-state']
    assert_equal "column-#{@todo.id}", html.at_css('kanban-column')['id']
    assert_equal 'dropzone', html.at_css("#dropzone-#{@todo.id}")['data-target']
    assert_not_nil html.at_css("#count-#{@todo.id}")
  end

  # CSS modules are resolved from the module's own file path, which is the part of rendering that
  # has no view context to fall back on. A bare `base` here would mean the off-request path is
  # asserting on markup the browser never sees.
  test 'CSS module class names resolve to their hashed names' do
    html = render_module(board(column(@todo)))

    board_class = html.at_css('kanban-board')['class']
    digest = board_class[/\Abase_([0-9a-f]+)_/, 1]
    suffix = 'app-components-kanban-board-ns-module'

    assert_not_nil digest, "expected a resolved module name, got #{board_class.inspect}"
    assert_equal "base_#{digest}_#{suffix}", board_class
    # Same stylesheet, so the same digest — a second file's digest here would mean the resolver
    # found the wrong module.
    assert_equal "column_#{digest}_#{suffix}", html.at_css('kanban-column')['class']
  end

  # --- Rendered moves (ADR 0003) -------------------------------------------------------------

  test 'each card carries the statuses its viewer may not move it to, by index into the reasons' do
    editorial = workflows(:acme_editorial)
    legal = statuses(:editorial_legal_review)
    story = card('Story', project: Project.create!(name: 'Mag', organisation: organisations(:acme),
                                                   default_workflow: editorial),
                          state: legal.id)
    rules = Workflow::Rules.new(editorial, actor: users(:two))

    html = render_module(Components::Kanban::Board.new(
                           workflow: editorial, rules:,
                           columns: [column(legal, cards: [story])]
                         ))

    reasons = JSON.parse(html.at_css('kanban-board')['data-reasons'])
    refused = JSON.parse(html.at_css("#card-#{story.id}")['data-refused'])
    expected = rules.refusals(story).transform_values(&:message)
    assert_equal expected, refused.transform_values { reasons[it] }.to_h
    role = I18n.t('commands.refused.role_required', roles: 'Legal', status: 'Scheduled')
    assert_includes reasons, role
  end

  test 'a card with nothing refused carries no refusals at all' do
    rules = Workflow::Rules.new(workflows(:acme_delivery), actor: users(:one))
    free = card('Free', state: @todo.id)

    html = render_module(Components::Kanban::Board.new(
                           workflow: workflows(:acme_delivery), rules:,
                           columns: [column(@todo, cards: [free])]
                         ))

    assert_nil html.at_css("#card-#{free.id}")['data-refused']
  end

  # The client derives the limit from the column's true total, which a truncated column does not
  # show, and says what the server would say.
  test 'a limited column carries its limit, its total and both of its sentences' do
    @doing.update!(card_limit: 3, card_limit_blocks: true)

    html = render_module(board(column(@doing, total: 4)))
    column_el = html.at_css("#column-#{@doing.id}")

    assert_equal '4', column_el['data-total']
    assert_equal '3', column_el['data-card-limit']
    assert_equal 'true', column_el['data-limit-blocks']
    assert_equal I18n.t('commands.refused.limit_reached', status: 'Doing', limit: 3),
                 column_el['data-limit-reason']
    assert_equal 'true', html.at_css("#count-#{@doing.id}")['data-over-limit']
    assert_equal '4 / 3', html.at_css("#count-#{@doing.id}").text
  end

  private

    def board(*columns)
      Components::Kanban::Board.new(workflow: workflows(:acme_delivery), columns:)
    end

    def column(status, cards: [], total: nil)
      CardsController::KanbanColumn.new(status:, cards:, total: total || cards.size)
    end

    def card(title, type: :feature, **attrs)
      Card.create!(title:, type:, creator: users(:one), organisation: organisations(:acme),
                   project: @project, **attrs)
    end
end
