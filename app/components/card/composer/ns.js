// The new card form (Components::Card::Composer). It posts without this; it only smooths it:
//
// - Changing the place offers that organisation's people and that project's workflows, keeps the
//   ones picked if they still fit, and says where the card will start.
// - Enter in the title goes on to the description. ⌘ Enter, or Ctrl Enter, creates the card.
// - Expand gives the description the whole page.
// - A sent form's button stands down until the page comes back, so a second press creates nothing
//   twice.
import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'

WebComponent.register(
  class extends WebComponent {
    static componentName = 'card-composer'
    static actions = { change: ['move', 'show'], click: ['expand'], input: ['joinLines'] }

    connectedCallback() {
      super.connectedCallback()
      this.listeners = new AbortController()
      const { signal } = this.listeners
      this.addEventListener('keydown', this.onKeydown, { signal })
      this.addEventListener('submit', this.onSubmit, { signal })
      // Pressing Expand leaves the caret where it is.
      this.$expandTarget.addEventListener('mousedown', event => event.preventDefault(), { signal })
      window.addEventListener('pageshow', this.onPageshow, { signal })

      // Options are taken out rather than hidden: Safari lists a hidden one.
      this.people = [...this.$assigneeTarget?.options ?? []]
      this.workflows = [...this.$workflowTarget.options]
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
      this.offer(this.$workflowTarget, this.workflows, option => option !== starts &&
        (projectId ? option.dataset.projectIds.split(' ').includes(projectId) : inPlace(option)))
      this.$workflowPillTarget.hidden = this.$workflowTarget.options.length < 2

      this.show()
    }

    // The blank option, and those that fit. A person can be in two organisations, once in each, so
    // the one picked is found again by its value.
    offer(select, [blank, ...options], fits) {
      const { value } = select
      const offered = options.filter(fits)
      for (const option of offered) option.hidden = option.disabled = false
      select.replaceChildren(blank, ...offered)
      select.value = offered.some(option => option.value === value) ? value : ''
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

    // Pasted lines. A title is one, however long it wraps.
    joinLines({ target }) {
      if (target.value.includes('\n')) target.value = target.value.replace(/\s*\n\s*/g, ' ')
    }

    onKeydown = event => {
      if (event.key !== 'Enter' || event.isComposing) return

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

    onPageshow = ({ persisted }) => {
      if (persisted) delete this.dataset.sending
    }
  }
)

function picked(select) { return select.options[select.selectedIndex] }
