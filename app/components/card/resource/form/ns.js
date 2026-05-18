import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'

WebComponent.register(
  class extends WebComponent {
    static componentName = 'card-form-selectors'
    static actions = { change: ['applyOrgFilter'] }

    // Hide and disable any project option whose data-organisation-id doesn't match the currently
    // selected organisation. Disable the project select entirely when no org is selected, and
    // clear the selected project if it would otherwise leak across organisations. The initial
    // page-load state is rendered server-side, so this handler only runs on org changes.
    applyOrgFilter() {
      const org = this.$organisationTarget
      const project = this.$projectTarget

      const orgId = org.value
      let selectedStillValid = project.value === ''

      project.querySelectorAll('option[data-organisation-id]').forEach((opt) => {
        const matches = orgId !== '' && opt.dataset.organisationId === orgId
        opt.hidden = !matches
        opt.disabled = !matches
        if (matches && opt.value === project.value) selectedStillValid = true
      })

      if (!selectedStillValid) project.value = ''
      project.disabled = orgId === ''
    }
  }
)
