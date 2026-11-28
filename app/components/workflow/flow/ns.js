// Traces a status in the flow diagram: pointing at (or focusing) one highlights every edge that
// touches it and every status at the other end of those edges, and fades the rest. The diagram is
// drawn on the server; this only toggles data attributes, which the CSS module styles.

import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'

export function trace(root, id) {
  const linked = new Set(id ? [id] : [])

  root.querySelectorAll('[data-ends]').forEach((edge) => {
    const ends = edge.dataset.ends.split(' ')
    const on = Boolean(id) && ends.includes(id)
    edge.toggleAttribute('data-traced', on)
    if (on) ends.forEach((end) => linked.add(end))
  })
  root.querySelectorAll('[data-flow-node]').forEach((node) => {
    node.toggleAttribute('data-traced', linked.has(node.dataset.status))
  })
  root.toggleAttribute('data-tracing', Boolean(id))
}

WebComponent.register(
  class extends WebComponent {
    static componentName = 'workflow-flow'

    connectedCallback() {
      super.connectedCallback()
      this.onTrace = this.onTrace.bind(this)
      this.onClear = this.onClear.bind(this)
      this.addEventListener('pointerover', this.onTrace)
      this.addEventListener('focusin', this.onTrace)
      this.addEventListener('pointerleave', this.onClear)
      this.addEventListener('focusout', this.onClear)
    }

    disconnectedCallback() {
      super.disconnectedCallback()
      this.removeEventListener('pointerover', this.onTrace)
      this.removeEventListener('focusin', this.onTrace)
      this.removeEventListener('pointerleave', this.onClear)
      this.removeEventListener('focusout', this.onClear)
    }

    onTrace(event) {
      const node = event.target.closest?.('[data-flow-node]')
      if (node?.dataset.status !== this.traced) {
        this.traced = node?.dataset.status ?? null
        trace(this, this.traced)
      }
    }

    onClear() {
      this.traced = null
      trace(this, null)
    }
  }
)
