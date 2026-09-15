import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'

WebComponent.register(
  class extends WebComponent {
    static componentName = 'card-form-selectors'
    static actions = { change: ['applyOrgFilter'] }

    // Project and assignee both belong to the selected organisation, so both re-filter when it
    // changes. The initial page-load state is rendered server-side, so this only runs on changes.
    applyOrgFilter() {
      const orgId = this.$organisationTarget.value

      // A project cannot exist without an organisation, so the select is disabled until one is
      // picked. An assignee can: an orphan card may be assigned to anyone, which is what Card's
      // assignee validation allows, so that select stays open and offers everyone.
      this.filterByOrg(this.$projectTarget, orgId, { disableWhenUnscoped: true })
      this.filterByOrg(this.$assigneeTarget, orgId, { disableWhenUnscoped: false })
    }

    // Hide and disable every option belonging to another organisation, and clear the selection if
    // it would otherwise leak across organisations.
    filterByOrg(select, orgId, { disableWhenUnscoped }) {
      const unscoped = orgId === ''
      let selectedStillValid = select.value === ''

      select.querySelectorAll('option[data-organisation-id]').forEach((opt) => {
        const matches = unscoped ? !disableWhenUnscoped : opt.dataset.organisationId === orgId
        opt.hidden = !matches
        opt.disabled = !matches
        if (matches && opt.value === select.value) selectedStillValid = true
      })

      if (!selectedStillValid) select.value = ''
      select.disabled = disableWhenUnscoped && unscoped
    }
  }
)
