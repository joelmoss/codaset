# frozen_string_literal: true

require 'application_system_test_case'

# Writing cards and comments in Components::MarkdownEditor. What it writes for each kind of text is
# its engine's own test (engine.test.js); here is what needs a browser: typing, and a page that
# changes around the person typing.
class MarkdownEditorTest < ApplicationSystemTestCase
  EDITOR = 'markdown-editor [contenteditable=true]'

  setup do
    @ada = User.create!(email_address: 'ada@example.test')
    @grace = User.create!(email_address: 'grace@example.test')
    @organisation = Organisation.create!(name: 'Acme', creator: @ada)
    [@ada, @grace].each { OrganisationMembership.create!(user: it, organisation: @organisation) }
    @project = Project.create!(name: 'Website', organisation: @organisation)
    # Written by hand, in ways the editor would not have written it.
    @by_hand = "*  first\n*  second\n\n\n\nA __bold__ claim"
    @card = Card.create!(title: 'Print proofs', type: :bug, creator: @ada, project: @project,
                         organisation: @organisation, description: @by_hand)
  end

  test 'a card written as formatted text is kept as Markdown, and the next starts where it did' do
    sign_in(page, @ada)
    visit new_card_path
    assert_selector EDITOR
    select 'Website', from: 'Project'
    choose 'Feature', allow_label_click: true
    find_field('Title').send_keys('Rework booking', :enter)
    # Enter in the title went on to the description.
    page.driver.with_playwright_page do |browser|
      browser.keyboard.type('Pick a **date** first')
      # An empty line is not something to keep.
      3.times { browser.keyboard.press('Enter') }
      browser.keyboard.type('- [ ] See https://x.test/a_b')
    end
    click_button 'Expand'
    # Pressing it leaves the caret in the text.
    assert_selector "#{EDITOR}:focus"
    check 'Create another'
    click_button 'Create card'

    assert_text I18n.t('flash.cards.created', card: 'Rework booking')
    card = Card.find_by!(title: 'Rework booking')
    assert_equal [@project, 'feature'], [card.project, card.type]
    # A form posts each new line as two characters, whatever wrote it.
    assert_equal "Pick a **date** first\n\n- [ ] See https://x.test/a_b",
                 card.description.delete("\r")
    assert_field 'Title', with: ''
    assert_select 'Project', selected: 'Website'
    assert_checked_field 'Feature', visible: :all
  end

  test 'a description nobody changes is never rewritten' do
    sign_in(page, @ada)
    visit edit_card_path(@card)
    assert_selector "#{EDITOR} strong", text: 'bold'
    # Typed, and taken back.
    write_in 'card_description', 'x', :backspace
    assert_equal @by_hand, written_in('card_description')

    fill_in 'Title', with: 'Print the proofs'
    click_button 'Update Card'

    assert_selector 'h1', text: 'Print the proofs'
    assert_equal @by_hand, @card.reload.description
  end

  test 'somebody writing the description marks it for everybody else' do
    [page, second_session].zip([@ada, @grace]) do |session, user|
      sign_in(session, user)
      session.visit edit_card_path(@card)
      session.assert_selector EDITOR
    end

    write_in 'card_description', ' more', session: second_session

    assert_selector 'label[for=card_description][data-sync-locked]'
    second_session.find_field('Title').click
    assert_no_selector 'label[for=card_description][data-sync-locked]'
  end

  test 'a comment being written or edited keeps its text and caret as the page changes' do
    mine = comment('Mine, as it was')
    sign_in(page, @ada)
    visit card_path(@card)
    assert_selector 'sync-stream[data-sync-status="live"]'
    write_in 'new_comment_body', 'A **draft**'
    edit = "#comment_#{mine.id}_edit"
    page.find("#comment_#{mine.id}").hover
    find("#{edit} summary").click
    assert_selector "#{edit} #{EDITOR}:focus", text: 'Mine, as it was'

    comment('And another thing', by: @grace)

    assert_text 'And another thing'
    page.driver.with_playwright_page { it.keyboard.type(', and more') }
    assert_selector "#{edit} #{EDITOR}:focus", text: 'Mine, as it was, and more'
    assert_selector '#new_comment strong', text: 'draft'
    assert_equal 'A **draft**', written_in('new_comment_body')

    page.driver.with_playwright_page { it.keyboard.press('Control+Enter') }
    # Sent, and the page is back.
    assert_no_selector "#{edit}[open]"
    assert_selector "#comment_#{mine.id}", text: 'Mine, as it was, and more'
    assert_equal 'Mine, as it was, and more', mine.reload.body
  end

  test 'an edit not open follows the comment, and a cancelled one goes back to it' do
    mine = comment('First')
    sign_in(page, @ada)
    visit card_path(@card)
    assert_selector 'sync-stream[data-sync-status="live"]'
    row = "#comment_#{mine.id}"
    find(row).hover
    find("#{row} summary").click
    find("#{row} #{EDITOR}").send_keys(' changed', :escape)
    assert_selector "#{row} summary:focus"

    Card::EditComment.call(card: @card, comment: mine, actor: @ada, body: 'Second')

    assert_selector row, text: 'Second'
    find("#{row} summary").click
    assert_selector "#{row} #{EDITOR}", exact_text: 'Second'
  end

  test 'an empty comment is not sent, and says why' do
    sign_in(page, @ada)
    visit card_path(@card)
    write_in 'new_comment_body', 'x', :backspace

    click_button 'Comment'

    assert_selector '#new_comment [role=alert]', text: I18n.t('markdown_editor.required')
    assert_empty @card.comments
  end

  private

    def comment(body, by: @ada)
      Card::AddComment.call(card: @card, actor: by, body:).value
    end
end
