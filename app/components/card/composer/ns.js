// The new card form (Components::Card::Composer), and the edit form built on it, which has no place
// or workflow to pick. It posts without this; it only smooths it:
//
// - Changing the place offers that organisation's people and that project's workflows, keeps the
//   ones picked if they still fit, and says where the card will start. A child's workflow counts as
//   picked from the start, because it is its parent's (WORKFLOW.md).
// - Enter in the title goes on to the description. ⌘ Enter, or Ctrl Enter, sends the form.
// - Expand gives the description the whole page.
// - A sent form's button stands down until the page comes back, so a second press creates nothing
//   twice.
// - Leaving with something changed and not sent asks first, in the browser's own words: nothing
//   else can hold a closing tab. What a refused save gave back (`data-unsaved`) is still not saved.
//   A form marked `data-discards`, as the one that deletes the card is, has been confirmed already.
import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'

WebComponent.register(
  class extends WebComponent {
    static componentName = 'card-composer'
    static actions = { change: ['move', 'choose'], click: ['expand'], input: ['joinLines'] }

    connectedCallback() {
      super.connectedCallback()
      this.listeners = new AbortController()
      const { signal } = this.listeners
      this.addEventListener('keydown', this.onKeydown, { signal })
      this.addEventListener('submit', this.onSubmit, { signal })
      // Pressing Expand leaves the caret where it is.
      this.$expandTarget.addEventListener('mousedown', event => event.preventDefault(), { signal })
      window.addEventListener('pageshow', this.onPageshow, { signal })
      window.addEventListener('beforeunload', this.onBeforeunload, { signal })
      document.addEventListener('submit', this.onDiscard, { signal })
      if (this.$placeTarget) this.startMoving()
      this.saved = this.written()
    }

    startMoving() {
      // Options are taken out rather than hidden: Safari lists a hidden one.
      this.people = [...this.$assigneeTarget?.options ?? []]
      this.workflows = [...this.$workflowTarget.options]
      this.chosen = this.$workflowTarget.value || this.$workflowTarget.dataset.chosen
      this.move()
    }

    disconnectedCallback() {
      super.disconnectedCallback()
      this.listeners.abort()
    }

    get place() { return picked(this.$placeTarget).dataset }

    move() {
      const { organisationId, projectId, workflowId } = this.place
      const inPlace = ({ dataset }) => dataset.organisationId === organisationId

      if (this.$assigneeTarget) this.offer(this.$assigneeTarget, this.people, inPlace)

      const [standard, ...others] = this.workflows
      const starts = others.find(({ value }) => value === workflowId)
      standard.textContent = starts?.textContent ?? ''
      Object.assign(standard.dataset, { status: '', colour: '' }, starts?.dataset)
      const isUsed = option => option !== starts &&
        (projectId ? option.dataset.projectIds.split(' ').includes(projectId) : inPlace(option))
      this.offer(this.$workflowTarget, this.workflows, isUsed, this.chosen)
      this.$workflowPillTarget.hidden = this.$workflowTarget.options.length < 2

      this.show()
    }

    // The blank option, and those that fit. A person can be in two organisations, once in each, so
    // the one picked is found again by its value.
    offer(select, [blank, ...options], fits, value = select.value) {
      const offered = options.filter(fits)
      for (const option of offered) option.hidden = option.disabled = false
      select.replaceChildren(blank, ...offered)
      select.value = offered.some(option => option.value === value) ? value : ''
    }

    // The blank option is the project's default by name, so picking it picks that workflow.
    choose() {
      this.chosen = this.$workflowTarget.value || this.place.workflowId
      this.show()
    }

    show() {
      const { status, colour } = picked(this.$workflowTarget).dataset
      this.$statusTarget.textContent = status
      this.$dotTarget.dataset.colour = colour
    }

    expand() {
      this.$formTarget.toggleAttribute('data-expanded')
      this.$formTarget.scrollIntoView({ block: 'nearest' })
    }

    // Pasted lines. A title is one, however long it wraps. The caret stays after what was pasted.
    joinLines({ target }) {
      const { value, selectionStart } = target
      if (!value.includes('\n')) return

      const join = text => text.replace(/\s*\n\s*/g, ' ')
      const caret = join(value.slice(0, selectionStart)).length
      target.value = join(value)
      target.setSelectionRange(caret, caret)
    }

    onKeydown = event => {
      // keyCode 229 too: Safari has ended the composition by the time the key reaches here.
      if (event.key !== 'Enter' || event.isComposing || event.keyCode === 229) return

      if (event.metaKey || event.ctrlKey) {
        event.preventDefault()
        this.$formTarget.requestSubmit()
      } else if (event.target === this.$titleTarget) {
        event.preventDefault()
        this.$('markdown-editor').focus()
      }
    }

    onSubmit = event => {
      if ('sending' in this.dataset) event.preventDefault()
      else this.dataset.sending = ''
    }

    // Brought back by the browser with what was sent still in it, which is saved by now.
    onPageshow = ({ persisted }) => {
      if (!persisted) return

      if ('sending' in this.dataset) {
        delete this.dataset.sending
        delete this.dataset.unsaved
        this.saved = this.written()
      }
      this.discarded = false
    }

    onDiscard = ({ target }) => {
      if ('discards' in target.dataset) this.discarded = true
    }

    onBeforeunload = event => {
      if ('sending' in this.dataset || this.discarded) return
      if ('unsaved' in this.dataset || this.written() !== this.saved) event.preventDefault()
    }

    // Everything the form would post about the card. "Create another" is not about the card.
    written() {
      const fields = new FormData(this.$formTarget)
      fields.delete('another')
      return JSON.stringify([...fields])
    }
  }
)

function picked(select) { return select.options[select.selectedIndex] }
