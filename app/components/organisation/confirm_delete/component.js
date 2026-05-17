import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'

WebComponent.register(
  class extends WebComponent {
    static componentName = 'organisation-confirm-delete'
    static actions = { input: ['toggle'] }

    toggle() {
      this.$submitTarget.disabled = this.$inputTarget.value !== this.dataset.expectedName
    }
  }
)
