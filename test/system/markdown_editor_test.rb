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

  # Pressed on the page, because the engine's own test can't see a button that asks for the wrong
  # command.
  test 'every button on the toolbar formats the text' do
    sign_in(page, @ada)
    visit new_card_path
    write_in 'card_description', 'word'
    written = { heading: '## word', bold: 'word**x**', italic: 'word*x*', strike: 'word~~x~~',
                bullets: '- word', numbers: '1. word', tasks: '- [ ] word', quote: '> word',
                code: 'word`x`', code_block: "```\nword\n```" }
    assert_equal Components::MarkdownEditor::TOOLS.filter_map { it&.first } - [:link], written.keys

    written.each do |command, markdown|
      button = find("button[aria-label='#{I18n.t(command, scope: 'markdown_editor.tools')}']")
      button.click
      assert_equal 'true', button['aria-pressed'], command
      typed = markdown.include?('x')
      page.driver.with_playwright_page { it.keyboard.type('x') } if typed
      assert_equal markdown, written_in('card_description'), command
      page.driver.with_playwright_page { it.keyboard.press('Backspace') } if typed
      button.click if button['aria-pressed'] == 'true'
      assert_equal 'word', written_in('card_description'), command
    end
  end

  test 'a description nobody changes is never rewritten' do
    sign_in(page, @ada)
    visit edit_card_path(@card)
    assert_selector "#{EDITOR} strong", text: 'bold'
    # Typed, and taken back.
    write_in 'card_description', 'x', :backspace
    assert_equal @by_hand, written_in('card_description')

    fill_in 'Title', with: 'Print the proofs'
    click_button 'Save changes'

    assert_selector 'h1', text: 'Print the proofs'
    assert_equal @by_hand, @card.reload.description
  end

  # The browser asks, so only a browser can show that staying keeps the text, and that a form that
  # is sent, or a card that is deleted, goes without asking.
  test 'leaving a card with something unsaved asks first' do
    asked = []
    sign_in(page, @ada)
    # Counted here and answered by the driver, which leaves unless told to stay.
    page.driver.with_playwright_page do |browser|
      browser.on('dialog', ->(dialog) { asked << dialog.type })
    end

    visit edit_card_path(@card)
    assert_selector "#{EDITOR} strong", text: 'bold'
    click_link 'Cancel'
    assert_current_path card_path(@card)
    assert_empty asked

    visit edit_card_path(@card)
    assert_selector "#{EDITOR} strong", text: 'bold'
    write_in 'card_description', ' and more'
    dismiss_confirm { click_link 'Cancel' }
    assert_equal ['beforeunload'], asked
    assert_current_path edit_card_path(@card)
    assert_selector EDITOR, text: 'and more'

    click_button 'Save changes'
    assert_current_path card_path(@card)
    assert_equal 1, asked.size

    visit edit_card_path(@card)
    fill_in 'Title', with: 'Never saved'
    click_button 'Delete card'
    click_button 'Delete permanently'
    assert_current_path cards_path
    assert_equal 1, asked.size

    visit new_card_path
    fill_in 'Title', with: 'Half an idea'
    page.driver.with_playwright_page(&:reload)
    assert_field 'Title', with: ''
    assert_equal 2, asked.size
  end

  test 'somebody writing the description marks it for everybody else' do
    # Moving from one field to another releases the first and claims the second, and the server may
    # answer the two in either order. So she leaves the title, where the form starts, before
    # anybody is watching, and later leaves the description for no field at all.
    leave_the_form = lambda do
      second_session.find(:element, text: 'Edit card', exact_text: true, match: :first).click
    end
    [[second_session, @grace], [page, @ada]].each do |session, user|
      sign_in(session, user)
      session.visit edit_card_path(@card)
      session.assert_selector EDITOR
      session.assert_selector 'sync-stream[data-sync-status="live"]', visible: :all
      leave_the_form.call if session == second_session
    end

    write_in 'card_description', ' more', session: second_session

    assert_selector 'label[for=card_description][data-sync-locked]'
    leave_the_form.call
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
