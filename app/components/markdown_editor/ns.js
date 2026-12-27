// Puts a formatted text editor in place of a Markdown textarea (Components::MarkdownEditor).
//
// The textarea stays the form's field: the editor writes to it as the text changes, so everything
// that reads the form still does. Until the editor has loaded, or if it can't, the textarea is there
// to type in, and what was typed meanwhile, and the caret, go over to the editor when it is ready.
//
// - ⌘ Enter, or Ctrl Enter, sends the form. Caught on the way down, or the editor would take the
//   key first and end a code block with it.
// - The editor's own markup is none of the server's, so a live update (Sync runtime `morph.js`)
//   passes over it whole while it is running. A form that is reset, as when a comment's edit is
//   cancelled, goes back to its textarea, which updates like any other field.
import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'

const IS_MAC = /mac|iphone|ipad/i.test(navigator.userAgentData?.platform ?? navigator.platform)
const ARROWS = { ArrowLeft: -1, ArrowRight: 1 }

WebComponent.register(
  class extends WebComponent {
    static componentName = 'markdown-editor'

    connectedCallback() {
      super.connectedCallback()
      this.listeners = new AbortController()
      const { signal } = this.listeners
      this.addEventListener('focusin', this.onFocus, { signal })
      this.addEventListener('keydown', this.onKeydown, { signal, capture: true })
      this.addEventListener('mousedown', this.onMousedown, { signal })
      this.addEventListener('click', this.onClick, { signal })
      this.$fieldTarget.addEventListener('compositionstart', this.onCompose, { signal })
      this.$fieldTarget.addEventListener('invalid', this.onInvalid, { signal })
      this.$fieldTarget.form?.addEventListener('reset', this.stop, { signal })
      for (const label of this.$fieldTarget.labels) {
        label.addEventListener('click', this.onLabel, { signal })
      }
      window.addEventListener('pageshow', this.onPageshow, { signal })

      this.tools = [...this.$toolbarTarget.querySelectorAll('button')]
      if (!('lazy' in this.dataset)) this.start()
    }

    disconnectedCallback() {
      super.disconnectedCallback()
      this.listeners.abort()
      this.stop()
    }

    // Moved in the page by a live update: still the same editor, with its text and its caret.
    connectedMoveCallback() {}

    // Focus at the end of the text, in whichever of the two is there.
    focus() {
      if (this.editor) return this.editor.focus()

      const field = this.$fieldTarget
      field.focus()
      field.setSelectionRange(field.value.length, field.value.length)
    }

    async start() {
      if (this.starting) return
      const starting = this.starting = {}
      const field = this.$fieldTarget
      this.dataset.syncPreserve = ''

      try {
        const { createEditor } = await import('/app/components/markdown_editor/engine.js')
        // A word half typed with an input method is not in the textarea yet.
        await this.composed
        if (this.starting !== starting) return

        const markdown = field.value
        const editor = await createEditor({
          root: this.$textTarget,
          markdown,
          attributes: {
            class: this.dataset.textClass,
            role: 'textbox',
            'aria-multiline': 'true',
            'aria-label': field.labels[0]?.textContent.trim() ?? '',
            ...(field.required && { 'aria-required': 'true' })
          },
          onChange: this.store,
          onSelect: this.press
        })
        if (this.starting !== starting) return editor.destroy()

        this.editor = editor
        if (field.value !== markdown) editor.setMarkdown(field.value)
      } catch (error) {
        console.warn('[markdown-editor] staying with the plain field', error)
        this.$toolbarTarget.hidden = true
        delete this.dataset.syncPreserve
        return
      }

      const { selectionStart, selectionEnd } = field
      const focused = document.activeElement === field
      this.store(field.value)
      this.press(this.editor.format())
      this.nameKeys()
      this.$textTarget.hidden = false
      // Before the textarea goes, so focus never leaves the field.
      if (focused) this.editor.focusAt(field.value, selectionStart, selectionEnd)
      field.hidden = true
    }

    stop = () => {
      this.starting = null
      this.editor?.destroy()
      this.editor = null
      this.$textTarget.replaceChildren()
      this.$textTarget.hidden = true
      this.$linkTarget.hidden = true
      this.$errorTarget.hidden = true
      this.$fieldTarget.hidden = false
      delete this.dataset.syncPreserve
      delete this.dataset.empty
    }

    store = markdown => {
      this.stored = this.$fieldTarget.value = markdown
      this.toggleAttribute('data-empty', this.editor.isUntouched())
      this.$errorTarget.hidden = true
    }

    // ── The textarea ──────────────────────────────────────────────────────────────────────────

    onFocus = event => {
      if (event.target === this.$fieldTarget) this.start()
    }

    onCompose = () => {
      this.composed = new Promise(resolve => {
        this.$fieldTarget.addEventListener('compositionend', resolve, { once: true })
      })
    }

    // The browser would point at the textarea, which is hidden, and say nothing.
    onInvalid = event => {
      if (!this.editor) return

      event.preventDefault()
      this.editor.focus()
      this.$errorTarget.hidden = false
    }

    onLabel = event => {
      if (!this.editor) return

      event.preventDefault()
      this.editor.focus()
    }

    // The browser fills a form back in when it returns to a page, after the editor has read it.
    onPageshow = () => {
      if (this.editor && this.$fieldTarget.value !== this.stored) {
        this.editor.setMarkdown(this.$fieldTarget.value)
      }
    }

    // ── Keys ──────────────────────────────────────────────────────────────────────────────────

    onKeydown = event => {
      const modifier = event.metaKey || event.ctrlKey
      if (event.key === 'Enter' && modifier) {
        this.take(event)
        this.$fieldTarget.form.requestSubmit()
      } else if (this.$linkTarget.contains(event.target)) {
        this.onLinkKeydown(event)
      } else if (this.$toolbarTarget.contains(event.target)) {
        this.onToolbarKeydown(event)
      } else if (this.editor && modifier && !event.shiftKey && !event.altKey &&
                 event.key.toLowerCase() === 'k') {
        this.take(event)
        this.openLink()
      }
    }

    onLinkKeydown(event) {
      // keyCode 229 too: Safari has ended the composition by the time the key reaches here.
      if (event.isComposing || event.keyCode === 229) return

      if (event.key === 'Escape') {
        // Or it would cancel the comment being edited around it.
        this.take(event)
        this.closeLink()
      } else if (event.key === 'Enter' && event.target === this.$addressTarget) {
        this.take(event)
        this.applyLink()
      }
    }

    // One stop on the way through the page, and the arrows along it.
    onToolbarKeydown(event) {
      const at = this.tools.indexOf(event.target)
      const { length } = this.tools
      let to
      if (event.key in ARROWS) to = (at + ARROWS[event.key] + length) % length
      else if (event.key === 'Home') to = 0
      else if (event.key === 'End') to = length - 1
      else return

      this.take(event)
      this.reach(this.tools[to])
      this.tools[to].focus()
    }

    take(event) {
      event.preventDefault()
      event.stopPropagation()
    }

    // ── The toolbar ───────────────────────────────────────────────────────────────────────────

    reach(tool) {
      for (const each of this.tools) each.tabIndex = each === tool ? 0 : -1
    }

    nameKeys() {
      for (const tool of this.tools) {
        const { key } = tool.dataset
        if (key) tool.title = `${tool.ariaLabel} (${IS_MAC ? '⌘' : 'Ctrl+'}${key})`
      }
    }

    press = format => {
      for (const tool of this.tools) {
        tool.setAttribute('aria-pressed', String(!!format[tool.dataset.command]))
      }
    }

    // A press on a button must not take the caret, and the selection with it, out of the text.
    onMousedown = event => {
      if (event.target.closest('[data-command]')) event.preventDefault()
    }

    onClick = event => {
      const button = event.target.closest('button')
      if (!button || !this.editor) return
      if (button === this.$applyTarget) return this.applyLink()
      if (button === this.$removeTarget) return this.removeLink()

      const { command } = button.dataset
      if (command === 'link') return this.openLink()

      this.reach(button)
      this.editor.run(command)
      // From the keyboard, stay on the button.
      if (event.detail) this.editor.refocus()
    }

    // ── Links ─────────────────────────────────────────────────────────────────────────────────

    openLink() {
      const { link } = this.editor.format()
      this.$addressTarget.value = link ?? ''
      this.$addressTarget.removeAttribute('aria-invalid')
      this.$removeTarget.hidden = !link
      this.$linkTarget.hidden = false
      this.$addressTarget.focus()
      this.$addressTarget.select()
    }

    closeLink() {
      this.$linkTarget.hidden = true
      this.editor.refocus()
    }

    removeLink() {
      this.editor.run('link')
      this.closeLink()
    }

    applyLink() {
      const address = this.$addressTarget.value.trim()
      if (!address) return this.removeLink()

      if (this.editor.run('link', complete(address))) this.closeLink()
      else this.$addressTarget.setAttribute('aria-invalid', 'true')
    }
  }
)

// "codaset.app" means the site, and "ada@codaset.app" the person. "codaset.app:8080" is a site too,
// though it starts as "mailto:" does. One on this computer rarely has a certificate.
function complete(address) {
  const hasPort = /^(?!tel:)[^\s/:@?#]+:\d{1,5}(?=[/?#]|$)/i.test(address)
  if (!hasPort && /^([a-z][a-z\d+.-]*:|[/#?])/i.test(address)) return address
  if (/^[^\s/@]+@[^\s/@]+$/.test(address)) return `mailto:${address}`

  const isLocal = /^(localhost|127\.0\.0\.1)(?=[:/?#]|$)/i.test(address)
  return `${isLocal ? 'http' : 'https'}://${address}`
}
