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
    @pipeline = @project.pipelines.active.in_order.first
  end

  test 'renders one column per lane it is given, in the order given' do
    html = render_module(board(column('todo'), column('doing')))

    assert_equal(%w[column-todo column-doing], html.css('kanban-column').pluck('id'))
  end

  test 'a column counts its cards when it holds all of them' do
    html = render_module(board(column('todo', cards: [card('One'), card('Two')], total: 2)))

    assert_equal '2', html.at_css('#count-todo').text
  end

  # The truncated badge is the reason the count is passed separately from the cards: a column
  # renders a page of its cards and has to say so, rather than claim the page is the whole column.
  test 'a column whose cards were truncated says how many it is showing' do
    html = render_module(board(column('todo', cards: [card('One')], total: 9)))

    assert_equal '1 of 9', html.at_css('#count-todo').text
  end

  test 'cards render in the order the column lists them, each with a link to itself' do
    first = card('First')
    second = card('Second')
    html = render_module(board(column('todo', cards: [first, second], total: 2)))

    assert_equal %w[First Second], html.css('article h3 a').map(&:text)
    assert_equal(["/cards/#{first.id}", "/cards/#{second.id}"],
                 html.css('article h3 a').pluck('href'))
  end

  # Idiomorph matches nodes by id; without one a reordered board destroys and recreates every
  # card. See the module's own docs for what that costs.
  # The lane comes off the CARD, not off the column it is rendered in: ns.js updates this
  # optimistically on drop, and a column-derived value would describe where the card was about to
  # be rather than where it is.
  test 'every card carries an id and its own current lane' do
    one = move_card(card('One'), @pipeline.name, 'doing')
    html = render_module(board(column('doing', cards: [one], total: 1)))
    article = html.at_css('article')

    assert_equal "card-#{one.id}", article['id']
    assert_equal 'doing', article['data-card-state']
  end

  test 'a card with a type renders its icon, labelled for a reader who cannot see it' do
    typed = render_module(board(column('todo', cards: [card('One', type: :bug)], total: 1)))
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
    html = render_module(board(column('todo', cards: [untyped], total: 1)))

    assert_not_nil html.at_css('article')
    assert_nil html.at_css('article span[data-type]')
  end

  # Where the drag handler PATCHes to. Nothing else pins it: ns.test.js builds its own fixture.
  test 'the board names the endpoint a drop posts to' do
    html = render_module(board(column('todo')))

    assert_equal '/cards', html.at_css('kanban-board')['data-update-url']
  end

  test 'an empty column still renders its dropzone, so a card can be dropped into it' do
    html = render_module(board(column('todo')))

    assert_not_nil html.at_css('#dropzone-todo')
    assert_empty html.css('#dropzone-todo article')
    assert_equal '0', html.at_css('#count-todo').text
  end

  # The client refuses a drop the server would refuse anyway, off this attribute. It rides on the
  # board rather than on each card — see the module's docs for why a per-card copy goes stale.
  #
  # Asserted against the constant itself rather than a literal, because the failure that matters is
  # the two drifting apart: the JS fixture in app/components/kanban/board/ns.test.js builds its own
  # markup, so nothing else ties what the server renders to what the client reads.
  test 'the board carries the lane graph and its pipeline' do
    html = render_module(board(column('todo')))
    board_el = html.at_css('kanban-board')

    assert_equal Card::LANE_GRAPH, JSON.parse(board_el['data-lane-graph'])
    assert_equal @pipeline.id, board_el['data-pipeline-id']
    assert_equal "kanban-#{@pipeline.id}", board_el['id']
  end

  # `draggable` is an enumerated HTML attribute, not a boolean: `<article draggable>` (empty value)
  # is invalid and falls back to `auto`, which makes the article NOT draggable. The literal string
  # "true" is required, which is why this asserts the value rather than the attribute's presence.
  test 'cards render draggable, with the attributes the drag handler reads' do
    one = card('One')
    html = render_module(board(column('todo', cards: [one], total: 1)))
    article = html.at_css('article')

    assert_equal 'true', article['draggable']
    assert_equal one.id, article['data-card-id']
  end

  # Cards sit inside the dropzone, not loose in the column: the drop handler is bound to the
  # dropzone, so a card rendered as its sibling is a card nothing can be dropped next to.
  test 'cards render inside the dropzone the drop handler is bound to' do
    html = render_module(board(column('todo', cards: [card('One'), card('Two')], total: 2)))

    assert_equal 2, html.css('#dropzone-todo > article').size
    assert_empty html.css('kanban-column > article')
  end

  # The anchor is the one thing inside a draggable card that is natively draggable itself, and a
  # link drag starts a URL drag rather than the card drag — the article's dragstart never fires.
  test 'the card link opts out of its own native drag' do
    html = render_module(board(column('todo', cards: [card('One')], total: 1)))

    assert_equal 'false', html.at_css('article h3 a')['draggable']
  end

  test 'a column is headed by its lane name' do
    html = render_module(board(column('todo'), column('paused')))

    assert_equal %w[todo paused], html.css('kanban-column h2').map(&:text)
  end

  # Idiomorph matches nodes by id; without these a morph destroys and recreates every card instead
  # of moving it, which loses focus, drag state and any running transition.
  test 'the column, its dropzone and its count all carry ids the morph can match on' do
    html = render_module(board(column('todo')))

    assert_equal 'todo', html.at_css('kanban-column')['data-state']
    assert_equal 'column-todo', html.at_css('kanban-column')['id']
    assert_equal 'dropzone-todo', html.at_css('#dropzone-todo')['id']
    assert_equal 'dropzone', html.at_css('#dropzone-todo')['data-target']
    assert_not_nil html.at_css('#count-todo')
  end

  # CSS modules are resolved from the module's own file path, which is the part of rendering that
  # has no view context to fall back on. A bare `base` here would mean the off-request path is
  # asserting on markup the browser never sees.
  test 'CSS module class names resolve to their hashed names' do
    html = render_module(board(column('todo')))

    board_class = html.at_css('kanban-board')['class']
    digest = board_class[/\Abase_([0-9a-f]+)_/, 1]
    suffix = 'app-components-kanban-board-ns-module'

    assert_not_nil digest, "expected a resolved module name, got #{board_class.inspect}"
    assert_equal "base_#{digest}_#{suffix}", board_class
    # Same stylesheet, so the same digest — a second file's digest here would mean the resolver
    # found the wrong module.
    assert_equal "column_#{digest}_#{suffix}", html.at_css('kanban-column')['class']
  end

  private

    def board(*columns)
      Components::Kanban::Board.new(pipeline: @pipeline, columns:)
    end

    def column(lane, cards: [], total: nil)
      CardsController::KanbanColumn.new(lane:, cards:, total: total || cards.size)
    end

    def card(title, type: :feature)
      Card.create!(title:, type:, creator: users(:one), organisation: organisations(:acme),
                   project: @project)
    end
end
