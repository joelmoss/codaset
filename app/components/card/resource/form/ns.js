import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'

WebComponent.register(
  class extends WebComponent {
    static componentName = 'card-form-selectors'
    static actions = { change: ['applyOrgFilter'] }

    // Project and assignee both belong to the selected organisation, so both re-filter when it
    // changes. The initial page-load state is rendered server-side, so this only runs on changes —
    // and only on a new card, because a saved card's organisation is fixed and its select is
    // disabled.
    applyOrgFilter() {
      const orgId = this.$organisationTarget.value

      this.filterByOrg(this.$projectTarget, orgId)
      this.filterByOrg(this.$assigneeTarget, orgId)
    }

    // Hide and disable every option belonging to another organisation, and clear the selection if
    // it would otherwise leak across organisations. There is no "no organisation" case: every card
    // has one, so the select has no blank option to land on.
    filterByOrg(select, orgId) {
      let selectedStillValid = select.value === ''

      select.querySelectorAll('option[data-organisation-id]').forEach((opt) => {
        const matches = opt.dataset.organisationId === orgId
        opt.hidden = !matches
        opt.disabled = !matches
        if (matches && opt.value === select.value) selectedStillValid = true
      })

      if (!selectedStillValid) select.value = ''
    }
  }
)
